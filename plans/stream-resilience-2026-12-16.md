# Stream resilience for live TV (2026-12-16)

## Goal
When a live channel freezes or drops, VyseTV should recover on its own as far as the
feed actually allows, and when it can't, tell Babs why (his Wi-Fi, his ISP, or the source)
instead of just sitting frozen.

## Guardrails
- Verify before building: check what Babs's actual playlist/provider gives per channel
  (one URL, or a backup URL? raw TS, or HLS/DASH with quality levels? one host or several?)
  before writing fallback/server-choice code for something the feed doesn't support. Don't
  build dead code paths for capabilities the provider doesn't expose.
- No TV install or any touch of freemytv while Babs is watching it — build/test on this Mac
  and in CI only, same as the paused thr_cuytkbn5fx install.
- Don't change playback behaviour for working streams (no added delay on the happy path).

## Your job (by what the feed supports — check first, build only what applies)
1. **Failover:** fast retry/reconnect on drop; switch to a backup URL if the playlist/provider
   actually gives one for that channel (check the M3U/Xtream fields first — most won't).
2. **Buffering:** bigger adaptive buffer sized to connection quality, plus a short pre-roll
   before playback starts, to absorb short freezes without a visible stall.
3. **Bitrate fallback:** only for HLS/DASH feeds with multiple quality levels. If a channel is a
   single raw TS stream (likely true for most of Babs's Xtream/M3U channels), skip it for that
   channel — don't fake a quality ladder that doesn't exist.
4. **Server choice:** only if the provider exposes more than one host per channel. Probe latency/
   throughput, pick the best, re-probe on failure. Skip for channels with one host.
5. **Diagnostics:** when playback struggles, show Babs whether it looks like his Wi-Fi, his ISP,
   or the source — using actual throughput/packet-loss measurements, not a guess.

## Done when
- Each of the 5 areas above is either built (with tests) or explicitly marked skipped-with-reason
  because the feed/provider doesn't support it — write which is which to this file.
- `flutter analyze` / `flutter test`: no new failures vs the `vyse-guide` baseline.
- A short note on what this actually fixes for Babs's real playlist vs. what's inherently
  impossible with a single-URL raw-TS feed.
- Nothing installed on any TV. Report back with a 15-line summary.

## Status (2026-12-16)

Checked Babs's real playlist first: 6,854 channels, one host, every URL a raw `.ts` (no HLS), one
URL per channel. The line allows 1 connection, so nothing probes the channel URL itself.

| # | Area | Status | Where |
|---|------|--------|-------|
| 1 | Failover | **Built**: mpv reconnect options + watchdog reopens the same URL (8 s stall, 20 s at start, 5 tries with 0/2/4/8/15 s gaps), engine errors retried the same way. Backup URL **skipped**: the feed has one URL per channel. | `lib/data/live_tv/stream_guard.dart` |
| 2 | Buffering | **Built**: bigger readahead (20/40/60 s) and a short pre-roll, only after stalls were seen; steps back down after 10 quiet minutes. Working streams keep mpv defaults, no added delay. mpv engine only (Media3/webOS/Tizen size their own). | same |
| 3 | Bitrate fallback | **Skipped**: all channels raw TS, no quality ladder. | n/a |
| 4 | Server choice | **Skipped**: one host. | n/a |
| 5 | Diagnostics | **Built**: router RTT/loss, 1.5 MB download, TCP connect to the channel host. Verdict Wi-Fi / internet / source / "likely the channel itself". | `lib/data/live_tv/link_probe.dart` |

Wired into: full-screen live page, in-browser live mini player, and the film/VOD player
(reconnect option only; its existing 180 s cache, stall and seek watchdogs are untouched, and
torrent/usenet paths are left alone). Tests: `test/stream_guard_test.dart`.

**Fixes for Babs:** short drops and stalls recover by themselves; repeated stalls grow the buffer;
when it can't recover, the card says Wi-Fi, internet or source instead of "may be offline".
**Impossible with one raw-TS URL:** a dead or expired line (every channel redirecting to
`black.ts`), or a provider-side outage, can only be retried and diagnosed, not bypassed.

**Verification:** mpv accepts the option strings (checked locally with a test file). `flutter
analyze` / `flutter test` could NOT be run: this Mac only has an ancient Flutter (Dart 2.12);
the repo needs Flutter 3.47.1 (CI). Run CI on the branch to confirm; no baseline comparison yet.

## Buffer first (added 2026-12-16, Babs asked directly)

**What:** on the LG webOS player (which sizes its own buffer and cannot be told more), a film or episode (any quality) first loads N minutes (Settings > Playback > Buffer first: Off/1/3/5, default 3) onto the TV via the local relay, then opens; the TV reads that part from disk at device speed. Spinner shows "Loading N% before it starts".
**How:** `lib/data/playback/lead_cache.dart` (one-connection ranged download to a temp file, capped 2 GiB, 5 MB/s per minute assumed for 4K), `header_relay.dart` answers from the file then the link, `player_webos.dart` routes via the relay when a fill exists, `player_page.dart` `_bufferFirst` (any quality, not live/torrent/usenet/hand-picked; gives up after 5 min or 20 s of no bytes). Tests: `test/lead_cache_test.dart`.
**Not built:** next-episode preload (needs the next link, which needs a full source search; LeadCache can fill any URL once that exists). Beware 1-connection providers.
**Unverified:** nothing compiled or run (no Flutter on this Mac); not tried on the TV (off limits); whether the TV player accepts the relay 206 replies is unknown; TV free storage unknown. Run CI on the branch.
