import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../core/error/failure.dart';
import '../../data/models/auth_action_link.dart';
import '../../mobile/widgets/account_form.dart';
import '../../presentation/session/auth_runtime.dart';
import 'login_screen.dart';

class AuthActionScreen extends StatefulWidget {
  const AuthActionScreen({required this.action, super.key});

  final AuthActionLink action;

  @override
  State<AuthActionScreen> createState() => _AuthActionScreenState();
}

class _AuthActionScreenState extends State<AuthActionScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _busy = false;
  bool _complete = false;
  bool _returnToAccount = false;
  String? _error;

  bool get _isReset => widget.action is ResetPasswordAction;

  @override
  void initState() {
    super.initState();
    if (widget.action is VerifyEmailAction) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _verifyEmail());
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  String _messageForFailure(Failure failure) {
    if (failure is ValidationFailure) return tr('auth_action_invalid');
    if (failure is NetworkFailure ||
        failure is TimeoutFailure ||
        failure is ServerFailure) {
      return tr('auth_action_unavailable');
    }
    return failure.message ?? tr('auth_action_unavailable');
  }

  Future<void> _verifyEmail() async {
    if (_busy || _complete) return;
    final action = widget.action;
    if (action is! VerifyEmailAction) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final currentUser = AuthRuntime.session.user;
    final result = await AuthRuntime.session.verifyEmail(
      userId: action.userId,
      token: action.token,
    );
    if (!mounted) return;
    result.when(
      ok: (_) => setState(() {
        _busy = false;
        _complete = true;
        _returnToAccount = currentUser?.id == action.userId;
      }),
      err: (failure) => setState(() {
        _busy = false;
        _error = _messageForFailure(failure);
      }),
    );
  }

  Future<void> _resetPassword() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    final action = widget.action;
    if (action is! ResetPasswordAction) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await AuthRuntime.session.repository.resetPassword(
      email: action.email,
      token: action.token,
      password: _password.text,
      passwordConfirmation: _confirmation.text,
    );
    if (!mounted) return;
    await result.when(
      ok: (_) async {
        final currentEmail = AuthRuntime.session.user?.email.toLowerCase();
        if (currentEmail == action.email.toLowerCase()) {
          try {
            await AuthRuntime.session.signOut();
          } catch (_) {
            // The reset endpoint has already revoked the previous server token.
          }
        }
        if (mounted) {
          setState(() {
            _busy = false;
            _complete = true;
          });
        }
      },
      err: (failure) async {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = _messageForFailure(failure);
          });
        }
      },
    );
  }

  void _continue() {
    if (_returnToAccount) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isReset = _isReset;
    final title = isReset
        ? tr('auth_action_reset_title')
        : tr('auth_action_verify_title');
    final heading = _complete
        ? (isReset
            ? tr('auth_action_reset_success')
            : tr('auth_action_verify_success'))
        : isReset
            ? tr('auth_action_reset_heading')
            : tr('auth_action_verify_heading');
    final message = _error ??
        (isReset
            ? tr('auth_action_reset_message')
            : tr('auth_action_verify_message'));

    return AccountFormPage(
      title: title,
      heading: heading,
      message: message,
      icon: isReset ? PhosphorIcons.lockKey() : PhosphorIcons.envelope(),
      children: [
        if (_complete)
          AccountSubmitButton(
            label: _returnToAccount
                ? tr('auth_action_return_to_account')
                : tr('auth_action_sign_in'),
            busy: false,
            onPressed: _continue,
          )
        else if (isReset) ...[
          Form(
            key: _formKey,
            child: Column(
              children: [
                TextFormField(
                  controller: _password,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    prefixIcon: Icon(PhosphorIcons.lockKey()),
                    labelText: tr('auth_action_new_password'),
                  ),
                  validator: (value) {
                    if (value == null || value.length < 8 || value.length > 128) {
                      return tr('weak_password');
                    }
                    return null;
                  },
                ),
                const AccountFieldGap(),
                TextFormField(
                  controller: _confirmation,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    prefixIcon: Icon(PhosphorIcons.lockKey()),
                    labelText: tr('auth_action_confirm_password'),
                  ),
                  validator: (value) {
                    if (value != _password.text) return tr('password_mismatch');
                    return null;
                  },
                  onFieldSubmitted: (_) => _resetPassword(),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
          AccountSubmitButton(
            label: tr('auth_action_submit_reset'),
            busy: _busy,
            onPressed: _busy ? null : _resetPassword,
          ),
        ] else ...[
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null) ...[
            Text(_error!, textAlign: TextAlign.center),
            AccountSubmitButton(
              label: tr('auth_action_retry'),
              busy: _busy,
              onPressed: _busy ? null : _verifyEmail,
            ),
          ],
        ],
      ],
    );
  }
}
