# eARC HDMI-RX loopback — DTS bitstream reaches the soundbar (WORKING 2026-12-06)

**Result:** with the loopback enabled, DTS from the Shield (HDMI4) plays on the HW-Q990H and the soundbar
shows **DTS**. The TV DSP is bypassed: eARC TX takes the raw HDMI-RX audio of port 0 (= HDMI4).

## Why the earlier routes failed (sdp_alsa.ko, offline RE)
- `dev_audio_info_update_to_earc_tx(r5=fmt,...)`: r5 is the **eARC output format enum**
  (1 PCM, 2 PCM MC, 3 ES AAC, 4 ES AC3, 5 ES EC3, 6 ES MAT, 7 PS PCM, 8 PS AC3, 9 PS EC3, 10 PS MAT, 11 Default PCM),
  NOT the input codec. r5==3 is AAC -> the earcdts* patches could never work.
- ALSA `spdif out format` -> internal format table (`.rodata+0x12a8`): ES DTS and NEO ES DTS map to **PCM**.
- PT format is chosen in `StaDoError` on a DSP AV_SYNC(LOCK) event with pt flag: DSP codec 11->PS AC3, 12->PS EC3,
  14/15->PS MAT, 47->PS PCM. The DSP firmware never reports a passthrough lock for DTS (only UNLOCK Codec[50]).
  => DTS passthrough is impossible through the DSP path without the opaque DSP firmware.

## The way around (sdp_hdmi.ko)
- eARC TX state machine has two sources: `use alsa info` (DSP output) and `use hdmi info` (HDMI-RX port).
- Exported, unused-by-firmware `tztv_hdmi_stc_earc_arc_loopback_ctrl(is_earc, en)` sets flag +0x22c24.
- `hrx_set_enable_arc_or_earc_hmon()` (called on HPD-high of the eARC port, Port1) with that flag set writes
  HMON mux [+0x300] = 0x20 (c1d=1) and clkrst mux 0x2f61070=1 -> HDMI-RX audio routed into eARC TX.
- Loopback source port = +0x22c1c, init 0 (= HDMI4/Shield on this TV).

## Apply / undo (RAM only)
Modules live on the TV in `/opt/dtspatch/`; `insmod` reporting EPERM is normal (init returns -1 and unloads).

    insmod /opt/dtspatch/lpon.ko        # set the loopback flag
    insmod /opt/dtspatch/hpdtog_p2.ko   # one HPD toggle on the soundbar port -> "earc HMON : is_earc_en = 1"
    insmod /opt/dtspatch/lpset0.ko      # loopback off instantly, no HPD (TV apps get sound back)
    insmod /opt/dtspatch/lpset1.ko      # loopback on instantly, no HPD
    # full undo: lpoff.ko + hpdtog_p2.ko, or reboot the TV

The EDID detour (det3 + DATA_RELOAD + hpdz) must also be active so the source sends DTS. The codec-mask patch
(dtspatch.ko) is NOT needed with loopback.

## Status (2026-12-08)
- Working, owner-verified: DTS, DTS-HD and other formats reach the soundbar as bitstream and the soundbar shows the
  correct format. Chain used: lpon -> hpdtog_p2 -> det3 -> DATA_RELOAD -> hpdz (no mask patch, one HPD on the
  soundbar port). TV uptime was checked around every test.
- While loopback is on, the TV's own apps (e.g. YouTube) have no sound on the soundbar.
- `lpset0` / `lpset1` switch loopback off / on instantly without an HPD toggle (both owner-verified).
- Stability: no TV reboot from 2026-12-06 22:29 to at least 2026-12-08 12:15 with the EDID change and the original mask.
- Not counted: the first "DTS-HD / DD+ / TrueHD / YouTube OK" report on 2026-12-06 was made after a silent TV reboot
  (~22:29, a few minutes after the first loopback test, cause unknown), i.e. on an unpatched TV.
- Atmos not tested.

## Open
- Automatic switching by active source (HDMI4 -> loopback on, anything else -> off).
- Boot-time applier (everything is RAM-only and is lost on a TV reboot).
- Other HDMI ports as loopback source (+0x22c1c is fixed to port 0 = HDMI4).
- Cause of the 2026-12-06 22:29 reboot. A leaked `sdp-hdmi/get` reference gives the same signature when the TV
  enters standby (`docs/05-tv-environment.md`, found 2026-12-09); not verified for that boot.
