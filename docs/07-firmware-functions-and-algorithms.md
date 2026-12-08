# Firmware functions and algorithms (the reverse-engineering result)

This is the consolidated reference of **what each firmware function does** and **how the mechanisms work**,
as determined across the whole investigation (the 2026-12-05/06 foundational session and the 2026-12-06/08
loopback session). It is written as a map of the firmware, not a diary — false leads live in
[`04-attempts-and-deadends.md`](04-attempts-and-deadends.md) and are not repeated here.

Companion docs: the EDID stage narrative is [`01-edid-detour.md`](01-edid-detour.md), the audio path is
[`02-avocd-audio-path.md`](02-avocd-audio-path.md), the physmem primitive is
[`03-physmem-video40.md`](03-physmem-video40.md), and the working loopback analysis is
[`06-earc-loopback-analysis.md`](06-earc-loopback-analysis.md). This file is the function/algorithm layer
under all of them.

**Platform:** Samsung `TQ65S93CATXXC` (S90C / "PontusM"), Tizen 9.0, kernel Linux 5.4.77, 32-bit ARM.
Firmware `T-PTMCDEUC-2220.4`, build `...OSU-2023-HOTFIX-RELEASE_20260319.1`. **Every address below is resolved
for this exact build** and must be re-derived after a firmware update. Module load addresses change every boot,
so a base is anchored at runtime on an exported symbol and all offsets are relative to it.

---

## 1. The complete audio chain, by function

End to end, one HDMI source to the soundbar, with the module that owns each stage:

```
HDMI source (Shield, PC, console)
   │  DTS / DTS-HD / Dolby bitstream over HDMI
   ▼
TV HDMI-RX front end  ───────────────────────────────── sdp_hdmi.ko  (SoC HDMI receiver)
   │   - emulates the EDID EEPROM the source reads over DDC/I2C   [STAGE A]
   │   - recovers the compressed audio stream from HDMI
   ▼
SoC audio "AIO"  ────────────────────────────────────── sdp_alsa.ko
   │   - HDMI-in codec detection + decoder                        [STAGE B]
   │   - SPDIF / eARC TX formatter + hardware bypass
   ▼
audio policy daemon  ────────────────────────────────── /usr/bin/avocd  (userspace)
   │   - classifies the codec and picks the eARC OUTPUT format    [STAGE C]
   ▼
eARC TX state machine  ──────────────────────────────── sdp_hdmi.ko
   │   - two sources: "use alsa info" (DSP out) | "use hdmi info" (raw loopback)
   ▼
soundbar HW-Q990H  (eARC sink)
```

The EDID the source reads (STAGE A) is composed in a **third** module, `tztv_hdmi_switch_api.ko`, and written
into the `sdp_hdmi.ko` receiver. So three kernel modules plus one userspace daemon are in play.

---

## 2. STAGE A — EDID composition and the write chokepoint (`tztv_hdmi_switch_api.ko`)

**Purpose of the stage:** the EDID the TV presents on an HDMI input decides whether the source is even willing
to send a DTS/DTS-HD bitstream. The stock EDID does not list DTS, so the source sends PCM or a decoded stream.
We make the TV advertise DTS and DTS-HD on HDMI4.

### 2.1 Runtime base anchor
```
api_base = &tztv_hdmi_switch_get_audio_cap - 0x2d5c      # exported symbol, resolved every boot
```
All offsets below are `api_base + off`.

### 2.2 Function purposes

| Function | Offset | What it does |
|---|---|---|
| `EdidTask` / `RunEdidDataLoad` | 0x110a0 (SoC), 0x1fc64 (ext) | Entry point of an EDID rebuild. Fired by boot, by the `DATA_RELOAD` V4L2 control, or by an eARC renegotiation. Drives GetEdidTable → MakeEDID → WriteEDID for a port. |
| `GetEdidTable(source, audioType)` | 0xea5c (SoC), 0x18c20 (ext) | Returns the **base** per-port EDID table from a RAM pool of templates. This pool is what earlier attempts wrongly patched — its addresses churn every boot and a background `eArcTask` reads it concurrently. |
| `EdidUtilMakeEDID(port, outbuf, …)` | 0x55e8 | **Composes the final EDID into a buffer.** Copies the base table, then stamps per-port identity: `m_ModifyProductID`, `m_ModifyDisplayName`, `m_ModifyChromaticity`. Builds the CTA Audio Data Block from the base SAD list and syncs the feature bytes. Calls `EdidUtilSetEArcAudioInfo` to fill the eARC caps. |
| `EdidUtilSetEArcAudioInfo` | 0x8cac (body); mask imm at 0x8f58 | Fills the eARC audio-capability bitmap `g_audio_cap` from a **hard-coded mask** `movw r5,#0x1406`. The mask is the set of codecs the TV admits over eARC. It only *filters*; it does not add codecs. |
| `WriteEDID(port, buf=r7)` | 0xff84 | **THE CHOKEPOINT.** The single, deterministic, single-threaded point where the finished 256-byte EDID buffer (`r7`) goes to hardware. It is a conditional writer (see algorithm below). |
| `ext_switch_WriteEdid` | — | Branch of WriteEDID for an **external inv479x HDMI switch** chip. **Not present on this TV** — inactive branch. |
| `tztv_hdmi_soc_switch_set_edid(port, buf)` + `tztv_sys_set_edid_spi(port, buf, ver<<7)` | SoC branch @ 0x10144 | Branch of WriteEDID for the **built-in SoC receiver**. Writes buffer `r7` into the HDMI-RX over SPI. **This is the active branch on this TV** and the bytes the source actually reads. |
| `tztv_hdmi_soc_switch_request_hpd_toggle_w_time` | via `set_hpd_toggle_with_time` | Pulses hot-plug-detect on a port so the source re-reads the EDID. The exported wrapper dispatches through the global ops struct `sgHdmi_ops`. |
| `EdidSelfTest` | 0x1599c | Unused function slot (304 bytes free). Reused as the cave to host our detour handler. |

### 2.3 Algorithm: how the served EDID is produced
```
trigger (boot / DATA_RELOAD 0x00A009CF / eARC event)
  → EdidTask / RunEdidDataLoad(port=hdmi4)
      → GetEdidTable(hdmi4, audioType)              # base template from the RAM pool
      → EdidUtilMakeEDID(hdmi4, outbuf=r7)          # compose: copy base, stamp IDs, build ADB
            → EdidUtilSetEArcAudioInfo              # fill g_audio_cap under mask 0x1406
      → WriteEDID(hdmi4, r7):                        # THE CHOKEPOINT
            if  [r5+4] != 0  (external inv479x switch present)  → ext_switch_WriteEdid      # not this TV
            else (SoC, this TV)  → tztv_hdmi_soc_switch_set_edid(port, r7)
                                   tztv_sys_set_edid_spi(port+1, r7, ver<<7)   # bytes the source reads
  → source re-reads on HPD (tztv_hdmi_soc_switch_request_hpd_toggle_w_time)
```

**Two-writer fact (the detail that was being missed):** WriteEDID, GetEdidTable and RunEdidDataLoad each exist
in **two variants** — a low-address `ext_switch`/inv479x path and a high-address SoC path. The dispatch is
through the global `sgHdmi_ops` ops struct; the HPD wrapper for HDMI4 resolved to the SoC handler, so the
**SoC path is the active one**. Earlier work partly disassembled the inactive inv479x path.

### 2.4 Why the patch must inject at the chokepoint, not the tables
The served EDID is the **buffer `r7`** that MakeEDID composes and WriteEDID pushes to hardware — not the base
RAM tables. Patching the base tables failed because (a) their addresses change every boot, (b) `eArcTask` reads
them concurrently → half-modified read → TV hard-reset, and (c) MakeEDID re-copies and re-stamps them anyway.
`WriteEDID`'s SoC branch is the single deterministic, single-threaded, race-free, address-stable point.

### 2.5 Algorithm: the two applied patches (both RAM-only)

**Patch 1 — codec mask** (`dtspatch.ko`): rewrite the immediate at `api+0x8f58` from `0x1406` to **`0x1C86`**,
adding DTS (CTA format 7) and DTS-HD (format 11) to the eARC caps the TV believes the sink supports. Required
for consistency: if the served EDID advertises DTS but `g_audio_cap` does not include it, the firmware's
eARC/audio state machine faults the moment a source sends DTS and the TV hard-resets. (Readback verifier:
`rb.ko` — its insmod errno reports the current mask: ENOMSG=0x1C86 patched, EEXIST=0x1406 stock, EIO=other.)

**Patch 2 — WriteEDID code detour** (`handler3.S` + `instdetour3.S` → `det3.ko`):
1. The installer copies a 260-byte handler into the `EdidSelfTest` cave at `api+0x1599c`, using
   `probe_kernel_write` to poke read-only kernel text, then flushes the I-cache with
   `v7_flush_kern_cache_all`.
2. It overwrites one instruction at the SoC branch `api+0x10144` (`mov r2,r4`) with `bl api+0x1599c`
   (`0xEB001614`), so every WriteEDID call to the SoC detours through the handler with `r7` = the EDID buffer.
3. The installer returns `-1` so the module self-unloads; the detour stays live in the module's text.
4. **Handler algorithm** (runs with `r7` = EDID buffer): guard on product id `0x733f2d4c` (= HDMI4) and on the
   stock layout bytes (ADB header, dtd-offset `0x69`) — if they do not match, do nothing. Otherwise rewrite the
   CTA block in place:
   - grow the Audio Data Block to **7 SADs**: `0d 57 07` (LPCM 6ch) · `3d 07 c0` (DTS) · `15 07 50` (AC-3) ·
     `57 07 01` (DD+ Atmos) · `67 54 07` (TrueHD/MAT) · `5f 7e 03` (DTS-HD) · `5f 7e 01` (DTS-HD 2nd profile);
   - make room by shrinking the HDMI-1.4 VSDB HDMI_VIC list from 4 to 2 entries (the dropped 4K24 modes still
     exist as CTA VICs 93/98, so no real video mode is lost);
   - fix the data-block-collection offset (`0x69` → `0x6d`) and recompute the CEA checksum;
   - restore the overwritten instruction behaviour (`mov r2,r4; bx lr`).

**Verified:** the Shield reads an EDID whose CTA block lists DTS and DTS-HD; the TV's ALSA `hdmi in codec info`
reports `DTS` for core DTS and `MAT` for DTS-HD, confirming the bitstream arrives without a crash.

---

## 3. STAGE B/C — the audio path to eARC

### 3.1 Userspace policy: `avocd` (`/usr/bin/avocd`, Thumb, non-PIE; vaddr = 0x10000 + file-offset)

| Function | File-offset | What it does |
|---|---|---|
| `avoc_set_audio_information(adec, src, encode_type, sample_rate, winID)` | D-Bus entry | Called by the GStreamer sink `libgsttvaudiosink.so` (in `tvs-daemon`) to tell avocd the incoming codec. Observed: **DTS core = encode_type 9, DTS-HD = encode_type 35.** |
| `_avocd_convert_encode_type_to_audio_format` | 0x715bc (`tbb` jump table) | Maps encode_type → internal audio-format enum. `{9..31,34}`→group A (code 3); `{8,32}`→5 (DD+); **`{33,35}`→6 (MAT)**; `{36}`→7; `{37}`→8. So **DTS-HD (35) is classified as MAT** because it rides HBR like TrueHD/MAT; the firmware does not separate them here. |
| `avocd_get_audio_route_type` | — | Picks the route enum. For a MAT input → `AUDIO_ROUTE_TYPE_EARC_MAT`. Enums exist for EARC_DDP/DD/PCM/MAT/MCH_PCM, ARC_*, TV_*, SPDIF*, WIFI_* — **but there is no `AUDIO_ROUTE_TYPE_EARC_DTS`.** |
| `avocd_update_digital_audio_output_format` | — | Logs `audio_output_format[PCM], route_type[EARC_MAT]` and calls `avocd_alsa_set_dolby_mat_profile(profile=192)`. Output format resolves to **PCM** → the TV decodes. |
| `avocd_audio_check_digital_output_audio_format` | 0xd26d0 | The decision function. Even with the menu set to Pass-Through (type 7), a DTS/DTS-HD input resolves to a PCM eARC output. |

**avocd algorithm for DTS/DTS-HD:**
```
sink → avoc_set_audio_information(encode_type = 9 or 35)
  → _avocd_convert_encode_type_to_audio_format:  9 → group A,  35 → MAT
  → avocd_get_audio_route_type:                  → EARC_MAT        (no EARC_DTS enum exists)
  → avocd_update_digital_audio_output_format:    output = PCM, dolby_mat_profile = 192
  → TV DECODES to PCM; eARC carries PCM, not the bitstream
```
`ES_DTS` and `NEO_ES_DTS` exist as SPDIF output-format values in the driver but avocd tags them **`NOT_USED`**
and never selects them. **This is the policy root of the DTS block — firmware policy, not silicon.**

### 3.2 Kernel audio driver: `sdp_alsa.ko`

| Function / control | What it does |
|---|---|
| `dev_aio_spdifrx_callback` | HDMI-RX audio state changes (PCM LOCK / ES LOCK / UNLOCK). Calls `spdif_bypass_mode_put` for AC3 and E-AC3; **for DTS it is not called**, so DTS is never put into bypass. |
| `tztv_alsa_hdmirx_audio_info` | Reports the detected HDMI-in codec. `hdmi in codec info` enum: `{0 UNKNOWN,1 PCM,2 AC3,3 DTS,4 EAC3,5 AC4,6 MPEGH,7 TRUEHD,8 MAT,9 MCH PCM}`. |
| `StaDoError` | On a DSP `AV_SYNC(LOCK) Codec[n]` event with the passthrough flag, maps the **DSP's own codec id** to a PT format: 11→PS AC3, 12→PS EC3, 14/15→PS MAT, 47→PS PCM. **There is no DTS case**, and the DSP firmware never issues a passthrough LOCK for DTS (only `UNLOCK Codec[50]`). |
| `dev_audio_info_update_to_earc_tx(r5=fmt,…)` | Builds the **8-byte eARC descriptor**. `r5` is the **eARC OUTPUT format enum** (1 PCM, 2 PCM MC, 3 ES AAC, 4 ES AC3, 5 ES EC3, 6 ES MAT, 7 PS PCM, 8 PS AC3, 9 PS EC3, 10 PS MAT, 11 Default PCM) — **it has no DTS value at all**. `byte1` of the descriptor is the "bitstream" flag (1 for AC3). |
| ALSA format table | `.rodata+0x12a8`: input format → eARC enum. **ES DTS and ES DTS NEO both map to 1 (PCM)**; ES DolbyDigital→4, ES DD+→5. This is why forcing `spdif out format` (numid=20) did nothing for DTS. |
| `lldAio_SpdTx_Hw_Bypass_set` | The SoC SPDIF/eARC TX **hardware bypass**. It explicitly handles codec ids `2`(AC3), **`3`(DTS)**, `4`(EAC3), `12`, `13` → so the silicon CAN pass a DTS bitstream. Its only callers are `audio_asb_test_put` (factory test), `spdif_out_signal_put` and `dev_audio_aio_init` — never the normal playback path. |

**Finding:** every layer of the DSP path rejects DTS independently (eARC enum has no DTS, the ALSA table maps
DTS→PCM, the HDMI-in callback handles only AC3/E-AC3, the DSP never passthrough-locks DTS). So **DTS passthrough
through the DSP path is impossible without changing the opaque DSP firmware.** Dolby (AC3/DD+/TrueHD/MAT) does
pass, which proves a working passthrough path exists — just not for DTS.

### 3.3 The descriptor hand-off (traced live)
```
sink → avoc_set_audio_information
  → avocd codec mapping
  → dev_audio_info_update_to_earc_tx         # builds the 8-byte eARC descriptor
  → tztv_hdmi_soc_alsa_set_earc_audio_info   # validates the 8 bytes + hands them on   (sdp_hdmi.ko)
  → sdp_swi_set_earc_alsa_info               # stores into the eARC TX context          (sdp_hdmi.ko)
  → SoC audio firmware                        # opaque: the exact 8-byte set meaning "DTS" is not in the code
```
`tztv_hdmi_soc_alsa_set_earc_audio_info` validates each of the 8 bytes against bounds
(`byte0≤1, byte1≤1, byte2≤2, byte3≤9, byte4≤24, …`) before forwarding, so an out-of-range descriptor is
rejected rather than passed.

---

## 4. The way around — eARC HDMI-RX loopback (`sdp_hdmi.ko`)

This is the mechanism that actually works; the full narrative is in
[`06-earc-loopback-analysis.md`](06-earc-loopback-analysis.md). The function purposes:

| Function / field | What it does |
|---|---|
| `sdp_hdmi_earctx_state_machine` | Configures eARC TX. Has two source branches: **`use alsa info`** (audio from the DSP output, the normal path) and **`use hdmi info`** (raw audio straight from an HDMI-RX port). The branch is selected by a flag at context offset **`+0x22c24`**. |
| `tztv_hdmi_stc_earc_arc_loopback_ctrl(is_earc, enable)` | **Exported, never called by the firmware.** Sets the loopback flag: `+0x22c24` for eARC, `+0x22c25` for ARC. Looks like a factory/debug entry point. On its own it only sets the flag; it does not reconfigure the route. |
| `hrx_set_enable_arc_or_earc_hmon` | Reads the `+0x22c24` flag and, when set, points the HMON audio mux and the clock/reset mux at the HDMI-RX port, routing raw HDMI-RX audio into eARC TX. Runs on HPD-high of the eARC port (`sdp_hdmi_toggle_hpd_high`), so an HPD toggle re-applies it — or it can be called directly. |
| `sdp_hdmi_earctx_dmac_source_set` | Sets the eARC TX DMAC source (SPDIF/I2S). Part of the state-machine reconfiguration. |
| loopback source port `+0x22c1c` | The HDMI port used as the loopback source. Initialised to **0 = HDMI4** on this TV (where the Shield is). |
| `sdp_hrx_init_platform_params` | Clears the loopback flag at boot. |

**Loopback algorithm:**
```
set flag +0x22c24 = 1         (tztv_hdmi_stc_earc_arc_loopback_ctrl(1,1), via lpon.ko)
then either:
   HPD toggle on the eARC/soundbar port  → sdp_hdmi_toggle_hpd_high → hrx_set_enable_arc_or_earc_hmon
or directly:
   hrx_set_enable_arc_or_earc_hmon(hrx, is_arc=0, is_earc=1)         (via lpset1.ko, no eARC drop)
⇒ HMON mux routes HDMI-RX port 0 (HDMI4) audio straight into eARC TX, bypassing the DSP entirely.
⇒ every bitstream (DTS, DTS-HD, DD+, TrueHD) reaches the soundbar unchanged.
undo: set flag = 0 + re-run the mux (lpset0.ko / lpoff.ko), instantly and without an HPD drop.
```
Trade-off: while loopback is on, eARC carries only the HDMI port, so the TV's own apps are silent until the
flag is cleared with `lpset0`. The codec-mask patch (§2.5 patch 1) is **not** needed with loopback, because
audio no longer passes through the TV's audio policy.

---

## 5. Enabling primitives (how we patch at all)

### 5.1 Loading our own kernel code — module hollowing (`mkmod.py`)
The TV's UEP refuses an arbitrary unsigned module, but it re-loads a module that **reuses a stock module's
identity**. Algorithm:
1. Assemble our `.S` (`.init.text` + relocations) with `arm-linux-gnueabihf-as`.
2. Hollow a stock signed donor (`cmac.ko`): inject our assembled `.init.text` and relocations, and fix up
   external symbol relocations (e.g. `tztv_hdmi_switch_get_audio_cap`, `probe_kernel_write`,
   `v7_flush_kern_cache_all`, `tztv_hdmi_stc_earc_arc_loopback_ctrl`).
3. Rename the module: `.gnu.linkonce.this_module + 0xc` and the `.modinfo` `name=` string (donor is `cmac`).
   Every loaded module must have a **unique** name, or insmod fails `File exists`.
4. A module whose `init` returns `≥ 0` stays resident (and `rmmod` of a hollow module runs the donor's real
   exit → crash). So every tool returns **`-1`** from init: it does its work and self-unloads. `insmod`
   reporting `Operation not permitted`/`File exists` is the normal status channel, read as the init return
   value. Some tools encode results in the errno (e.g. the mask verifier `rb.ko`).

### 5.2 Physical-memory R/W without insmod — `/dev/video40` (`vmem.cs`, under signed `dotnet`)
`/dev/video40`'s `mmap` handler treats `vm_pgoff` directly as a **physical page number**. Algorithm:
```
mmap2(NULL, len, PROT_READ|PROT_WRITE, MAP_SHARED, fd=/dev/video40, pgoff = phys >> 12)   # raw syscall 192
→ maps that physical RAM page; read/write at (phys & 0xfff)
```
Two hard requirements: use the **raw `mmap2` syscall 192** (glibc's 64-bit `off_t` mangles the page offset),
and run it through the **signed `/usr/bin/dotnet`** (the TV refuses our own native binaries; dotnet is what
Vetro/cecspy already use). Exposed as `vpeek <phys> <len>` and `vpoke <phys> <expect> <new>` in `edidtool`.
**Discipline: always `vpoke` (verify-then-write), never a blind write** — on any mismatch (wrong boot, moved
page, wrong firmware) it writes nothing. Virtual→physical for patching a live process: read
`/proc/<pid>/pagemap` → `phys = (PFN<<12) | (vaddr & 0xfff)`. Caveats: I-cache coherency on code pages, and
COW/shared page-cache pages affect every mapper (but stay RAM-only, not written back to disk).

---

## 6. One-paragraph summary

The TV advertises codecs to the source via an EDID composed in `tztv_hdmi_switch_api.ko` and written at the
single SoC chokepoint `WriteEDID`→`tztv_sys_set_edid_spi`; injecting DTS SADs there (plus widening the
`0x1406` cap mask to `0x1C86`) makes any source bitstream DTS to the TV. The TV then refuses to forward that
bitstream because the policy daemon `avocd` has no `EARC_DTS` route (DTS-HD is folded into MAT, ES_DTS is
`NOT_USED`) and every DSP-path layer in `sdp_alsa.ko` maps DTS to PCM — while the SoC hardware bypass
`lldAio_SpdTx_Hw_Bypass_set` proves the silicon could carry DTS. The way around is in `sdp_hdmi.ko`: the
exported-but-unused `tztv_hdmi_stc_earc_arc_loopback_ctrl` sets a flag that makes `hrx_set_enable_arc_or_earc_hmon`
route raw HDMI-RX audio straight into eARC TX, bypassing the DSP, so every bitstream format reaches the
soundbar. All of it is applied RAM-only, either via hollowed kernel modules or the `/dev/video40`+`dotnet`
physical-memory primitive.
