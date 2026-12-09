# STAGE A — EDID detour: make the TV advertise DTS / DTS-HD to any source

Goal: the EDID the TV **presents on its HDMI input** must list DTS and DTS-HD in the CTA-861 Audio Data Block,
so that any connected source (streamer, PC, console) is willing to send a DTS/DTS-HD bitstream instead of PCM.
We change only the EDID the TV hands out, entirely in RAM, without touching anything on disk.

## Where the EDID comes from
The TV composes the per-input EDID in firmware inside the kernel module **`tztv_hdmi_switch_api.ko`** and pushes
the finished buffer to the HDMI-RX front end over SPI. Addresses below are offsets inside that module; the
module load address changes every boot, so we resolve a base at runtime:

```
api_base = &tztv_hdmi_switch_get_audio_cap - 0x2d5c      # exported symbol anchors the base
```

Composition path (traced by disassembly):
```
trigger (DATA_RELOAD / eARC reneg / boot)
  -> EdidTask -> GetEdidTable(port,audioType) -> EdidUtilMakeEDID(port,outbuf)   @ api+0x55e8
       -> EdidUtilSetEArcAudioInfo  (fills eARC audio caps under a hard-coded mask)
  -> WriteEDID(port, buf=r7)        @ api+0xff84     <-- THE CHOKEPOINT
       -> SoC branch @ api+0x10144:  tztv_hdmi_soc_switch_set_edid(port, r7)
                                     tztv_sys_set_edid_spi(port+1, r7, ver<<7)   # this is what the source reads
```
`r7` at the chokepoint is the final 256-byte EDID buffer. The `inv479x`/`ext_switch_WriteEdid` branch exists in
the code but is unused on this TV (no inv479x external switch).

## Two patches, applied together

### 1. Mask patch — `edid/patch.S` -> `dtspatch.ko`
`EdidUtilSetEArcAudioInfo` builds the eARC audio-capability bitmap from a hard-coded constant
`movw r5, #0x1406` at **api+0x8f58**. `0x1406` = the stock set of codecs the TV will admit over eARC. We rewrite
the immediate to **`0x1C86`**, adding DTS (CTA format 7) and DTS-HD (format 11).

Why it's required even though STAGE A is "just EDID": if the served EDID advertises DTS but this internal cap
mask does not include it, the firmware's eARC/audio state machine becomes inconsistent the moment a source
actually sends DTS, and the TV hard-resets. Mask + EDID detour must be applied **together**.

Verify tool `edid/rb.S` -> `rb.ko`: its insmod errno reports the current mask value
(`ENOMSG(42)` = patched `0x1C86`, `EEXIST(17)` = stock `0x1406`, `EIO(5)` = something else).

### 2. WriteEDID code detour — `edid/handler3.S` + `edid/instdetour3.S` -> `det3.ko`
We rewrite the CTA extension block of the served EDID in place, at the chokepoint, so by the time it reaches the
HDMI-RX it lists our Short Audio Descriptors.

- **Handler** (`handler3.S`, 260 bytes of Thumb/ARM): runs with `r7` = EDID buffer. It first guards on the
  product id (`0x733f2d4c` = HDMI4) and on the stock layout bytes (ADB header `0x2f`, dtd-offset `0x69`, etc.)
  so it only ever touches the exact EDID it expects — otherwise it does nothing. Then it:
  - grows the Audio Data Block to **7 SADs**:
    `0d 57 07` (LPCM 6ch) · `3d 07 c0` (DTS) · `15 07 50` (AC-3) · `57 07 01` (DD+ Atmos) ·
    `67 54 07` (TrueHD/MAT) · `5f 7e 03` (DTS-HD) · `5f 7e 01` (DTS-HD, 2nd profile byte);
  - makes room by shrinking the HDMI-1.4 VSDB `HDMI_VIC` list from 4 entries to 2 (the dropped 4K24/4096p24
    modes still exist as CTA VICs 93/98, so no real video mode is lost);
  - fixes the data-block-collection offset byte (dtd_offset `0x69` -> `0x6d`) and recomputes the CEA checksum.
- **Installer** (`instdetour3.S`): copies the handler into the unused `EdidSelfTest` function slot at
  **api+0x1599c** (304 bytes free), then overwrites the SoC-branch instruction at **api+0x10144**
  (`mov r2,r4`) with `0xEB001614` = `bl api+0x1599c`, and flushes the kernel I-cache
  (`v7_flush_kern_cache_all`). It uses `probe_kernel_write` to poke read-only kernel text. It returns `-1` so
  the module unloads immediately after installing (the detour stays in the live module's text).

The 6-SAD predecessor (DTS + one DTS-HD, no video-mode trimming) is `det2b.ko` — kept as the safe rollback.

## Building the modules — `edid/mkmod.py` (+ `edid/donor/cmac.ko.donor`)
The TV refuses to load an arbitrary unsigned module, but it will load a module that **reuses a stock module's
identity**. `mkmod.py` hollows a stock signed module (`cmac.ko`, kept as `donor/cmac.ko.donor`): it injects our
assembled `.init.text` + relocations into the donor and fixes up external symbol relocations
(`tztv_hdmi_switch_get_audio_cap`, `probe_kernel_write`, `v7_flush_kern_cache_all`).

Gotchas learned the hard way:
- The module name lives at `.gnu.linkonce.this_module + 12` (file offset `0x90c` in the donor). Every loaded
  module must have a **unique** name, else insmod fails with `File exists` and, worse, `rmmod` of a hollowed
  module runs the donor's real exit path and can crash the TV. We therefore give each build a unique name
  (`det3`, `hpdz`, ...). A module whose init returns `>= 0` stays resident and blocks later loads.
- Build host needs `arm-linux-gnueabihf-as` + pyelftools.

## Emulate before you deploy — `edid/emu3.py`
`emu3.py` runs the assembled handler in the Unicorn ARM emulator against a captured original EDID, so we can
confirm the rewritten block byte-for-byte (and that both checksums are valid) **before** letting it run on the
TV. The Shield-read EDID matched the emulated output exactly.

## Apply sequence (all RAM-only; re-run after every TV reboot)
```sh
# HDMI-RX must be awake first (take a power reference; it is released at the end):
echo 1 > /sys/devices/platform/sdp-power/devices/sdp-hdmi/get
cd /opt/dtspatch
insmod dtspatch.ko       # mask 0x1406 -> 0x1C86   (errno ENOMSG = ok)
insmod hpdtog_p2.ko      # eARC re-negotiation nudge
insmod det3.ko           # install WriteEDID detour (7 SADs)   (insmod "errno" is normal; module self-unloads)
# trigger EDID recompose through the detour:
cd /opt/edidtool && dotnet edidtool.dll ctrl /dev/video28 00A009CF 1
cd /opt/dtspatch
insmod hpdz.ko           # HPD toggle so the source re-reads EDID
sleep 3                  # the HPD toggle finishes asynchronously
# REQUIRED: release the power reference. A leaked one reboots the TV about 50 s into the next standby
# (see docs/05-tv-environment.md, "Standby crash from a leaked sdp-hdmi reference").
echo 1 > /sys/devices/platform/sdp-power/devices/sdp-hdmi/put
```
Rollback to 6 SADs: `insmod det2b.ko` then re-trigger DATA_RELOAD + `hpdz.ko`. Full rollback: reboot the TV.

## Files
| File | Role |
|---|---|
| `edid/patch.S` -> `dtspatch.ko` | mask `0x1406`->`0x1C86` in `EdidUtilSetEArcAudioInfo` |
| `edid/rb.S` -> `rb.ko` | read back / verify the mask (via insmod errno) |
| `edid/handler3.S` | 7-SAD EDID-rewrite handler (260 B) |
| `edid/handler2.S`, `edid/handler.S` | earlier 6-SAD and DTS-only handlers (history) |
| `edid/instdetour3.S` -> `det3.ko` | installs handler3 at the WriteEDID chokepoint |
| `edid/instdetour2.S`, `edid/instdetour.S` | earlier installers |
| `edid/hpdtog_p2.S`, `edid/hpdtog.S` | HPD / eARC toggle helpers |
| `edid/mkmod.py` | module-hollowing builder |
| `edid/sad.py` | CTA Short-Audio-Descriptor parser (inspect what a source sees) |
| `edid/emu3.py` | Unicorn emulation harness for the handler |
| `edid/combined.S`, `edid/gwrite.S` | earlier experiments |
| `edid/prebuilt/*.ko` | ready-to-insmod builds for this firmware |
| `edid/donor/cmac.ko.donor` | stock module used as the hollow target (build input) |
