# RAVEN23 — Temporary Public API-Key Testing Exception

**Status:** PARTIALLY SUPERSEDED — TMDB development value remains under the temporary exception; OpenSubtitles/SubSource client-side exception is retired by the owner's 2026-12-26 migration instruction  
**Authorized:** 2026-11-22  
**Current scope:** the remaining TMDB v3 development value in `.env.example`. The previous OpenSubtitles API v1 and SubSource API v1 client-side exception has been retired; those values have been blanked in the app template and the app no longer reads those keys from dotenv.

## 1. Owner authorization

The project owner has explicitly confirmed that the existing test keys are knowingly exposed and must remain available in `.env.example` while Android phone testing and modification validation continue.

Until the owner explicitly confirms that phone testing is complete:

- Do not blank, delete, remove, rotate, replace, or migrate the existing TMDB, OpenSubtitles, or SubSource values.
- Do not revert `.env.example` to a blank-key template.
- Do not move these values to the server early or change the current phone-testing configuration without a new owner instruction.
- Preserve the same current values when updating the working branch or rebuilding the test APK.

This owner instruction supersedes any earlier phase note that recommended blanking or removing the existing OpenSubtitles/SubSource test values.

## 2. Explicitly accepted exposure and strict limits

The owner understands that:

- `.env.example` is tracked in a public Git repository.
- GitHub Actions copies `.env.example` to `.env`.
- `pubspec.yaml` bundles `.env` as an application asset.
- Consequently, the configured values are publicly visible in Git and can be extracted from built APKs; removing a value from a later commit does not erase its prior Git history.

This exception is limited to development and the owner's phone testing. It does **not** authorize use of these values for production traffic, production releases, customer deployments, or any privileged account operation. Do not add additional credentials or widen the exception beyond the named existing values.

## 3. Handling and logging restrictions

- Never echo actual key values into CI logs, terminal output, build reports, test diagnostics, screenshots, phase documents, commit messages, or chat replies.
- Diagnostics may include variable names, masked identifiers, HTTP status codes, quota headers, and pass/fail outcomes only.
- Respect each provider's terms, free quotas, rate limits, and key-sharing rules. Do not rotate keys or create extra accounts to evade quota limits.
- Do not place primary account passwords, session cookies, or account recovery data in the app.
- `ARABICSUBS_API_KEY` is not covered by this exception. ArabicSubs' Bearer key remains server-only. The mobile app may contain only `ARABICSUBS_PROXY_URL` pointing at the protected proxy.

## 4. Owner-only closure and migration gate

Only after the owner explicitly confirms that phone testing is complete may the project:

1. migrate the credentials needed for production to protected server-side configuration;
2. remove the temporary values from the public `.env.example` and the APK asset path;
3. validate that no client build contains provider secrets; and
4. record the completed migration/removal in this policy and Phase64.

No automated cleanup, CI job, refactor, security sweep, or unrelated phase may silently close this exception.

## 5. Relationship to Phase64

This policy is binding for `PHASE64.0–64.6` provider research, adapters, testing, and selector validation. It does not relax provider terms, quotas, the ArabicSubs server-only restriction, the protected-feature guardrails, or the acceptance gates for Phase64.4–64.7.


---

## 6. Owner-directed PHASE64 credential migration update — 2026-12-26

The owner has explicitly redirected PHASE64 provider authentication to the Laravel backend and away from mobile-bundled provider keys.

- The OpenSubtitles and SubSource values have been removed from the current app .env.example template (both variables remain declared with empty values).
- The app's PHASE64 service no longer reads OPENSUBTITLES_API_KEY, SUBSOURCE_API_KEY, or ARABICSUBS_PROXY_URL from the packaged dotenv file. With LARAVEL_API_URL configured, it uses Laravel search and signed-download routes.
- ArabicSubs remains server-only; its Bearer key is configured as ARABICSUBS_API_KEY on the backend, never in the mobile app.
- The old OpenSubtitles/SubSource values remain visible in historical public Git commits. This cleanup does not erase that history. Revoke/rotate those old keys and do not reuse them for production.
- Newly issued OpenSubtitles, SubSource and ArabicSubs credentials must be entered directly in the Render Dashboard's Environment page. The verified Render environment-name inventory on 2026-12-26 did not yet include these three variables, so the server-side migration is not live-complete.
- This change supersedes the earlier instruction in Sections 1 and 2 to keep OpenSubtitles/SubSource values in the public app template during testing. The TMDB development exception remains separate and active until its own app-to-server migration is authorized and verified.
- Do not record actual secret values in Git, chat, test fixtures, CI logs, phase reports or screenshots.

The exception is therefore only partially retired: the mobile OpenSubtitles/SubSource values are removed, but full provider activation awaits new server credentials and live-provider acceptance. This update does not close PHASE64.0–64.6 or unlock PHASE64.7.
