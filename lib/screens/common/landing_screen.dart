import 'dart:developer' as developer;

import 'package:raven23/services/raven23_auth_service.dart';
import 'package:easy_localization/easy_localization.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/error/failure.dart';
import '../../data/sources/google_identity_client.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/device_limit_sheet.dart';
import '../../mobile/widgets/pill_button.dart';
import '../../provider/settings_provider.dart';
import '../../services/globle_method.dart';
import '../../widgets/google_sign_in_button.dart';
import '../user/login_screen.dart';
import '../user/signup_screen.dart';
import '../../widgets/app_logo.dart';

class LaravelLandingScreen extends StatefulWidget {
  const LaravelLandingScreen({super.key});

  @override
  State<LaravelLandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LaravelLandingScreen> {
  final _authService = Raven23AuthService();
  bool _loadingAnonymous = false;
  bool _loadingGoogle = false;

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/images/grid_final.jpg', fit: BoxFit.cover),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x66000000), Color(0xF0000000)],
              ),
            ),
          ),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 760;
                      const intro = _Intro();
                      final actions = _actionsCard(settings);
                      return Flex(
                        direction: wide ? Axis.horizontal : Axis.vertical,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (wide) Expanded(child: intro) else intro,
                          SizedBox(width: wide ? 56 : 0, height: wide ? 0 : 36),
                          if (wide)
                            SizedBox(width: 390, child: actions)
                          else
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 460),
                              child: actions,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionsCard(SettingsProvider settings) {
    final palette = AppPalette.of(context);
    final busy = _loadingGoogle || _loadingAnonymous;
    Widget wide(Widget child) => SizedBox(width: double.infinity, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.hero),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('login_signup'),
              style: AppType.sectionHeader.copyWith(
                fontFamily: AppType.bold,
                fontSize: 22,
                color: palette.foreground,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('unlimited_on_cinemax'),
              style: AppType.body.copyWith(color: palette.mutedText),
            ),
            const SizedBox(height: 24),
            wide(
              PillButton(
                primary: true,
                height: 50,
                label: tr('log_in'),
                onPressed: busy ? null : () => _push(const LoginScreen()),
              ),
            ),
            const SizedBox(height: 12),
            wide(
              PillButton(
                height: 50,
                label: tr('sign_up'),
                onPressed: busy ? null : () => _push(const SignupScreen()),
              ),
            ),
            const SizedBox(height: 12),
            GoogleSignInButton(
              loading: _loadingGoogle,
              enabled: !_loadingAnonymous,
              onPressed: () => _continueWithGoogle(settings),
            ),
            const SizedBox(height: 12),
            wide(
              PillButton(
                height: 50,
                busy: _loadingAnonymous,
                icon: PhosphorIcons.userCircleDashed(),
                label: tr('continue_anonymously'),
                onPressed: _loadingGoogle
                    ? null
                    : () => _continueAnonymously(settings),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _continueAnonymously(SettingsProvider settings) async {
    if (_loadingGoogle) return;
    setState(() => _loadingAnonymous = true);
    try {
      await _authService.signInAnonymously();
      settings.analytics.trackLogin('anonymous');
      // UserState's session gate owns the handheld/TV destination.
    } catch (error) {
      if (mounted) _showError(error.toString());
    } finally {
      if (mounted) setState(() => _loadingAnonymous = false);
    }
  }

  Future<int?> _pickDeviceToSignOut(DeviceLimitFailure limit) async =>
      mounted ? showDeviceLimitSheet(context, limit) : null;

  Future<void> _continueWithGoogle(SettingsProvider settings) async {
    if (_loadingAnonymous || _loadingGoogle) return;
    setState(() => _loadingGoogle = true);
    var failureStage =
        'Google authentication, Laravel exchange, and session creation';
    try {
      final credential = await _authService.withinDeviceLimit(
        (replaceDeviceId) =>
            _authService.signInWithGoogle(replaceDeviceId: replaceDeviceId),
        pick: _pickDeviceToSignOut,
      );
      if (credential == null) return;
      failureStage = 'Google login analytics';
      settings.analytics.trackLogin('google');
      // UserState's session gate swaps this landing screen for the app shell.
    } on AuthActionException catch (error) {
      if (mounted) {
        _showError(_withGoogleCredentialCleanup(_googleAuthMessage(error)));
      }
    } on GoogleIdentityTokenException catch (error) {
      if (mounted) {
        _showError(_withGoogleCredentialCleanup(error.message));
      }
    } on GoogleSignInException catch (error) {
      if (mounted) {
        _showError(
          _withGoogleCredentialCleanup(_googleSignInExceptionMessage(error)),
        );
      }
    } on PlatformException catch (error, stackTrace) {
      if (!mounted) return;
      developer.log(
        'Google platform failure (${error.code})',
        name: 'RAVEN23.auth.google',
        error: error.runtimeType,
        stackTrace: stackTrace,
      );
      _showError(_withGoogleCredentialCleanup(_googlePlatformMessage(error)));
    } catch (error, stackTrace) {
      if (!mounted) return;
      developer.log(
        'Unexpected Google sign-in failure during $failureStage',
        name: 'RAVEN23.auth.google',
        error: error.runtimeType,
        stackTrace: stackTrace,
      );
      _showError(
        _withGoogleCredentialCleanup(
          'Google sign-in failed during $failureStage.\n'
          'Error type: ${error.runtimeType}.\n'
          'Details: ${_safeGoogleErrorDetail(error)}',
        ),
      );
    } finally {
      if (mounted) setState(() => _loadingGoogle = false);
    }
  }
  String _withGoogleCredentialCleanup(String message) {
    final preflight = _authService.googleCredentialPreflightDiagnostic;
    final cleanup = _authService.googleCredentialCleanupDiagnostic;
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
  String _googleAuthMessage(AuthActionException error) {
    return switch (error.code) {
      'account-exists-with-different-credential' => error.message,
      'network-request-failed' => tr('check_connection'),
      'invalid-credential' || 'invalid-email' => tr('invalid_credential'),
      'user-disabled' => tr('banned_user'),
      _ => error.message,
    };
  }

  String _googleSignInExceptionMessage(GoogleSignInException error) {
    final rawDetail = error.description?.trim();
    final detail = rawDetail == null || rawDetail.isEmpty
        ? null
        : _safeGoogleErrorDetail(rawDetail);
    return switch (error.code) {
      GoogleSignInExceptionCode.canceled =>
        'Google Sign-In canceled.\n'
            'Google detail: ${detail ?? 'No native description was supplied.'}',
      GoogleSignInExceptionCode.interrupted =>
        'Google Sign-In interrupted.\n'
            'Google detail: ${detail ?? 'No native description was supplied.'}',
      _ => detail == null
          ? 'Google Sign-In failed (${error.code.name}).'
          : 'Google detail: $detail\n'
              'Google Sign-In code: ${error.code.name}.',
    };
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

  String _safeGoogleErrorDetail(Object error) {
    var detail = error.toString();
    detail = detail.replaceAll(
      RegExp(r'Bearer\s+[^\s,;]+', caseSensitive: false),
      'Bearer [redacted]',
    );
    detail = detail.replaceAll(
      RegExp(
        r'\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b',
      ),
      '[redacted token]',
    );
    detail = detail.replaceAll(
      RegExp(
        r'(id_token|access_token)\s*[:=]\s*[^,\s]+',
        caseSensitive: false,
      ),
      r'$1=[redacted]',
    );
    if (detail.length > 240) detail = '${detail.substring(0, 240)}…';
    return detail.isEmpty ? 'No additional exception message.' : detail;
  }
  void _showError(String message) {
    GlobalMethods.showCustomScaffoldMessage(
      SnackBar(content: Text(message, maxLines: 3)),
      context,
    );
  }

  void _push(Widget page) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 92,
          height: 92,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Hero(
            tag: 'logo_shadow',
            child: const AppLogo(),
          ),
        ),
        const SizedBox(height: 28),
        Text(
          tr('thousands_of'),
          style: const TextStyle(
            color: Colors.white,
            fontFamily: 'FigtreeBold',
            fontSize: 40,
            height: 1.05,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '${tr('trending_movies')} • ${tr('popular_tv_shows')}',
          style: const TextStyle(color: Colors.white70, fontSize: 17),
        ),
      ],
    );
  }
}

class LandingScreen extends StatelessWidget {
  const LandingScreen({super.key});
  @override
  Widget build(BuildContext context) => const LaravelLandingScreen();
}
