# RAVEN23 social share preview links — 25 December 2026

Repository: m5ham3ds/RAVEN23
Branch: main only
Backend preview host: raven23-backend.onrender.com

## Scope

- Movie and series Share Sheet actions now create links on Laravel's server-rendered social preview routes.
- Added matching URL builders for episodes so all three media levels share the same preview route grammar.
- The link parser recognises the exact Render preview hostname and only accepts /share/m/{id} or /share/t/{id[.season[.episode]]}.
- Existing raven23w.github.io short links, TMDB links, IMDb links, channel links, coupon links and public-list links remain unchanged.
- The web preview's visible Open in RAVEN23 action points to the canonical Pages URL, preserving the existing app-link resolution path.

## Verification

- [ ] media_link_test.dart passes.
- [ ] Android CI and ARM64 APK build pass on the implementation SHA.
- [ ] Manual Share Sheet test verifies the generated URL and opening target on the owner's phone.
