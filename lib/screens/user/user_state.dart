import 'dart:async';

import '../../presentation/session/auth_runtime.dart';
import '../../presentation/session/session_gate.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../raven23_main.dart';
import '../../services/auth_session_controller.dart';
import '../../video_providers/source_catalog_bootstrap_runtime.dart';
import '../../tv/app/tv_home_shell.dart';
import '../../tv/platform/device_presentation.dart';
import '../../tv/platform/tv_debug_options.dart';
import '../../tv/screens/tv_landing_screen.dart';
import '../common/landing_screen.dart';

class UserState extends StatefulWidget {
  const UserState({
    required this.devicePresentation,
    super.key,
  });

  final DevicePresentation devicePresentation;

  @override
  State<UserState> createState() => _UserStateState();
}

class _UserStateState extends State<UserState> {
  late final ValueListenable<String?> _gateIdentity =
      AuthRuntime.session.gateIdentity;

  @override
  void initState() {
    super.initState();
    _gateIdentity.addListener(_onGateIdentityChanged);
    _onGateIdentityChanged();
  }

  void _onGateIdentityChanged() {
    unawaited(
      SourceCatalogBootstrapRuntime.instance.setBrowsingEnabled(
        _gateIdentity.value != null,
      ),
    );
  }

  @override
  void dispose() {
    _gateIdentity.removeListener(_onGateIdentityChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Mandatory updates are gated above the navigator: MobileUpdateGate on
    // phones, TvUpdateGate on TV.
    AuthSessionController.instance.initialize();
    Widget shell(BuildContext context, bool isAuthenticated) {
      final previewTvHome =
          widget.devicePresentation == DevicePresentation.television &&
              TvDebugOptions.previewHomeShell;
      return presentationShellFor(
        devicePresentation: widget.devicePresentation,
        isAuthenticated: isAuthenticated || previewTvHome,
      );
    }

    return SourceCatalogSyncNotice(
      identity: _gateIdentity,
      child: SessionGate(session: AuthRuntime.session, builder: shell),
    );
  }
}

class AuthStateRouter extends StatelessWidget {
  const AuthStateRouter({
    required this.userIdListenable,
    required this.builder,
    super.key,
  });

  final ValueListenable<String?> userIdListenable;
  final Widget Function(BuildContext context, bool isAuthenticated) builder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: userIdListenable,
      builder: (context, userId, _) => KeyedSubtree(
        key: ValueKey(userId ?? 'signed-out'),
        child: builder(context, userId != null),
      ),
    );
  }
}

Widget presentationShellFor({
  required DevicePresentation devicePresentation,
  required bool isAuthenticated,
}) {
  return switch ((devicePresentation, isAuthenticated)) {
    (DevicePresentation.television, true) => const TvHomeShell(),
    (DevicePresentation.television, false) => const TvLandingScreen(),
    (DevicePresentation.handheld, true) => const Raven23HomePage(),
    (DevicePresentation.handheld, false) => const LandingScreen(),
  };
}
