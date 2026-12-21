import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../core/error/result.dart';
import '../../data/models/signed_in_device.dart';
import '../../data/repositories/device_repository.dart';
import '../../design/app_palette.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../presentation/session/auth_runtime.dart';
import '../../presentation/session/session_view_model.dart';
import '../../widgets/signed_in_device_labels.dart';

class SignedInDevicesScreen extends StatefulWidget {
  const SignedInDevicesScreen({
    super.key,
    this.repository,
    this.owner,
    this.onSignOut,
  });

  /// Optional dependencies keep the UI independently testable; production
  /// uses the authenticated session installed by AuthRuntime.
  final DeviceRepository? repository;
  final String? owner;
  final Future<void> Function()? onSignOut;

  @override
  State<SignedInDevicesScreen> createState() => _SignedInDevicesScreenState();
}

class _SignedInDevicesScreenState extends State<SignedInDevicesScreen> {
  late final SessionViewModel? _session;
  late final DeviceRepository _repository;
  String? _owner;
  List<SignedInDevice> _devices = const [];
  bool _loading = true;
  bool _working = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _session = AuthRuntime.maybeSession;
    _repository = widget.repository ??
        DeviceRepository(AuthRuntime.session.repository.api.dio);
    _owner = widget.owner ?? _session?.ownerId.value;
    _load();
  }

  Future<void> _load() async {
    final owner = _owner;
    if (owner == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = tr('something_went_wrong');
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final result = await _repository.listSignedInDevices(owner: owner);
    if (!mounted) return;
    result.when(
      ok: (devices) => setState(() {
        _devices = devices;
        _loading = false;
        _error = null;
      }),
      err: (failure) => setState(() {
        _loading = false;
        _error = failure.message ?? tr('something_went_wrong');
      }),
    );
  }

  Future<void> _revokeDevice(SignedInDevice device) async {
    final confirmed = await showConfirmDialog(
      context,
      title: tr('account_devices_revoke_title'),
      message: tr('account_devices_revoke_message'),
      confirmLabel: tr('sign_out'),
      icon: PhosphorIcons.signOut(),
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    final owner = _owner;
    if (owner == null) return;
    await _revoke(
      () => _repository.revokeSession(device.id, owner: owner),
      clearCurrentSession: device.current,
    );
  }

  Future<void> _revokeAll() async {
    final confirmed = await showConfirmDialog(
      context,
      title: tr('account_devices_revoke_all_title'),
      message: tr('account_devices_revoke_all_message'),
      confirmLabel: tr('sign_out'),
      icon: PhosphorIcons.signOut(),
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    final owner = _owner;
    if (owner == null) return;
    await _revoke(
      () => _repository.revokeAllSessions(owner: owner),
      clearCurrentSession: true,
    );
  }

  Future<void> _revoke(
    Future<Result<void>> Function() action, {
    required bool clearCurrentSession,
  }) async {
    if (_working) return;
    setState(() => _working = true);
    final result = await action();
    if (!mounted) return;
    await result.when(
      ok: (_) async {
        if (clearCurrentSession) {
          if (widget.onSignOut != null) {
            await widget.onSignOut!();
          } else {
            await _session?.signOut();
          }
        } else {
          await _load();
        }
      },
      err: (failure) async {
        if (mounted) {
          setState(() {
            _error = failure.message ?? tr('something_went_wrong');
          });
        }
      },
    );
    if (mounted) setState(() => _working = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(
        title: tr('account_devices_title'),
        actions: [
          IconButton(
            tooltip: tr('retry'),
            onPressed: _loading || _working ? null : _load,
            icon: Icon(PhosphorIcons.arrowClockwise()),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? EmptyState.error(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(top: 12, bottom: 32),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                        child: Text(
                          tr('account_devices_description'),
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: palette.mutedText,
                              ),
                        ),
                      ),
                      if (_devices.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(28),
                          child: Center(
                            child: Text(
                              tr('account_devices_empty'),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: palette.mutedText,
                                  ),
                            ),
                          ),
                        ),
                      for (final device in _devices)
                        ListRow(
                          key: ValueKey('device-session-${device.id}'),
                          icon: signedInDeviceIcon(device),
                          label: signedInDeviceName(device),
                          subtitle: [
                            if (device.lastUsedAt != null)
                              signedInDeviceLastUsed(context, device),
                            if (device.current) tr('on_this_device'),
                          ].whereType<String>().join(' · '),
                          value: tr('sign_out'),
                          onTap: _working ? null : () => _revokeDevice(device),
                        ),
                      if (_devices.length > 1) ...[
                        const SizedBox(height: 12),
                        ListRow(
                          icon: PhosphorIcons.signOut(),
                          label: tr('account_devices_sign_out_all'),
                          subtitle: tr('account_devices_sign_out_all_description'),
                          destructive: true,
                          onTap: _working ? null : _revokeAll,
                        ),
                      ],
                    ],
                  ),
                ),
    );
  }
}
