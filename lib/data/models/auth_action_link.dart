sealed class AuthActionLink {
  const AuthActionLink({required this.token, required this.dispatchKey});

  final String token;
  final String dispatchKey;

  static AuthActionLink? parse(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'raven23w.github.io' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.path != '/auth/action' ||
        uri.fragment.isNotEmpty) {
      return null;
    }

    final query = uri.queryParametersAll;
    String? one(String key) {
      final values = query[key];
      return values != null && values.length == 1 ? values.single : null;
    }

    final action = one('action');
    final token = one('token');
    if (token == null ||
        !RegExp(r'^[A-Za-z0-9_-]{32,512}$').hasMatch(token)) {
      return null;
    }

    switch (action) {
      case 'reset-password':
        final email = one('email');
        if (email == null ||
            email.length > 190 ||
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email) ||
            query.containsKey('user_id')) {
          return null;
        }
        return ResetPasswordAction(
          email: email,
          token: token,
          dispatchKey:
              'auth-action-reset:${email.toLowerCase()}:${token.hashCode}',
        );
      case 'verify-email':
        final rawUserId = one('user_id');
        final userId = int.tryParse(rawUserId ?? '');
        if (userId == null ||
            userId < 1 ||
            token.length > 128 ||
            query.containsKey('email')) {
          return null;
        }
        return VerifyEmailAction(
          userId: userId,
          token: token,
          dispatchKey: 'auth-action-verify:$userId:${token.hashCode}',
        );
      default:
        return null;
    }
  }
}

final class ResetPasswordAction extends AuthActionLink {
  const ResetPasswordAction({
    required this.email,
    required super.token,
    required super.dispatchKey,
  });

  final String email;
}

final class VerifyEmailAction extends AuthActionLink {
  const VerifyEmailAction({
    required this.userId,
    required super.token,
    required super.dispatchKey,
  });

  final int userId;
}
