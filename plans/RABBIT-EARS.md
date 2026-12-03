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

## Phase 2: Live TV guide

**Vyse had no XMLTV guide.** It asked an Xtream portal per channel (`get_short_epg`) as rows
appeared, and M3U playlists had no guide at all. So there was no 44 s parse to cut here.

### XMLTV for playlists (the owner's choice, 3 December 2026)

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

### Xtream portals (`c205034`)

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
- A portal's channel list is still downloaded on every open (the owner's portal answers 451, so
  caching it would not help them now).
- With no portal saved, opening Live TV searches the web for portals, even when a playlist is
  saved. Skipping that is a behaviour change, so it needs a yes.
- A saved playlist is never refreshed: a new daily playlist means removing and adding it.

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
