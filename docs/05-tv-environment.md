# TV environment reference

## Access
- root SSH on **port 2222** (Vetro "SSH server" shard). Commands run through the Vetro root agent (serial
  queue) — keep them short/non-blocking.
- Firmware `T-PTMCDEUC-2220.4`, Tizen 9.0, kernel Linux 5.4.77, 32-bit ARM.

## Kernel / audio
- `tztv_hdmi_switch_api.ko` — builds & writes the per-input EDID (STAGE A target). Base anchored on
  `tztv_hdmi_switch_get_audio_cap`.
- `sdp_alsa.ko` — SoC audio: HDMI-in decoder, SPDIF/eARC TX formatter, HW bypass. ALSA card0.
  Useful controls: `hdmi in codec info` (numid 152), `hdmi in sf info` (149), `spdif out format` (20),
  `pass through out` (182), `earc out enable` (35). Kernel debug line `[ADBG] ... co[IN:OUT]` shows the live
  input->output codec mapping.
- HDMI-RX power gate: `/sys/devices/platform/sdp-power/devices/sdp-hdmi/get` (echo 1 to wake before EDID ops)
  and `.../sdp-hdmi/put` (echo 1 to release). **Every `get` needs a `put`**, see the next section.

## Standby crash from a leaked sdp-hdmi reference
Found 2026-12-09 while debugging TV reboots under the auto-switch shard
([vetro-dtspass](https://github.com/sSpeaker/vetro-dtspass)).

`get` takes a power reference on `sdp-hdmi`. If it is never released, the block is skipped when the SoC suspends
for standby: the log shows `[sdp-power] async suspend (sdp-hdmi) started` / `finished` with no
`[sdp_runtime_pm] sdp-hdmi suspended.` in between. `thread_hdmi_rx` keeps running while the display path is
clock-gated (`[sdp_runtime_pm] sdp_dp_main: calls in suspend from thread_hdmi_rx.` once per second). When the
source has no signal, the HDMI-RX error report reads a display register and the SoC answers with a bus error:

```
3272.399  [sdp-power] get sdp-hdmi                          <- never released
3286.022  [PWR] changed state <standby>
3302.637  [PWR] changed state <lowpower>
3303.089  [sdp-power] async suspend (sdp-hdmi) started / finished     (skipped: still in use)
3316.432  [HDMIRX-SOCITE] == SOCITE_HSM_Error (type3 : Nosig_ENV)
3316.494  pontusm sdp_buserr_show start
3316.496  [name:sDPDE base:0x034c0000] ErrInfo(RESP_R) ErrCode(TIMEOUT) Addr(0x00700fe4)
3316.497  Unhandled fault: imprecise external abort (0x1406) at 0x00000000
3316.497  send signal from KERNEL, SIG : 7, avocd(836)      <- SIGBUS; the TV reboots about 20 s later
```

After the reboot the MICOM status reads `ErrorState(0x06), NONE process call reboot` and `WDC(n)` is one higher.

Control run, same patch chain plus `echo 1 > .../sdp-hdmi/put` after the HPD toggles: `sdp-hdmi suspended.` is
logged, no bus error, no reboot in 180 s of standby, normal wake. The loopback was ON in both runs and nothing
was touched during standby, so the loopback, the `lpset` modules and the EDID detour are not the cause.

The kernel log does not survive the reboot (no pstore) and `dmesg` wraps in about ten minutes, so the lines
above were streamed off the TV while it happened: `cat /dev/kmsg > /dev/tcp/<host>/<port>` from a detached bash.

## Userspace audio
- `avocd` (`/usr/bin/avocd`, `avocd-launcher.service`, `Restart=always`, pidfile `/tmp/.avocd.pid`) — audio
  policy daemon; picks eARC output format. D-Bus iface `org.tizen.tv.avoc.AvOutputControl` at
  `/org/tizen/tv/avoc`. Logs under dlog tag `AVOC` (needs plog on).
- `tvs-daemon` — hosts `libgsttvaudiosink.so` which calls `avoc_set_audio_information(...)`.
- Settings store: buxton2 (`buxton2ctl get system db/...`), e.g. `db/avoc/earc_enable`,
  `db/acm_service/audio_format_by_user`. Digital-output-format menu value is read here.

## Logging
- dlog: `dlogctrl -p` (show config), `-k plog -s 1` (enable platform logs). Buffers: `dlogutil -b system|main`.
  Config `/opt/etc/dlog.conf` (backup `.bak-2026-12-06`). Default `plog=0` (platform logs off).

## V4L2 / EDID
- EDID get/set via `VIDIOC_G_EDID`/`VIDIOC_S_EDID` on the HDMI-RX V4L2 node (edidtool `get`/`set`).
- EDID recompose trigger: V4L2 control `DATA_RELOAD` id `0x00A009CF` on `/dev/video28`
  (`edidtool ctrl /dev/video28 00A009CF 1`).
- The source's view of the negotiated EDID (for verification) on the Shield:
  `adb shell su -c 'cat /sys/kernel/debug/tegradc.0/edid'`.

## Soundbar (verification sink)
- Samsung HW-Q990H, Samsung IP Control JSON-RPC over HTTPS on **:1516** (`createAccessToken`, then
  `getCodec`, `volumeControl`, `powerControl`, `inputSelectControl`). `getCodec` is the ground-truth of what
  actually arrives over eARC (PCM vs DTS vs MAT...).

## .NET on the TV
- `/usr/bin/dotnet` runs framework-dependent net6.0 assemblies (this is how `edidtool` and the physmem
  primitive run). The TV refuses arbitrary native ARM binaries.
