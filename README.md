# black-unicorn

Reverse-engineering notes and tooling for getting **DTS / DTS-HD bitstream passthrough** out of a
2023 Samsung TV (S90C-class, model `TQ65S93CATXXC`) running **Tizen 9.0** over **eARC**, so that *any*
HDMI source — not just one streamer — can send a raw DTS bitstream through the TV to a DTS-capable
soundbar/AVR, instead of the TV silently decoding it to PCM.

> **Status (2026-12-08): WORKING.** DTS, DTS-HD, DD+ and TrueHD bitstream reach the soundbar. Two mechanisms
> together do it: (A) an **EDID rewrite** so any source sends DTS to the TV, and (B) an **eARC HDMI-RX
> loopback** that routes the raw HDMI input straight to eARC TX, bypassing the TV's audio DSP (which cannot
> carry DTS). Everything is **RAM-only** (nothing flashed) and must be re-applied after each TV reboot.
> Open: automatic switching by source, a boot-time applier, ports other than HDMI4, Atmos not yet tested.

This is a private research archive, on the owner's own hardware.

---

## 1. Hardware / firmware this was done on

| Item | Value |
|---|---|
| TV | Samsung `TQ65S93CATXXC` (S90C regional variant, 2023, "PontusM" platform) |
| OS | Tizen 9.0 (2023 set upgraded to the 2025 platform via OSU) |
| Firmware | `T-PTMCDEUC-2220.4` (full: `T-PTMCDEUC-0090-2220.4`), build `...OSU-2023-HOTFIX-RELEASE_20260319.1` |
| Kernel | Linux `5.4.77`, 32-bit ARM (armv7, Thumb-2 userland) |
| Root | root SSH on port 2222 (provided by a Vetro "SSH server" shard) |
| Soundbar | Samsung HW-Q990H over eARC (advertises DTS, DTS-HD, DD+, TrueHD/Atmos) |
| Test source | NVIDIA Shield (Kodi/Stremio, DTS & DTS-HD bitstream out), HDMI4 |

**Everything below is firmware-version-specific.** Every address, offset and mask is resolved for this exact
build. On a firmware update they must be re-derived. A production tool (e.g. a Vetro plugin) MUST check the
firmware string before applying anything.

---

## 2. The signal chain and the solution

```
   HDMI source (Shield/PC/console/...)
        │  DTS / DTS-HD / Dolby bitstream over HDMI
        ▼
   TV HDMI-RX  ──────────────►  [STAGE A] EDID the TV presents on the input
        │                        → rewritten to advertise DTS + DTS-HD (any source now sends DTS)
        │
        ├───────────────► TV audio DSP (sdp_alsa.ko + avocd)
        │                   decodes DTS → PCM. CANNOT bitstream DTS (firmware policy, every layer).
        │                   ✗ this path is a dead end for DTS — see §4.
        │
        └── loopback ───► eARC TX  ──────────────►  soundbar
            [STAGE B] eARC TX takes the RAW HDMI-RX audio directly, bypassing the DSP.
            → DTS / DTS-HD / DD+ / TrueHD pass through unchanged.
```

- **STAGE A — EDID (solved).** We rewrite, in RAM, the EDID the TV presents on HDMI4 so it advertises DTS and
  DTS-HD (plus the soundbar's other formats). Any source then bitstreams DTS to the TV. See
  [`docs/01-edid-detour.md`](docs/01-edid-detour.md) and [`edid/`](edid/).
- **STAGE B — loopback (solved).** The TV's own audio DSP cannot forward DTS at any layer (§4), but `sdp_hdmi.ko`
  has an exported, unused factory route that sends raw HDMI-RX audio straight into eARC TX. Enabling it bypasses
  the DSP, so every bitstream format reaches the soundbar. See
  [`earc-loopback/`](earc-loopback/README.md) and [`docs/06-earc-loopback-analysis.md`](docs/06-earc-loopback-analysis.md).

The full function/algorithm map of the firmware is [`docs/07-firmware-functions-and-algorithms.md`](docs/07-firmware-functions-and-algorithms.md).

---

## 3. What we achieved, and exactly how

### 3.1 Make the TV advertise DTS/DTS-HD to any source (STAGE A) — WORKING

The TV composes the EDID it presents on each HDMI input in firmware (`tztv_hdmi_switch_api.ko`) and writes it
to the SoC HDMI-RX over SPI. We do **not** patch anything on disk. At runtime, in RAM:

1. **Mask patch** (`edid/patch.S` → `dtspatch.ko`): `EdidUtilSetEArcAudioInfo` has a hard-coded codec mask
   `movw r5,#0x1406`. We rewrite it to `0x1C86`, adding DTS (CTA format 7) and DTS-HD (format 11) to the eARC
   caps the TV believes the sink supports. Without it, advertised caps and the internal state disagree and the
   TV hard-resets when a source actually sends DTS. **Not needed when using the loopback** (audio no longer
   goes through the audio policy), but required for the EDID to stay consistent on the DSP path.
2. **WriteEDID code detour** (`edid/handler3.S` + `edid/instdetour3.S` → `det3.ko`): we detour the single
   chokepoint `WriteEDID(port, buf)` (the final buffer pushed to the HDMI-RX via `tztv_sys_set_edid_spi`)
   through a handler that rewrites the CTA block in place — growing the Audio Data Block to **7 Short Audio
   Descriptors** (LPCM, DTS, AC-3, DD+, TrueHD/MAT, DTS-HD `5f 7e 03`, DTS-HD `5f 7e 01`), fixing the
   data-block-collection offset and the CEA checksum. The handler lives in an unused function slot
   (`EdidSelfTest`), reached by overwriting one instruction at the SoC branch with a `bl` to it.
3. **Trigger a rebuild**: fire the V4L2 control `DATA_RELOAD` (`0x00A009CF`) so the firmware re-composes and
   re-writes the served EDID through the detour.
4. **HPD toggle** (`edid/hpdz`): bounce hot-plug-detect so the source re-reads the new EDID.

**Verified:** the Shield reads an EDID whose CTA block lists DTS and DTS-HD and begins sending the bitstream;
the TV accepts it without crashing. Modules are built by **hollowing a stock signed module** (`cmac.ko`, see
[`docs/01-edid-detour.md`](docs/01-edid-detour.md) and `edid/mkmod.py`) because the TV won't load an arbitrary
unsigned module but will re-load one that reuses a stock module's identity.

### 3.2 Route the raw bitstream to eARC, bypassing the DSP (STAGE B) — WORKING

The eARC TX state machine in `sdp_hdmi.ko` has two sources: the DSP output (normal) and a **raw HDMI-RX
loopback**, selected by a flag at context offset `+0x22c24`. The exported, never-called-by-firmware
`tztv_hdmi_stc_earc_arc_loopback_ctrl(is_earc, enable)` sets that flag; `hrx_set_enable_arc_or_earc_hmon` then
points the HMON audio mux at the HDMI-RX port. The loopback source is port 0 = HDMI4.

Apply (modules in `/opt/dtspatch/`, built from [`earc-loopback/`](earc-loopback/)):

```sh
insmod lpon.ko          # set the loopback flag (tztv_hdmi_stc_earc_arc_loopback_ctrl(1,1))
insmod hpdtog_p2.ko     # one HPD toggle on the soundbar/eARC port → HMON routes HDMI4 audio into eARC TX
# instant switching without an eARC drop:
insmod lpset0.ko        # loopback OFF now (TV-app sound returns)
insmod lpset1.ko        # loopback ON now (HDMI4 bitstream to the soundbar)
# full undo: lpoff.ko + hpdtog_p2.ko, or reboot the TV
```
(`insmod` reporting EPERM/`Operation not permitted` is normal — each module's init returns -1 and self-unloads.)

**Verified (owner, clean boot, uptime checked):** DTS, DTS-HD, DD+ and TrueHD all reach the soundbar, which
shows the correct format each time. **Trade-off:** while loopback is on, eARC carries only HDMI4, so the TV's
own apps (e.g. YouTube) are silent until `lpset0`. The next step is automatic switching by the active source.

### 3.3 A general, allowed physical-memory R/W primitive on the TV — WORKING

To patch without `insmod` (and because the TV refuses to run our own native ARM binaries), `/dev/video40`'s
`mmap` handler treats `vm_pgoff` as a **physical page number**, so mapping it maps a physical RAM page for
read/write. It must use the **raw `mmap2` syscall (192)** on 32-bit ARM (glibc's `mmap` with a 64-bit `off_t`
returns a bogus mapping), run through the **signed `/usr/bin/dotnet`** (same runtime Vetro/cecspy use). Two
commands in a small .NET tool ([`physmem/vmem.cs`](physmem/vmem.cs), wired into `edidtool`):

- `dotnet edidtool.dll vpeek <physHex> <len>` — read `<len>` bytes at a physical address.
- `dotnet edidtool.dll vpoke <physHex> <expectHex> <newHex>` — **verify** current bytes equal `expect`; only on
  an exact match write `new` and read it back; otherwise print `MISMATCH` and change nothing.

This is the mechanism a future Vetro plugin would use to apply the RAM patches at boot. See
[`docs/03-physmem-video40.md`](docs/03-physmem-video40.md).

---

## 4. Why the TV's own DSP path cannot carry DTS (background)

Before the loopback, the goal was to make the TV's audio DSP forward DTS. It cannot, at every layer — this is a
firmware policy, not a hardware limit (the SoC hardware bypass `lldAio_SpdTx_Hw_Bypass_set` does handle the DTS
codec id). Traced live with platform logs (`dlogctrl -k plog -s 1`):

1. The GStreamer sink calls `avoc_set_audio_information(…, encode_type, …)` to `avocd`: DTS core = 9, DTS-HD = 35.
2. `avocd` maps 35 → **MAT** (DTS-HD rides HBR like TrueHD/MAT) and has **no `AUDIO_ROUTE_TYPE_EARC_DTS` enum at
   all**; `ES_DTS`/`NEO_ES_DTS` SPDIF formats exist in the driver but are tagged `NOT_USED`.
3. The output format resolves to **PCM** → the TV decodes.
4. In `sdp_alsa.ko`: the ALSA format table maps `ES DTS` → PCM, the HDMI-in callback sets bypass only for
   AC3/E-AC3, and `StaDoError` maps DSP codec ids to PT formats with **no DTS case** (the DSP never
   passthrough-locks DTS, only `UNLOCK Codec[50]`).

So the DSP path is a dead end for DTS; the loopback (§3.2) sidesteps it entirely. Full trace:
[`docs/02-avocd-audio-path.md`](docs/02-avocd-audio-path.md). Everything we tried on the DSP path, and why each
failed, is in [`docs/04-attempts-and-deadends.md`](docs/04-attempts-and-deadends.md) (do **not** re-apply the
`avocd` patch — it reboots the TV).

---

## 5. Repository layout

| Path | What |
|---|---|
| [`edid/`](edid/) | STAGE A: EDID detour — handlers, installers, mask patch, module builder, prebuilt `.ko`. |
| [`earc-loopback/`](earc-loopback/) | STAGE B (the working output path): loopback enable/disable + instant-switch modules (`lpon`/`lpoff`/`lpset1`/`lpset0`) + sources + `kdis.py`. |
| [`physmem/`](physmem/) | `/dev/video40` physical R/W primitive (`vmem.cs`) + the full `edidtool` .NET project it lives in. |
| [`avocd/`](avocd/) | DSP-path audio-policy patch experiment that reboots the TV — kept as a documented dead end. |
| [`probe/`](probe/) | ptrace tracer / hashtable dumper (blocked by the TV's exec policy) — kept for reference. |
| [`docs/`](docs/) | Per-stage writeups (`01`–`05`), the working loopback analysis (`06`), and the full firmware function/algorithm map (`07`). |
| [`reports/working-log.md`](reports/working-log.md) | Raw chronological working log with every address, dump and measurement. |

## 6. Safety / rollback
- Nothing here is flashed; all patches live in RAM and vanish on reboot.
- Loopback: `lpset0` / `lpoff` + `hpdtog_p2` turn it off; a reboot clears everything.
- EDID: reload the 6-SAD handler (`det2b.ko`) or restore original bytes with `vpoke`; reboot for a full revert.
- The `avocd` patch is a **known TV-rebooter** — do not apply it as-is.
- **Release the HDMI-RX power reference**: every `echo 1 > .../sdp-hdmi/get` needs an `echo 1 > .../sdp-hdmi/put`.
  A leaked reference reboots the TV about 50 s into the next standby (`docs/05-tv-environment.md`).
- Platform logging was turned on for tracing (`plog=1`); backup `/opt/etc/dlog.conf.bak-2026-12-06`,
  revert with `dlogctrl -k plog -s 0`.
- **Always check TV `uptime` before and after a test** — a silent reboot wipes the RAM patches and makes any
  result invalid (this already produced one false "it works"; see `docs/04`).
