# TV-side config (not part of the .ipk)

Device-level settings that make the Guide key launch VyseTV, system-wide, instead of the
TV's own Live Menu. Not shipped in the app package: a one-time change on the TV itself,
install instructions below. One file so far:

## com.webos.keyaction.json

webOS keeps the remote's Guide key a system key: `/etc/configd/layers/base/com.webos.keyaction.json`
decides what it opens (by default `com.webos.app.livemenu`; LG's own Japan layer at
`/etc/configd/layers/country/JPN/com.webos.keyaction.json` swaps in `com.webos.app.tvguidejpn`
the same way — this file follows that exact, LG-documented pattern).

This override points `tvGuide` at VyseTV instead, with `{"vyseGuide": true}` in the launch
params. The app's own `registerApp` (packages/vyse_webos/webos/vyse_webos_plugin.cc) is told
about every launch and relaunch with that param, cold start or already running, and opens the
guide screen (lib/screens/shell/shell.dart, `_openGlobalGuide`).

Install (SSH root, devmode):

```
scp webos/tv-config/com.webos.keyaction.json root@<tv-ip>:/etc/configd/layers/overlay/com.webos.keyaction.json
ssh root@<tv-ip> reboot
```

Undo: delete that file and reboot again — the base layer's own `com.webos.app.livemenu`
behaviour comes back.
