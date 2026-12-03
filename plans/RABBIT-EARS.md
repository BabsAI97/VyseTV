# Rabbit Ears

A modified version of VyseTV by ayman700-UX (GPL-3.0). Branch `rabbit-ears`, started from
`655cf26` (VyseTV 1.0.7), 3 December 2026. Local only: not pushed, not built, not on any TV.

## Test output

NOT RUN. This Mac has no Flutter 3.47.1 (`~/flutter` is 1.24), so `flutter analyze` and
`flutter test` have not been run. Nothing below is compiled or tested.

## Phase 1: rebrand (`2ab89a3`)

- Name "Rabbit Ears" in app text, window titles, Android/iOS/tvOS/macOS/Tizen/webOS/web display
  names, installer names, update-list titles, test expectations.
- Icons on every platform from `branding/rabbit_ears_icon.png`:
  `swift tool/branding/make_icons.swift`. webOS icons are now 80 and 130 px (were 96 and 144).
- Default theme: accent `#2F7CF6` on navy `#0B1A33`. New in-app logo, wordmark and intro.
- GPL-3.0: LICENSE and copyright lines untouched; modification notice and date in README and in
  Settings > About.

### Left as it was, and why

| What | Why |
|---|---|
| Package ids (`com.vyse.vysetv`, `com.vyse.vyse_tv`, `com.vyse.vyseTv`), `Vyse.VyseTV` | A new id is a new app: settings, logins and updates are lost |
| `vyse_tv` Dart package, exe name, macOS `VyseTV.app`, artifact file names | CI, updater and scripts look for them |
| Theme id `vyse`, Jellyfin display-preferences client `VyseTV` | Stored keys |
| Downloads folder `VyseTV`, Windows registry key, install folder | Existing files would be orphaned |
| Windows `ProductName`/`CompanyName` | They decide where app data lives |
| Class names (`VyseColors` ...), `vyse_*` files, native symbols, comments, logs | Not seen by users; keeps upstream merges easy |
| Discord presence file | It posts as upstream's Discord application: says "VyseTV". On by default on desktop. Needs our own Discord app id, or default off |
| Discord invite in About | Upstream's server, labelled as the original project's |
| Old art in `assets/brand/`, `branding/` | Not deleted without a yes; the old art is no longer bundled |
| `tool/tvos/make_icons.py` | Disabled: it would bring the old mark back |
| README below the notice | Upstream's own text, labelled as such |

## Phase 2: Live TV guide (`c205034`)

**Vyse has no XMLTV guide.** It asks the Xtream portal per channel (`get_short_epg`) as rows
appear: 220 ms wait, 3 at a time, kept in memory only. So there was no 44 s parse to cut.

Estimate from the code (not measured): first guide text takes 0.22 s + (rows / 3) x one request.
For 8 rows at 1 s a request that is about 3 s, every launch.

- `lib/data/live_tv/guide_cache.dart`: `live_guide.json` in the app's support folder. Next 24 h,
  times and titles, up to 800 channels, channel names hashed (a portal key holds the password).
- Rows show the kept guide as soon as the file is read, then are asked again and swapped.
- Each request now asks for 24 programmes (was 2, then 4), so the copy is useful the next day.
- The player's own now/next request is no longer shared with the row's.
- Memory: a row keeps descriptions for its first 3 programmes only; the kept copy stops at 800
  channels. The file is written 30 s after answers, and on leaving the page or the app.
- A channel list over 200 KB is parsed with `compute`.

Not done: the channel list itself is still downloaded on every open, so rows (and their kept
guide) appear only after it arrives. Caching it is the next speed step. M3U playlists have no
guide at all, as before; adding XMLTV would be a new feature.

## Review

A fresh Sonnet reviewer read both commits (3 December 2026): verdict FIX, no compile errors
found by reading. All six points are fixed in the commit after `c205034`. Layout with the longer
name on narrow screens is unchecked.

Before handing out binaries: push the branch, so the source link in About and README is true.

## Build

1. Push the branch: `git push -u origin rabbit-ears`.
2. `gh workflow run Build --ref rabbit-ears -f platform=webos` (the repo variable
   `LG_NDK_LICENSE` and secret `SERVER_CONFIG` are already set).
3. The `.ipk` keeps the name `com.vyse.vysetv_1.0.7_arm_older-webos.ipk` and the app id, so it
   replaces VyseTV on the TV. The TV shows a new name after a reinstall or restart.

Locally, with Flutter 3.47.1: copy `lib/data/server_config.example.dart` to
`server_config.dart`, then `flutter pub get`, `flutter analyze`, `flutter test`.
