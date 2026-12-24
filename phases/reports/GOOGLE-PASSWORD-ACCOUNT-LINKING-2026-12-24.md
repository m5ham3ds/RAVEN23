# RAVEN23 Google dual-credential journey — 24 December 2026

The owner reports that Google sign-in now succeeds on a physical Android device for a Google-created account. Trying Google with an email/password account registered using the same Gmail returned the Backend's HTTP 409 `email_password_account_exists` response.

This confirms that the current problem is the Backend's previous account-linking policy, not the Android OAuth setup. Owner direction D-063 authorizes linking only when the Google ID token passes signature/issuer/expiry/Web audience verification, has a non-empty `sub`, `email_verified=true`, and the exact normalized account email is Google-authoritative (Gmail or verified Workspace with `hd`).

The Backend now attaches the stable Google `sub` to the existing account without replacing the password or profile. Flutter requires no email matching or second identity-provider SDK; it continues to send the ID token to Laravel. Backend SQLite/PostgreSQL CI and a new physical-device test of both methods against the same account remain pending.
