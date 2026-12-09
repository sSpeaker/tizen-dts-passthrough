# eARC loopback: how the analysis went and what was found (2026-12-06 → 2026-12-08)

This is the analysis log for the session that got DTS / DTS-HD bitstream from an HDMI source through the TV
to the soundbar. It follows the order of the work: each hypothesis, how it was checked, and what came out of it.
The final mechanism and the apply/undo commands are in [`earc-loopback/README.md`](../earc-loopback/README.md);
this file explains how we got there.

Times are local (CET), as reported by the TV. Setup: Samsung S93 (`T-PTMCDEUC-2220.4`, Tizen 9.0,
kernel 5.4.77 armv7), soundbar HW-Q990H on HDMI3/eARC, NVIDIA Shield on HDMI4.

---

## 0. Starting point

What we already had when the session started (from this repo and `/opt/dtspatch` on the TV):

- **Stage A (EDID) solved.** `det3.ko` (WriteEDID detour) + `DATA_RELOAD` + `hpdz.ko` make HDMI4 advertise
  DTS and DTS-HD, and the Shield sends them as bitstream.
- **The last hop was stuck.** The TV decoded DTS to PCM before eARC. The working theory came from the owner's notes:
  `dev_audio_info_update_to_earc_tx` (in `sdp_alsa.ko`) builds the 8-byte eARC descriptor, AC3 (`r5==2`) has a
  passthrough case, and DTS (assumed `r5==3`) falls through to the default (decode).
- **Earlier patches on that theory did nothing.** `earcdts.ko` / `earcdts2.ko` / `earcdts3.ko` sent the `r5==3`
  case into the AC3 branch. `earcrev.ko` was the rollback, and it was not clear whether it had been applied.

The first step was to check the TV state (uptime 8 h 52 min, `sdp_alsa.ko` md5 identical to the offline copy in
`/opt/dtspatch`) and then take `sdp_alsa.ko` apart offline, without changing anything on the TV.

---

## 1. `sdp_alsa.ko`: why "DTS → AC3 branch" could never work

**Method.** `objdump` of the module plus a small pyelftools script that resolves relocations, so every
`movw/movt` pair shows the string or symbol it points to. That helper became `earc-loopback/kdis.py`.

### 1.1 `r5` is not the input codec
The function that formats `[#eARC-TV-AUD] %s Format[%s] ...` indexes a string table in `.rodata` with the same
register. The table is the **eARC output format enum**:

| r5 | format | r5 | format |
|---|---|---|---|
| 0 | TEST | 6 | ES MAT |
| 1 | PCM | 7 | PS PCM |
| 2 | PCM MC | 8 | PS AC3 |
| 3 | **ES AAC** | 9 | PS EC3 |
| 4 | ES AC3 | 10 | PS MAT |
| 5 | ES EC3 | 11 | Default PCM |

So `r5==3` is **AAC**, not DTS, and the earcdts* patches redirected a case that never happens for DTS.
**There is no DTS value in the enum at all.** The eARC output path has no DTS format to select.

### 1.2 The hardware bypass knows DTS, but nothing turns it on for DTS
- `lldAio_SpdTx_Hw_Bypass_set` (SPDIF/eARC TX hardware bypass) has cases for several codecs, including one
  that looks like DTS (codec 3 → mode 4). So the silicon can pass it.
- The only callers go through `devAio_SPDTxBypassModeSet`, which is called from `audio_asb_test_put` (a factory
  test control), `spdif_out_signal_put` and `dev_audio_aio_init`. None of them is in the normal playback path.

### 1.3 The HDMI-in callback handles AC3/E-AC3 only
`dev_aio_spdifrx_callback` (HDMI-RX audio state changes: PCM LOCK / ES LOCK / UNLOCK) calls
`spdif_bypass_mode_put` with different values for AC3 and E-AC3. **For DTS it is not called at all.**

### 1.4 The ALSA format table maps DTS to PCM
The table at `.rodata+0x12a8` translates input format → eARC format:

| input | → eARC enum |
|---|---|
| ES DTS NEO | 1 (PCM) |
| ES DTS | 1 (PCM) |
| ES DolbyDigital | 4 (ES AC3) |
| PCM | 1 (PCM) |
| ES AAC | 3 (ES AAC) |
| ES DolbyDigitalPlus | 5 (ES EC3) |

This explains an older observation: setting `amixer numid=20` (`spdif out format`) never changed anything,
because DTS is turned into PCM here first.

---

## 2. Live comparison: AC3 vs DTS on the TV

**Method.** Generated two 2-minute 5.1 test clips with ffmpeg (440 Hz tone, AC3 and DTS at 768 kbit/s), pushed
them to the Shield, played them in Kodi through adb (passthrough for AC3/E-AC3/DTS/DTS-HD/TrueHD was already on),
then read `amixer` controls 152/149/20/182 and filtered `dmesg` on the TV. The Shield's view of the EDID
(`/sys/kernel/debug/tegradc.0/edid`) confirmed that DTS and DTS-HD were advertised.
(The soundbar's IP Control API at :1516 answered `400 Bad Request` to `createAccessToken`, so the owner's eyes
on the soundbar display were the reference.)

**AC3 clip:**
- `hdmi in codec info` = 2, but `spdif out format` still = 3 (PCM) on the ALSA side.
- `PT Format[PS AC3]` appeared only **after** `AV_SYNC(LOCK) Codec[11]` from the DSP. So the passthrough format
  is chosen when the **DSP decoder** reports its codec, not by avocd or the ALSA setting.

**DTS clip:**
- `hdmi in codec info: DTS`, ES LOCK on the HDMI-RX side.
- `EARC OUT Format[Defalut PCM]`, `2-ch L-PCM`, `use alsa info` in the eARC state machine.
- No `PT Format` line at all. The DSP only logged `AV_SYNC(UNLOCK) Codec[50]`.

### 2.1 The decision point: `StaDoError`
The `AV_SYNC(LOCK) Codec[%d]` message lives in `StaDoError`. On a lock event with the passthrough flag set,
it maps the **DSP's own codec numbering** to a PT format:

| DSP codec | PT format |
|---|---|
| 11 | PS AC3 |
| 12 | PS EC3 |
| 14 / 15 | PS MAT |
| 47 | PS PCM |

(The codec name table in `.rodata` lists DTS, DTS LBR, TRUEHD, MAT and others, but there is no PT case for DTS.)
For DTS the DSP firmware never sends a passthrough LOCK, only UNLOCK with codec 50.

**Conclusion at this point:** DTS passthrough through the TV's DSP path is impossible without changing the DSP
firmware, which is opaque. Every layer we could see (eARC enum, ALSA table, HDMI-in callback, DSP PT mapping)
rejects DTS independently. Patching one of them would not help.

### 2.2 Dead end: `audio asb test`
`audio_asb_test_put` does call the hardware bypass, but it is a factory test path. It runs a test and reports
a result; it does not switch the playback route. Dropped.

---

## 3. The turn: "non-hdmi-loopback" in the eARC descriptor

Every eARC descriptor line in the log ended with the same flags:

```
tztv_hdmi_soc_alsa_set_earc_audio_info : (param_cnt=8) [out_on][spdif][type:0][Fs:4][width:24][ch_num:2][non-hdmi-loopback][aud-bypass]
```

`non-hdmi-loopback` suggested a second mode in which eARC TX takes audio **directly from HDMI-RX** instead of the
DSP. A string search over all modules in `/lib/modules/5.4.77` found it in only one: **`sdp_hdmi.ko`**
(copied offline, md5 checked against the TV).

### 3.1 The descriptor field is a red herring
In `sdp_hdmi.ko`, `tztv_hdmi_soc_alsa_set_earc_audio_info` validates the 8 bytes and
`sdp_swi_set_earc_alsa_info` stores the "loopback" byte (around `+0x22c34..c38`), but nothing reads it to choose
the source. Setting it from the ALSA side would not have changed the route.

### 3.2 The real switch is in the eARC TX state machine
`sdp_hdmi_earctx_state_machine` has two configuration branches: **`use alsa info`** (DSP output, what we saw) and
**`use hdmi info`** (raw HDMI-RX audio). The branch depends on a flag at **`+0x22c24`**.

Who writes `+0x22c24`?
- `sdp_hrx_init_platform_params` clears it at boot.
- **`tztv_hdmi_stc_earc_arc_loopback_ctrl(is_earc, enable)`**, an exported function, sets `+0x22c24`
  (eARC) or `+0x22c25` (ARC). Nothing in the firmware calls it. It looks like a factory/debug entry point.

Who acts on it?
- **`hrx_set_enable_arc_or_earc_hmon`** reads `+0x22c24`. When it is set, it points the HMON audio mux and the
  clock/reset mux at the HDMI-RX port, so HDMI-RX audio goes straight into eARC TX.
- It is called when HPD goes high on the eARC port (`sdp_hdmi_toggle_hpd_high`), so an HPD toggle on the soundbar
  port re-runs it.
- The loopback source port is another field (`+0x22c1c`), initialised to 0. Port 0 is **HDMI4** on this TV,
  where the Shield is.

### 3.3 First test (22:23–22:25)
Two one-shot modules (init returns −1, so nothing stays loaded; `Operation not permitted` from insmod is normal):
- `lpon.ko` / `lpoff.ko`: call `tztv_hdmi_stc_earc_arc_loopback_ctrl(1, 1/0)`.
- then the existing `hpdtog_p2.ko`: 1.5 s HPD toggle on the soundbar port.

The log after the toggle showed eARC renegotiation and `earc HMON : is_arc_en = 0 : is_earc_en = 1`. The kernel log
did not clearly show the state machine reconfiguring, and the analysis went on into the HPD code.
**Then the owner reported: sound from the soundbar, and the soundbar shows DTS.** First DTS bitstream on eARC.

---

## 4. A false success and the uptime rule

Around 22:40 the owner reported that DTS-HD, DD+ and TrueHD also worked and YouTube on the TV still had sound.
When the agent tried to copy the modules from `/tmp` to `/opt/dtspatch` at 22:47, they were gone: **the TV had
rebooted silently at ~22:29**, about 4 minutes after the loopback was enabled (MICOM log:
`ErrorState(0x06), NONE process call reboot`, `WDC(22)`). The cause is still unknown.

So the 22:40 checks ran on an **unpatched** TV and did not count. That also explains why YouTube seemed fine.
The owner set a rule: check TV uptime before and after every test, and treat a result as invalid if it reset.
(Saved in memory as `tv-check-uptime`.)

---

## 5. Simplified chain, retested on a clean boot (22:51 → 23:17)

The owner suggested, and the agent had also considered, that with loopback the **codec-mask patch
(`dtspatch.ko`, 0x1406 → 0x1C86) is not needed**, because audio no longer passes through the TV's audio policy,
and that **one HPD toggle on the soundbar port is enough** if the loopback flag is set before it.

New order on a fresh boot (uptime 22 min, everything stock):

1. `lpon.ko`: set the loopback flag
2. `hpdtog_p2.ko`: one HPD toggle on the soundbar port (HMON now routes HDMI4 → eARC)
3. `det3.ko` + `DATA_RELOAD`: DTS/DTS-HD EDID on HDMI4
4. `hpdz.ko`: HPD on HDMI4 so the Shield re-reads the EDID

Checks after applying: the Shield's EDID had DTS and DTS-HD; `rb.ko` reported the **original mask 0x1406**;
`Audio Codec Format : 0x1406`; `earc HMON ... is_earc_en = 1`.

**Owner result at 23:17 (uptime 48 min, no reboot):** DTS / DTS-HD and the Dolby formats reach the soundbar, and the
soundbar shows the right format each time. **But TV apps (YouTube) have no sound** while loopback is on, because
eARC now carries only HDMI4.

---

## 6. Instant switching without HPD (`lpset0` / `lpset1`)

An HPD toggle drops eARC for about 1.5 s, which is too disruptive for switching on every source change. Since
`hrx_set_enable_arc_or_earc_hmon` is the function that actually moves the mux, the next modules call it directly:

- `lpset1.ko` / `lpset0.ko`: set the flag to 1/0, then call
  `hrx_set_enable_arc_or_earc_hmon(hrx, is_arc=0, is_earc=1)`. The address is found relative to the exported
  `tztv_hdmi_stc_earc_arc_loopback_ctrl` (+0x27cf8).
- **Guards:** before writing anything, the module checks the instruction words at known offsets of both
  functions. On a mismatch (for example after a firmware update) it returns `EIO` and changes nothing.

Results:
- `lpset0` at 23:18 (uptime 49 min): the log shows `src[MULTIMEDIA DEC0]`, `pass-thru[0]`. **The owner confirmed TV
  app sound came back with no eARC drop.**
- `lpset1` at 23:19 (uptime 50 min): **confirmed by the owner on 2026-12-08** (loopback back on, no HPD).

Stability: on 2026-12-08 12:15 the TV had been up for 1 day 13 h 46 min, still with the EDID change and
the original mask. No reboot since 22:29 on the 6th.

---

## 7. Summary of findings

| # | Finding | Where |
|---|---|---|
| 1 | `r5` in `dev_audio_info_update_to_earc_tx` is the eARC **output** enum; 3 = AAC; the enum has no DTS | `sdp_alsa.ko` |
| 2 | The ALSA format table maps ES DTS and DTS NEO to PCM | `sdp_alsa.ko` `.rodata+0x12a8` |
| 3 | `dev_aio_spdifrx_callback` sets bypass mode for AC3/E-AC3 only | `sdp_alsa.ko` |
| 4 | The PT format is chosen in `StaDoError` from the DSP's codec ID (11/12/14/15/47); no DTS case, and the DSP never locks DTS in passthrough | `sdp_alsa.ko` + DSP firmware |
| 5 | The hardware SPDIF/eARC bypass supports DTS but is used only by test/init paths | `sdp_alsa.ko` |
| 6 | The `hdmi-loopback` byte in the eARC descriptor is stored but not used for routing | `sdp_hdmi.ko` |
| 7 | The eARC TX state machine has a "use hdmi info" branch driven by flag `+0x22c24` | `sdp_hdmi.ko` |
| 8 | The exported `tztv_hdmi_stc_earc_arc_loopback_ctrl` sets that flag; firmware never calls it | `sdp_hdmi.ko` |
| 9 | `hrx_set_enable_arc_or_earc_hmon` applies the flag to the HMON mux; it runs on eARC-port HPD or can be called directly | `sdp_hdmi.ko` |
| 10 | Loopback source = port index `+0x22c1c`, default 0 = HDMI4 | `sdp_hdmi.ko` |
| 11 | With loopback, the codec-mask patch is unnecessary and one HPD toggle (or none, with `lpset1`) is enough | live test |
| 12 | Loopback on = eARC carries only the HDMI port; TV apps are silent until `lpset0` | live test |

**In one sentence:** the TV's DSP path cannot carry DTS at any layer, but `sdp_hdmi.ko` contains an unused
factory route that sends raw HDMI-RX audio straight to eARC TX. Turning that route on bypasses the DSP, and every
bitstream format, DTS and DTS-HD included, reaches the soundbar unchanged.

---

## 8. Dead ends (do not repeat)

- **earcdts / earcdts2 / earcdts3** (DTS → AC3 branch in `dev_audio_info_update_to_earc_tx`): wrong premise
  (r5 = output enum).
- **`amixer numid=20` (`spdif out format`)**: overridden by the DTS → PCM table.
- **`audio asb test`**: factory test, not a route switch.
- **The `hdmi-loopback` byte in the eARC descriptor**: stored, never used for routing.
- **Trusting a result without checking uptime**: the 22:40 "everything works" was a rebooted, unpatched TV.

---

## 9. Open items

- **Automatic switching:** watch the active TV source; HDMI4 → `lpset1`, everything else → `lpset0`.
- **Boot-time applier** (everything is RAM-only and is lost on reboot): `lpon` → `hpdtog_p2` → `det3` →
  `DATA_RELOAD` → `hpdz`, with a firmware-version check first. Later as a Vetro plugin.
- **Other HDMI ports** as the loopback source (`+0x22c1c` is fixed at 0 = HDMI4), and the EDID detour for them.
- **Atmos** not tested yet (expected to work, same raw path).
- **Cause of the 22:29 silent reboot** on 2026-12-06. Not seen again on the simplified chain.
  *Update 2026-12-09:* the same MICOM signature (`ErrorState(0x06)`, `WDC` +1) is produced by a leaked
  `sdp-hdmi/get` power reference when the TV enters standby (`docs/05-tv-environment.md`). Whether that is what
  happened at 22:29 was not verified: the log of that boot is gone.

## 10. Artifacts

- Module sources and binaries: `earc-loopback/` (`lpon`, `lpoff`, `lpset0`, `lpset1`, `kdis.py`); on the TV in
  `/opt/dtspatch/`. md5 sums of the repo copies match the TV copies.
- Test clips: generated with ffmpeg (`lavfi` sine + black video, `-c:a ac3` / `-c:a dca -strict -2`), stored on
  the Shield in `/sdcard/Movies/test_{ac3,dts}.mkv`.
- Commits so far (local, not pushed): `0eecab1`, `a43f921`, `c461dc8`.

## Session notes

- The session ran on Fable 5.2 and Opus 5.5; the owner switched models a few times.
- On 2026-12-08 a safety classifier stopped the agent's attempts to write this detailed log several times (in the
  chat and in the README). Only short status bullets reached the repo then. This document fills that gap.
