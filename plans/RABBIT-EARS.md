# Rabbit Ears

A modified version of VyseTV by ayman700-UX (GPL-3.0). Branch `rabbit-ears`, started from
`655cf26` (VyseTV 1.0.7), 3 December 2026.

## Test output (3 December 2026, Flutter 3.47.1, macOS)

- `flutter analyze`: 3 info notes, all in files this branch does not change. No errors or warnings.
- `flutter test`, original `655cf26`: 1540 passed, 26 skipped, **63 failed**.
- `flutter test`, this branch: 1561 passed, 26 skipped, **63 failed**: the same 63 tests, none new.
  The 21 more that pass are this branch's own (`live_guide_cache_test.dart`,
  `playlist_guide_test.dart`, `startup_speed_test.dart`).
- The 63 old failures (Usenet settings, phone-size walks, guard checks, Up next and others) were
  not investigated.
- Not run: anything on a TV.

## Phase 1: rebrand (`15061fb`)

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

## Phase 2: Live TV guide

**Vyse had no XMLTV guide.** It asked an Xtream portal per channel (`get_short_epg`) as rows
appeared, and M3U playlists had no guide at all. So there was no 44 s parse to cut here.

### XMLTV for playlists

- The guide address is the playlist's own `url-tvg` / `x-tvg-url` header. A playlist added
  earlier is looked at once, then remembered. Needs no Xtream API.
- `xmltv.dart`: reads the file in pieces, keeping only this playlist's channels (by `tvg-id`,
  else by name) for the next 24 h, with
  descriptions for the next 6 h only. Gzipped or plain. Runs off the interface's thread.
- `playlist_guide.dart`: shows the slim copy (next 24 h, no descriptions) at once, then
  downloads the full guide and swaps it in. Again after 3 h; a failure keeps the copy.
- The playlist page shows what is on under each channel; the player shows now and next.
- A playlist's guide loads when that playlist is opened; one is read at a time. Deleting the
  playlist deletes it.
- Unchecked: where the TV puts temporary files (a RAM-backed /tmp would hold the download).

### Xtream portals (`b0b18a3`)

- Rows keep the next 24 h on the device (`live_guide.json`, channel names hashed) and show it at
  once next run, then ask the portal again. 24 programmes per request (was 2, then 4).
- A channel list over 200 KB is parsed off the interface's thread.

## Speed-ups

| Change | Effect (from the code, not timed on the TV) |
|---|---|
| Intro 3.6 s + 0.65 s fade -> 1.6 s + 0.35 s | about 2.3 s sooner on every start |
| Saved and fetched playlists over 200 KB read off the interface's thread | no freeze with thousands of channels |

Looked at and left: startup already reads its settings in parallel and caps picture memory;
channel logos are already decoded at their shown size.

Not done, for later:
- A portal's channel list is still downloaded on every open (it would help only Xtream
  portal users).
- With no portal saved, opening Live TV searches the web for portals, even when a playlist is
  saved. Skipping that is a behaviour change, so it needs a yes.
- A saved playlist is never refreshed: a new daily playlist means removing and adding it.

## Review

Two fresh Sonnet reviewers (3 December 2026), both FIX: 6 points on the rebrand and the portal
guide, 8 on the XMLTV guide and speed-ups. All are fixed; the second round of fixes was not
reviewed again. Layout with the longer name on narrow screens is unchecked.

## Build

`git push -u origin rabbit-ears`, then `gh workflow run Build --ref rabbit-ears -f platform=webos`
(needs the repository variable `LG_NDK_LICENSE` and the secret `SERVER_CONFIG`). The `.ipk` keeps
the name `com.vyse.vysetv_<version>_arm_older-webos.ipk` and the app id, so it replaces VyseTV on
the TV. The TV shows the new name after a reinstall or restart.

Locally, with Flutter 3.47.1: copy `lib/data/server_config.example.dart` to
`server_config.dart`, then `flutter pub get`, `flutter analyze`, `flutter test`.
