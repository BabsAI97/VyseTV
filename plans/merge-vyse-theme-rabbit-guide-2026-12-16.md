# Merge: VyseTV look/settings as-is + Rabbit Ears guide page only (2026-12-16)

## Goal
Babs's main TV keeps running VyseTV exactly as it is today — same theme, same settings,
untouched. The only thing added is the Rabbit Ears live guide page (the overlay-in-corner
EPG with channel flicking), restyled to match VyseTV's own colours/theme, not the navy
"Rabbit Ears" rebrand theme from `plans/RABBIT-EARS.md` Phase 1.

## Context (read first)
- `plans/RABBIT-EARS.md` — existing branch `rabbit-ears` (from VyseTV 1.0.7, `655cf26`) already
  has both a rebrand (Phase 1: name, icons, navy/blue theme) AND the guide feature (Phase 2:
  XMLTV for playlists, `xmltv.dart`, `playlist_guide.dart`, the guide overlay + now/next).
- Babs does NOT want Phase 1's rebrand/theme on the main TV. Keep VyseTV's current app name,
  icons, colours, settings exactly as installed.
- He does want Phase 2's guide: same layout, same behaviour, same channel-flicking — just
  re-themed to use VyseTV's own colours/typography instead of the Rabbit Ears navy/#2F7CF6 theme.

## Guardrails
- Don't touch app ID, package names, or any stored-settings keys (see the "Left as it was" table
  in RABBIT-EARS.md — same reasoning applies here).
- Don't change anything on the TV live until the build is tested locally (`flutter analyze`,
  `flutter test`) and reviewed. No install without asking first — installing replaces the running
  app on Babs's main TV.
- First check what's actually running/configured on his main TV (settings, playlist source,
  Xtream vs M3U) before assuming — don't guess from mum's TV setup.
- No spend, no renewed IPTV line work here — that's a separate thread.

## Your job
Rebuild the guide feature from the `rabbit-ears` branch on top of plain VyseTV (no Phase 1
rebrand), then restyle the guide UI to VyseTV's existing theme (colours, fonts, spacing) so it
looks native, not bolted on. Keep the guide's layout and interaction (corner overlay, now/next,
channel-to-channel flicking) identical to how it works in `rabbit-ears`.

## Done when
- A build with VyseTV's original name/icon/theme (no Rabbit Ears rebrand) has the live guide
  overlay working exactly like `rabbit-ears` branch — same layout, same flicking — but coloured
  to match VyseTV's own theme.
- `flutter analyze`: no new errors/warnings. `flutter test`: no new failures vs the current
  63-failing baseline in RABBIT-EARS.md.
- A second pass goes through the merged code for bugs and speed: measure actual startup/guide-load
  time (not just "looked at and left" claims), fix anything broken, and write what was checked,
  what was fixed, and what's still slow, to this plans file.
- Nothing installed on any TV. Report back here with a 15-line summary and what (if anything)
  needs Babs's yes before an install.

---
## Result (16 Dec 2026) — branch `vyse-guide`, from `main` (VyseTV 1.0.7, `655cf26`)

**Built:** the 5 guide commits of `rabbit-ears` cherry-picked, with every rebrand part dropped:
README, update dialog, profile page, installer, test renames, `plans/RABBIT-EARS.md`, and the
shorter intro (`intro_screen.dart`, its test). No name, icon, colour, app id or settings key
changed. `grep Rabbit|2F7CF6|0B1A33 lib/` finds nothing. Diff vs `main`: 15 files, all Live TV guide,
M3U parse/store and tests.

**Theme:** the guide UI added in `rabbit-ears` already used VyseTV's own `VyseColors.textDim` and the
existing `StreamCard` look. Nothing needed re-colouring.

**Mismatch with the brief:** `rabbit-ears` has no "corner overlay with channel flicking". What it
added is: XMLTV guide for M3U playlists, an "on now" line under each playlist channel card, the
existing player's now/next fed from it, and a slim on-device guide cache for Xtream. Flicking
and the overlay are whatever `main` already has. If Babs wants a new overlay page, that is new work.

**Checks (Flutter 3.47.1 at `~/Developer/tools/flutter-3.47.1`):**
- `flutter analyze`: 3 infos, same as baseline, none new.
- `flutter test`: 1560 passed, 26 skipped, 63 failed (baseline 63). New guide tests: 20, all pass.
- Time: XMLTV read of a synthetic 114 MB guide (3000 channels, 300k programmes, 1000 wanted):
  **3.0 s** on this Mac (debug test run), 49,000 programmes kept. A TV is several times slower;
  not measured on a TV. It runs off the interface thread in the app.
- Startup: no change here (intro left as in `main`). The off-thread read for playlists over
  200 KB is covered by `startup_speed_test.dart`.

**Fixed in the merge:** none needed beyond the cherry-pick conflicts above.

**Still slow / open:** a portal's channel list is downloaded on every open; with no portal saved,
Live TV searches the web for portals even when a playlist exists; a saved playlist is never
refreshed. Nothing measured on a TV; where the TV puts temp files is unchecked.
**Not checked:** which source (Xtream vs M3U) Babs's main TV uses. The guide only appears for M3U
playlists with a `url-tvg` header, or Xtream portals.
