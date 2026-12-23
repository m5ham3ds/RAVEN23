import 'package:raven23/services/raven23_auth_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import '/screens/user/forgot_password.dart';
import '/screens/user/signup_screen.dart';
import '/provider/settings_provider.dart';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'package:provider/provider.dart';
import 'package:raven23/design/app_press_feedback.dart';
import '../../presentation/session/firebase_session_bridge.dart';
import '../../data/sources/google_identity_client.dart';
import '../../services/globle_method.dart';
import '../../services/auth_navigation_service.dart';
import '../../core/error/failure.dart';
import '../../core/config/app_runtime.dart';
import '../../mobile/widgets/account_form.dart';
import '../../mobile/widgets/device_limit_sheet.dart';
import '../../widgets/google_sign_in_button.dart';

class LaravelLoginScreen extends StatefulWidget {
  const LaravelLoginScreen({super.key});

  @override
  State<LaravelLoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LaravelLoginScreen> {
  final FocusNode passwordFocusNode = FocusNode();
  bool obscureText = true;
  String emailAddress = '';
  String password = '';
  final formKey = GlobalKey<FormState>();
  final Raven23AuthService authService = Raven23AuthService();
  GlobalMethods globalMethods = GlobalMethods();
  bool isLoading = false;
  bool _googleLoading = false;

  @override
  void dispose() {
    passwordFocusNode.dispose();
    super.dispose();
  }

  Future<void> submitForm() async {
    if (isLoading || _googleLoading) return;
    final isValid = formKey.currentState!.validate();
    FocusScope.of(context).unfocus();
    if (!isValid) return;

    if (!mounted) return;
    setState(() => isLoading = true);
    formKey.currentState!.save();
    try {
      final credential = await authService.withinDeviceLimit(
        (replaceDeviceId) => authService.signIn(
          email: emailAddress,
          password: password,
          replaceDeviceId: replaceDeviceId,
        ),
        pick: _pickDeviceToSignOut,
      );
      if (credential == null || !mounted) return;
      Provider.of<SettingsProvider>(
        context,
        listen: false,
      ).analytics.trackLogin('email');
      await AuthNavigationService.returnToAppRoot(
        context,
        authenticatedUserId: credential.user.id.toString(),
      );
    } on AuthActionException catch (error) {
      if (!mounted) return;
      if (error.code == 'wrong-password' ||
          error.code == 'invalid-credential') {
        globalMethods.authErrorHandle(tr('invalid_credential'), context);
      } else if (error.code == 'invalid-email') {
        globalMethods.authErrorHandle(tr('invalid_email'), context);
      } else if (error.code == 'user-disabled') {
        globalMethods.authErrorHandle(tr('banned_user'), context);
      } else if (error.code == 'user-not-found') {
        globalMethods.authErrorHandle(tr('user_not_found'), context);
      } else if (error.code == 'network-request-failed') {
        globalMethods.authErrorHandle(tr('check_connection'), context);
      } else {
        globalMethods.authErrorHandle(error.message, context);
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<int?> _pickDeviceToSignOut(DeviceLimitFailure limit) async =>
      mounted ? showDeviceLimitSheet(context, limit) : null;

  Future<void> signInWithGoogle() async {
    if (isLoading || _googleLoading) return;
    if (!mounted) return;
    setState(() => _googleLoading = true);
    var failureStage = 'Google authentication, Laravel exchange, and session creation';
    try {
      final credential = await authService.withinDeviceLimit(
        (replaceDeviceId) =>
            authService.signInWithGoogle(replaceDeviceId: replaceDeviceId),
        pick: _pickDeviceToSignOut,
      );
      if (credential == null) return;
      if (!mounted) return;
      failureStage = 'Google login analytics';
      Provider.of<SettingsProvider>(
        context,
        listen: false,
      ).analytics.trackLogin('google');
      failureStage = 'opening the authenticated app';
      await AuthNavigationService.returnToAppRoot(
        context,
        authenticatedUserId: credential.user.id.toString(),
      );
    } on AuthActionException catch (error) {
      if (!mounted) return;
      final message = switch (error.code) {
        'account-exists-with-different-credential' => error.message,
        'invalid-credential' => tr('invalid_credential'),
        'user-disabled' => tr('banned_user'),
        'network-request-failed' => tr('check_connection'),
        _ => error.message,
      };
      globalMethods.authErrorHandle(
        _withGoogleCredentialCleanup(message),
        context,
      );
    } on GoogleIdentityTokenException catch (error) {
      if (!mounted) return;
      globalMethods.authErrorHandle(
        _withGoogleCredentialCleanup(error.message),
        context,
      );
    } on GoogleSignInException catch (error) {
      if (!mounted) return;
      final rawDetail = error.description?.trim();
      final detail = rawDetail == null || rawDetail.isEmpty
          ? null
          : _safeGoogleErrorDetail(rawDetail);
      final message = switch (error.code) {
        GoogleSignInExceptionCode.canceled =>
          'Google Sign-In returned canceled.\n'
              'Google detail: ${detail ?? 'No native description was supplied.'}',
        GoogleSignInExceptionCode.interrupted =>
          'Google Sign-In interrupted.\n'
              'Google detail: ${detail ?? 'No native description was supplied.'}',
        _ => detail == null
            ? 'Google Sign-In failed (${error.code.name}).'
            : 'Google detail: $detail\n'
                'Google Sign-In code: ${error.code.name}.',
      };
      globalMethods.authErrorHandle(
        _withGoogleCredentialCleanup(message),
        context,
      );
    } on PlatformException catch (error, stackTrace) {
      if (!mounted) return;
      developer.log(
        'Google platform failure (${error.code})',
        name: 'RAVEN23.auth.google',
        error: error.runtimeType,
        stackTrace: stackTrace,
      );
      globalMethods.authErrorHandle(
        _withGoogleCredentialCleanup(_googlePlatformMessage(error)),
        context,
      );
    } catch (error, stackTrace) {
      if (!mounted) return;
      developer.log(
        'Unexpected Google sign-in failure during $failureStage',
        name: 'RAVEN23.auth.google',
        error: error.runtimeType,
        stackTrace: stackTrace,
      );
      final detail = _safeGoogleErrorDetail(error);
      final errorType = error.runtimeType.toString();
      final message =
          'Google sign-in failed during $failureStage.\n'
          'Error type: $errorType.\n'
          'Details: $detail';
      globalMethods.authErrorHandle(
        _withGoogleCredentialCleanup(message),
        context,
      );
    } finally {
      if (mounted) setState(() => _googleLoading = false);
    }
  }

  String _withGoogleCredentialCleanup(String message) {
    final preflight = authService.googleCredentialPreflightDiagnostic;
    final cleanup = authService.googleCredentialCleanupDiagnostic;
    final details = <String>[
      if (preflight != null) 'before auth $preflight',
      if (cleanup != null) 'after failure $cleanup',
    ];
    if (details.isEmpty) return message;
    final line = 'Credential Manager cleanup: ${details.join('; ')}.';
    final parts = message.split('\n');
    if (parts.length >= 3) {
      return '${parts.first} ($line)\n${parts.skip(1).join('\n')}';
    }
    return '$message\n$line';
  }
  String _safeGoogleErrorDetail(Object error) {
    var detail = error.toString();
    detail = detail.replaceAll(
      RegExp(r'Bearer\s+[^\s,;]+', caseSensitive: false),
      'Bearer [redacted]',
    );
    detail = detail.replaceAll(
      RegExp(r'\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b'),
      '[redacted token]',
    );
    detail = detail.replaceAll(
      RegExp(r'(id_token|access_token)\s*[:=]\s*[^,\s]+', caseSensitive: false),
      r'$1=[redacted]',
    );
    if (detail.length > 240) detail = '${detail.substring(0, 240)}…';
    return detail.isEmpty ? 'No additional exception message.' : detail;
  }

  String _googlePlatformMessage(PlatformException error) {
    final code = error.code.toLowerCase();
    if (code == 'network_error' ||
        error.message?.toLowerCase().contains('network') == true) {
      return tr('check_connection');
    }
    final rawDetail = [
      if (error.message?.trim().isNotEmpty == true) error.message!.trim(),
      if (error.details != null) error.details.toString(),
    ].join(' | ');
    final detail = _safeGoogleErrorDetail(
      rawDetail.isEmpty ? error.code : rawDetail,
    );
    return 'Google platform error (${error.code}).\n$detail';
  }

  @override
  Widget build(BuildContext context) {
    return AccountFormPage(
      title: tr('login'),
      logo: true,
      children: [
        Form(
          key: formKey,
          child: Column(
            children: [
              TextFormField(
                key: const ValueKey('email'),
                // Prefilled for 4.2.x accounts that need one manual sign-in.
                initialValue: FirebaseSessionBridge.signInEmailHint,
                validator: (value) {
                  if (value!.isEmpty || !value.contains('@')) {
                    return tr('invalid_email');
                  }
                  return null;
                },
                textInputAction: TextInputAction.next,
                onEditingComplete: () =>
                    FocusScope.of(context).requestFocus(passwordFocusNode),
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: InputDecoration(
                  prefixIcon: Icon(PhosphorIcons.envelopeSimple()),
                  labelText: tr('email_address'),
                ),
                onSaved: (value) {
                  emailAddress = value!;
                },
              ),
              const AccountFieldGap(),
              TextFormField(
                key: const ValueKey('Password'),
                validator: (value) {
                  if (value!.isEmpty || value.length < 7) {
                    return tr('weak_password');
                  }
                  return null;
                },
                keyboardType: TextInputType.visiblePassword,
                autofillHints: const [AutofillHints.password],
                focusNode: passwordFocusNode,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => submitForm(),
                decoration: InputDecoration(
                  prefixIcon: Icon(PhosphorIcons.lock()),
                  suffixIcon: AppPressFeedback(
                    child: IconButton(
                      onPressed: () =>
                          setState(() => obscureText = !obscureText),
                      icon: Icon(
                        obscureText
                            ? PhosphorIcons.eye()
                            : PhosphorIcons.eyeSlash(),
                      ),
                    ),
                  ),
                  labelText: tr('password'),
                ),
                onSaved: (value) {
                  password = value!;
                },
                obscureText: obscureText,
              ),
            ],
          ),
        ),
        AccountSubmitButton(
          label: tr('login'),
          busy: isLoading,
          onPressed: _googleLoading ? null : submitForm,
        ),
        AccountLink(
          label: tr('forgot_password'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ForgotPasswordScreen()),
          ),
        ),
        if (AppRuntime.googleSignInAvailable) ...[
          const AccountOrDivider(),
          GoogleSignInButton(
            loading: _googleLoading,
            enabled: !isLoading,
            onPressed: signInWithGoogle,
          ),
        ],
        const SizedBox(height: 8),
        AccountLink(
          label: tr('signup'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SignupScreen()),
          ),
        ),
      ],
    );
  }
}

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});
  @override
  Widget build(BuildContext context) => const LaravelLoginScreen();
}
