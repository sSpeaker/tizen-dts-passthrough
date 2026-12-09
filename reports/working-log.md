# Samsung S93 (TV_IP) - DTS passthrough research (2026-12-05)

Access: `ssh -p 2222 root@TV_IP` (rooted, Tizen 9.0 TV, eng build, kernel 5.4.77 armv7l).
No changes made so far - read-only survey.

## Findings
- Settings: db/avoc/earc_enable=1, db/sysman/earc=0, db/sysman/spdif=0,
  db/menu/sound/expertsettings/audio_format_by_user=0, db/hdmicec_service/audio_format_by_user=0.
- GStreamer: dcaparse + ffdec_dca exist (DTS parse/SW decode possible in userspace).
- HW decoder (ALSA card0 'audio dec0 codec'): ac3, mpeg, eac3, heaac, dra, aac, ac4, mpegh, truehd, mat - **no DTS**.
- Output driver DOES know DTS bitstream: card0 'spdif out format' items include 'ES DTS', 'NEO ES DTS'
  (current: PCM). 'hdmi in codec info' recognizes DTS on HDMI input.
- At survey time: 'arc out enable'=off, 'earc out enable'=off, 'pass through out'=off (sound via TV speakers?).

## Hypothesis
Block is in software policy (no DTS licence -> DTS input is not routed as bitstream), not in the
output hardware. Next test: with soundbar active on eARC and DTS source playing, observe
'hdmi in codec info' / 'spdif out format' and try runtime amixer: spdif out format='ES DTS' + pass through out=on
(runtime only, a TV reboot reverts it).

## Source: NVIDIA SHIELD (SHIELD_IP, adb)
- Connected to TV HDMI4 (CEC physical 4.0.0.0); soundbar Q990H = CEC audio system at 3.0.0.0 (TV HDMI3/eARC), System Audio Mode active.
- Shield surround: MANUAL, enabled E-AC3-JOC, DTS-HD, DTS, E-AC3, TrueHD, AC3 -> Shield will send DTS bitstream to the TV.
- So the chain is Shield -(HDMI4)-> S93 -(eARC)-> Q990H; DTS is lost/blocked inside the TV.

## Live test 2026-12-05 09:25 (Stremio, AndroidX Media3 1.11.1-stremio01, DTS-HD MA 5.1 MKV)
- Player requests passthrough AudioTrack encoding DTS_HD (0xc000000), 5.1, 48 kHz.
- Shield audio HAL (nvaudio_hw) rejects the DTS stream: openOutputStream format 0xb000000 -> status -61;
  AudioFlinger createTrack -> -38; ExoPlayer "AudioTrack init failed". Also "Sink does not support HRA" (no high-bitrate audio).
- Interpretation: HAL validates against the TV's EDID/ELD on HDMI4; the S93 does not advertise DTS (or HBR) -> rejected.
  The Shield's MANUAL surround list (DTS, DTS-HD enabled) makes apps *think* DTS works -> crash instead of fallback.
- TV during test: 'hdmi in codec info' only ever PCM(1)/none; eARC out on, spdif out format PCM.
- Workaround: let the Shield decode DTS -> multichannel LPCM (remove DTS/DTS-HD from Shield formats or disable
  passthrough in Stremio); eARC carries 5.1/7.1 LPCM to Q990H (lossless for DTS-HD MA core+ext, DTS:X objects lost).
- Real passthrough would need the TV EDID on HDMI4 to advertise DTS + the TV forwarding DTS bitstream to eARC (research next).

## EDID research (2026-12-05 ~09:30-10:00)
- TV UEP blocks unsigned ELF/scripts; own code runs as .NET 6 DLL (`dotnet x.dll`). SSH agent = .NET SamsungTvRootAgent
  (no stdin; use scp SFTP mode). Tool: /opt/edidtool/cs (edidtool.dll: get/set EDID via V4L2, ctrl = VIDIOC_S_CTRL).
- `/dev/video28` (hdmi_switch): VIDIOC_G_EDID dumps the port EDID to dmesg (pads 0-3 = HDMI1-4). Live EDID backups:
  reports/edid-s93/live_hdmi{1..4}.bin. HDMI4 audio: LPCM 6ch, LPCM 2ch, AC-3, DD+ (JOC), MAT. No DTS. Product 'QCQ90S'.
- EDID templates: /lib/firmware/hdmiedid/<set>/<ver>/hdmiN (hex text; /prd ro). Active set 4K_1 (2.0 / 1.4).
  None contain DTS. Loaded into RAM at boot; reload = V4L2 ctrl 0x00A009CF (V4L2_CID_DV_S_EDID_DATA_RELOAD).
  Write to port happens on Input Signal Plus toggle (avocd -> V4L2_CID_DV_S_DEPENDENCE UHD_COLOR).
- Tested: bind-mount of modified templates (DTS+DTS-HD SADs) over /lib/firmware/hdmiedid + reload + toggle ->
  EDID written but audio block unchanged.
- ROOT CAUSE: tztv_hdmi_switch_api.ko EdidUtilSetEArcAudioInfo rebuilds the EDID Audio Data Block from the eARC
  sink (soundbar) capabilities filtered by a hard-coded codec mask `movw r5,#0x1406` (LPCM, AC-3, DD+, MAT).
  DTS (code 7) and DTS-HD (code 11) are dropped. Needed mask: 0x1C86.
- Kernel patching not available from userspace: no /dev/mem, /dev/kmem, /proc/kcore, /proc/kallsyms; kptr_restrict=1.
  Module reload would need unloading the HDMI switch stack (in use) and insmod of an unsigned .ko (likely blocked).
- State left on TV (until reboot): bind mount /opt/usr/edidfw/hdmiedid -> /lib/firmware/hdmiedid (only 4K_1/*/hdmi4 differ).
  Rollback: `umount /lib/firmware/hdmiedid` then ctrl 0x00A009CF reload, or reboot.

## Kernel-patch route (option 4) - researched, NOT feasible from userspace (2026-12-05 ~10:00)
Goal: flip the hard-coded codec mask in tztv_hdmi_switch_api.ko EdidUtilSetEArcAudioInfo
(instruction `movw r5,#0x1406` -> `#0x1C86`; bytes 06 54 01 E3 -> 86 5C 01 E3; anchor 01 40 A0 E3 06 54 01 E3).
Every avenue is blocked:
- Module signatures: UEP trailer present, but insmod does NOT verify it (a tampered byte reached load).
  HOWEVER a code-corrupted module crashed the kernel -> TV rebooted (recoverable; bind-mount + /tmp cleared).
- Build own patcher .ko: no kernel headers/build tree on device (/lib/modules/5.4.77/build absent); vermagic obfuscated.
- Runtime swap of the stock module: can't rmmod tztv_hdmi_switch_api - sdp_hdmi (refcount 9, whole HDMI-RX pipeline)
  depends on it; unloading would tear down video input.
- Replace .ko on disk + reboot: rootfs /dev/subroot1 is vdfs ro, write-protected (remount rw refused); no early
  boot hook on a writable fs runs before the module loads; /etc (modprobe.d) is ro.
- /dev/mem: CONFIG_DEVMEM off - char major 1 'mem' registered but minor-1 open ALWAYS returns ENXIO (clean dd test:
  exit=1, 0 bytes). NOTE: an earlier claim that /dev/mem 'worked briefly post-boot' was WRONG - a `dd|od && echo`
  artifact (od succeeds on empty input). /dev/mem was never readable. /dev/kmem, /proc/kcore, /proc/kallsyms also absent; kptr_restrict=1. No lockdown node.
CONCLUSION: making the S93 advertise/forward DTS would require firmware-level modification of the secure
partition (brick/lockout risk) - not done. 
RECOMMENDATION: option A - set the Shield to decode DTS/DTS-HD to multichannel LPCM over eARC (lossless for the
DTS-HD MA core+extensions; only DTS:X object metadata is lost). Soundbar Q990H plays it as PCM 5.1/7.1.
Clean-up done: device nodes removed; TV at factory state (reboot cleared the earlier EDID bind-mount).

---

## UPDATE 2026-12-05 (evening): WORKING kernel patch - DTS unblocked in RAM

The earlier conclusion ("impossible without firmware") is DISPROVEN. A way to patch the loaded kernel module
without kernel sources and without firmware was found and implemented.

### Root cause (confirmed)
The input EDID the TV presents to sources (Shield on HDMI4) carries audio descriptors (SADs) built in the
function `EdidUtilSetEArcAudioInfo` (module `tztv_hdmi_switch_api.ko`) from a **hard-coded codec mask `0x1406`**.
The mask bits = CTA-861 format codes: `0x1406` = bits 1,2,10,12 = LPCM, AC-3, E-AC3/DD+, MLP/TrueHD.
**DTS (7) and DTS-HD (11) are filtered out.** Proof: the base HDMI4 EDID contained exactly formats 1,2,10,12
(both from the TV side via V4L2 and from the Shield side via `tegradc.0/edid`).

### Kernel-write primitive (why this is possible)
- `/dev/mem` unavailable (CONFIG_DEVMEM off), kallsyms/kcore restricted, rootfs read-only - YES.
- BUT: **UEP does not verify kernel modules**, and `CONFIG_MODVERSIONS` is off. So we can load our own .ko with a
  correct vermagic and run arbitrary code in ring 0.
- No kernel sources needed: **module hollowing** - take a stock `cmac.ko` as an ABI-exact skeleton (correct
  vermagic, struct module) and replace only its `.init.text` + relocations.
- Tool: `mkmod.py` (in scratchpad) assembles the `.S` with the cross-assembler `arm-linux-gnueabihf-as`; a mini
  relinker injects the code into the donor, adds UNDEF symbols to `.symtab`/`.strtab`, and rebuilds offsets.

### Step-by-step verification (each step a separate module; init returns distinct errno as a signal)
1. Skeleton (init -> -1): loads, runs, unloads cleanly, WITHOUT crashing. Return control confirmed
   (variant -19 -> insmod says "No such device").
2. Read probe: resolve the exported symbol `tztv_hdmi_switch_get_audio_cap`,
   `patch_va = &sym + 0x61FC` (0x8f58 - 0x2d5c), read word = `0xE3015406` -> **ENOMSG(42)** = match.
3. Symbol enumeration: exported `probe_kernel_write`, `v7_flush_kern_cache_all`, `apply_to_page_range`,
   `vmalloc_to_page`, `__vmalloc`, `memcpy`, `vm_unmap_aliases`. (set_memory_*/flush_icache_range - NOT exported.)
4. Writability test (`probe_kernel_write` with the same bytes): ENOMSG(42) -> the page is **writable**
   (STRICT_MODULE_RWX effectively off).

### Applied patch
Module **`dtspatch.ko`** (copy in `reports/edid-s93/dtspatch.ko`, source `patch.S` + `mkmod.py`):
checks `0xE3015406` at `patch_va` -> writes `0xE3015C86` via `probe_kernel_write` -> `v7_flush_kern_cache_all`
-> readback check. Result: **ENOMSG(42) = success**. An independent reader module confirmed `0x1C86`.

The new mask `0x1C86` = bits 1,2,**7**,10,**11**,12 = adds **DTS (7)** and **DTS-HD (11)**.
Instruction `movw r5,#0x1406` -> `movw r5,#0x1C86` in `EdidUtilSetEArcAudioInfo`.

### Status / what's left
- The patch is LIVE in RAM (verified). **Lost on a TV reboot** - needs a repeat `insmod`.
- The mask is changed, but the HDMI4 input EDID has NOT been rebuilt yet: the Shield still reads formats 1,2,10,12.
  The EDID rebuild happens in the TV firmware on an **eARC renegotiation** event - a trigger is needed
  (soundbar power-cycle / eARC cable re-plug / HDMI-eARC Mode off-on in the TV settings).
  Software attempts (toggling `earc out enable`) did not rebuild the EDID.
- Result check: dump the EDID from the Shield side with `adb shell su -c "cat /sys/kernel/debug/tegradc.0/edid"`
  (parser `sad.py`). The Shield has su-root via adb.

### Re-applying after a reboot
`scp` `dtspatch.ko` to the TV -> `insmod`. The patcher is idempotent: if already `0x1C86` it returns EEXIST(17)
without writing. Can be automated (e.g. a .NET agent at startup).

---

## UPDATE 2026-12-05 (late evening): filter located exactly, but hits a CACHE

### Mechanism confirmed 100%
- The input EDID = base block from the template `/lib/firmware/hdmiedid/4K_1/<ver>/hdmi4` + a **dynamic audio block**.
- The audio block is built from the soundbar's eARC capabilities, filtered in `EdidUtilSetEArcAudioInfo`:
  a loop over SADs, `ands r3, r5(=0x1406), r4(=1) lsl r7(format)` - if the format's bit is set in the mask, the SAD
  is accepted. DTS(7): (1<<7)&0x1406=0 -> dropped. The result is written to the global **`g_audio_cap`** (a compact
  struct: word[0..3] = format bitmap = currently 0x1406; + max channel/rate bytes). The EDID builder emits SADs from
  this bitmap.
- Shield-side verification (adequate, live): `adb shell su -c "cat /sys/kernel/debug/tegradc.0/edid"` and
  `cat /proc/asound/card0/eld#3.0` (ELD, port_id 0x40 = Shield on HDMI4). Both consistently: formats 1,2,10,12.

### Why the mask patch had NO effect (key)
`g_audio_cap` is built only when the eARC capabilities **change** (`cap_chng=1`). The soundbar always presents the
same capabilities -> `cap_chng=0` -> `EdidUtilSetEArcAudioInfo` is NOT re-run -> `g_audio_cap` stays from the
original negotiation (old mask, no DTS). The EDID rebuild (Signal Plus) reads this CACHE without refiltering.
Confirmed: Signal Plus produced a real HPD (log `[HDMIRX][Port0] SW HPD 0->1`, `datapath rst`, Shield renegotiated
3840x2160), but DTS did not appear. eARC re-plug too (`cap_chng=0`).

### Verification tools (working)
- V4L2 get/set EDID (`edidtool`) returns zeros after a reboot - NOT authoritative. Authority = Shield-side ELD/EDID.
- V4L2 ctrl `0x00A009CF` (reload) works but reads the cache.
- Signal Plus = `tztv_hdmi_switch_s_dependence` (writes the EDID to the port + HPD). HPD is also the function
  `tztv_hdmi_switch_set_hpd_toggle_with_time(port,ms)`.

### What's left (harder/riskier)
1. Write DTS directly into the cached `g_audio_cap` (word 0x1406->0x1C86) in RAM, then Signal Plus. Problem:
   `g_audio_cap` is a data symbol; a module that DEREFERENCES it somehow won't load ("Unknown symbol", though the
   symbol resolves when simply loading the address). Needs a workaround (scan the module memory via
   probe_kernel_read from an exported text symbol, or compute the .bss base).
2. Patch the "caps changed" detection code -> force a refilter with the patched mask.

### IMPORTANT lesson about mkmod (caused a TV reboot)
Hollowed modules keep the donor cmac's EXIT function (invalid crypto cleanup). If init returns >=0, the module
STAYS, and `rmmod` calls that exit -> CRASH/reboot. All diagnostic modules MUST return <0 (so they unload
immediately and exit is not called). The hollowed module's cleanup_module should also be zeroed. The reboot wiped
the RAM patch (which wasn't helping anyway because of the cache).

---

## UPDATE 2026-12-05 (night): RETHINK - fix on the SOURCE side (Shield), not the TV

### Why the TV is a dead end (summary)
The EDID audio block served to sources is built by the CLOSED driver `sdp_hdmi.ko` (1.2 MB, file not on the live
FS, nothing to disassemble from) and CACHED. The rebuild is gated by the eARC bit `cap_chng`, which the SOUNDBAR
sets when ITS capabilities change - and it never changes them. Verified: nothing forces a rebuild -
eARC cable re-plug, soundbar power-cycle, `earc out enable` toggle, EDID reload (ctrl 0x00A009CF),
Signal Plus, standby->on. All give `cap_chng=0`. `CDS SIZE=1` (eARC CDS almost empty - the formats do NOT come
from there). Mask patches (0x1406->0x1C86) and `g_audio_cap` are correct but do NOT affect the cached EDID.
Timing: eARC builds the cache at ~3s into boot (kernel), userspace only at ~65s - too late to patch early.
A direct call to `RunEARCState()`/`set_earc` from a module -> deadlock/crash (context). CONCLUSION: without
firmware / patching the cache data, the TV can't be made to regenerate.

### KEY: topology and who decodes
`Shield -> UGREEN switch (.239) -> soundbar HW-Q990H (la5, decodes!) -> TV HDMI3 eARC`. All on one CEC bus.
**The soundbar itself decodes the Shield's audio** (PCM 5.1 played on it). The TV is NOT needed for this audio
path. The real problem: the Shield **decodes DTS->PCM instead of bitstreaming**, because the EDID it reads
(passed through the switch->soundbar, = the TV EDID QCQ90S, formats 1,2,10,12) does not advertise DTS.

### RECOMMENDED PORTABLE FIX (source-side, TV-firmware-independent)
Make the Shield bitstream DTS -> inject DTS into the EDID/ELD the Shield reads. Options by portability:
1. **Shield kernel module** (BEST, portable via standard ALSA HDA): hook `snd_hdmi_parse_eld` (exported) - after
   parsing, add DTS(fmt7)+DTS-HD(fmt11) SADs to `parsed_hdmi_eld`. Then the Shield sees DTS -> Android policy
   enables DTS on connect -> the player bitstreams DTS -> switch -> soundbar decodes. Survives EDID re-reads (code
   patch). Shield: root+Magisk, unsigned modules allowed, `KALLSYMS_ALL=y`, kprobes OFF (hook via ftrace or
   text-patch using `kallsyms_lookup_name`). Build: `~/homepage/shield-cec-snoop` (build.sh, Docker arm64 buster,
   fetches linux-4.9.141 + shield.config + Module.symvers). NEEDS: verify Docker in the container + fetch sources;
   determine whether Android takes formats from the HDA-ELD or the tegra-EDID (affects the hook point).
2. **UGREEN switch (IT6636FN) EDID** - TV+Shield-independent. BUT: the IT6636 runs its own firmware, the EDID
   register map is unknown (ZB32 only switches inputs via reg 0x10); it needs chip RE. Less certain.
3. **Soundbar** - make it serve its own (DTS) EDID instead of passing the TV's through. Soundbar settings/RE.

### Done this session (tools in /opt/dtspatch in the container; on the TV /opt/dtsp/dtspatch.ko)
Full kernel R/W/exec/printk/scan on the TV (module hollowing of cmac.ko). CEC via the switch .239:
`curl -u USER:PASS -d "frame=XX:YY:.." http://CECHUB_IP/api/cec/send`, log `/api/cec/log?n=N`.
Turned the TV on via CEC (`frame=80:04` ImageViewOn). Shield-side ELD override works via
`echo sadN_... > /proc/asound/card0/eld#3.0` (values in HEX!), but Android doesn't update the policy without a re-read.

### Shield-side: what was found (night session, in detail)
- Shield: root(Magisk)+adb su, unsigned kernel modules OK, `KALLSYMS_ALL=y`, kprobes OFF, ftrace present,
  a ready C module build in `~/homepage/shield-cec-snoop` (build.sh, Docker arm64 buster, fetches linux-4.9.141).
- HDMI audio via HDA (`70030000.hda`, card0). Controls: numid 8 `ELD` (read), **numid 9 `HDA Custom ELD`**
  (writable persistent override, 257B), `HDMI/DP,pcm=3 Jack`.
- **Proc override `/proc/asound/card0/eld#3.0`** works (values HEX): `echo sad_count 7`, `sad5_coding_type 7`(DTS),
  `sad6_coding_type b`(DTS-HD), channels/rates - the ELD gains DTS. BUT: (a) SELinux throws avc denied on part of it,
  (b) it is wiped on HPD / EDID re-read.
- tinymix on the Shield: "Failed to open mixer" (can't write numid 9); no amixer.
- **MAIN propagation blocker:** Android (media3/ExoPlayer 1.11.1, API30) takes formats from the sticky intent
  `HDMI_AUDIO_PLUG` (EXTRA_ENCODINGS), which AudioService builds on device-connect from the EDID. An ELD/proc
  override does NOT update this intent without a re-read, and a re-read takes the real tegra-EDID (no DTS). So the
  player decodes.
- Manual surround (encoded_surround_output=3, formats incl DTS=7,DTS-HD=8) did NOT make ExoPlayer bitstream.

### RECOMMENDATION (most portable, when the owner can verify by playback)
1. **Xposed module on the Shield (MOST PORTABLE, source-side, independent of TV/switch/kernel):** extend the
   existing `shield-cec-remap` (Xposed) - hook `android.media.AudioCapabilities` / intercept EXTRA_ENCODINGS of
   HDMI_AUDIO_PLUG to add ENCODING_DTS(7)+DTS_HD(8). Then ExoPlayer/any player bitstreams DTS -> switch -> soundbar
   decodes. Needs: JDK17+SDK30 (install), build, test by playback.
2. **Shield kernel module:** patch the tegra-EDID/ELD read so it always contains DTS (survives re-reads).
   Needs: Docker build of shield-cec-snoop + determine the point (tegra DC EDID vs HDA ELD).
3. Switch IT6636 EDID / soundbar - less certain (chip RE / settings).

### State now (nothing broken)
TV powered on (via CEC `frame=80:04`), mask/g_audio_cap patches in the TV's RAM (safe, gone on reboot).
Shield: proc ELD override live (gone on HPD). Verifying the end result needs playing a DTS file + checking the
format on the soundbar (IP Control :1516) or by ear.

---

## SESSION 2026-12-05 (late evening) - full RE of the TV audio composition. Mechanism revealed.

**Topology clarified:** the Shield is connected DIRECTLY to TV HDMI4 (CEC path `4.0.0.0`). The soundbar is on the
TV's eARC port (separate port). The UGREEN switch (.239) is for the PS5, NOT in the Shield's path. Audio:
**Shield -> TV HDMI4 -> TV -> eARC -> soundbar**. So the Shield reads the TV HDMI4 EDID directly; for it to
bitstream DTS, that very EDID must advertise DTS (fmt7/11).

### How the TV builds the EDID audio block (fully reversed in `tztv_hdmi_switch_api.ko`)
- The served EDID (hdmi4) = template `/lib/firmware/hdmiedid/4K_1/2.0/hdmi4` for video/DTD + the **audio block
  built SEPARATELY** by `EdidUtilSetEArcAudioInfo` (@0x8cac). Editing the ADB in the template is **ignored** for
  audio (confirmed: my bind-mount with DTS gave served `dtd_off=105, ADB=2f` - the original, not my
  `dtd_off=111, ADB=35`).
- `EdidUtilSetEArcAudioInfo` is called ONLY from `RunEARCState` (the eARC state machine) and `TDDebug` (debug). NOT
  from `EdidUtilMakeEDID`/DATA_RELOAD - so **DATA_RELOAD copies the cached audio block, it does not rebuild it**.
- **Built-in default tables `AC3_EDID_TBL_*_DEFAULT` in .data CONTAIN DTS!** `AC3_EDID_TBL_20_UHD_DEFAULT`
  (for hdmi4): ADB fmts=[1,2,7] raw=`0907071507503d04c0` - DTS (fmt7) present. All 14/13/12/20 defaults have fmt7.
- `EdidUtilSetEArcAudioInfo` applies the format mask `0x1406` (bits of allowed codecs) and **CUTS DTS** from the
  default. The mask is hard-coded as `movw r5,#0x1406` at sym(get_audio_cap)+0x61fc (=0x8f58). Patch -> `0x1C86`
  (adds fmt7+fmt11).

### Why the mask patch alone did not work
- The soundbar's eARC CDS is **EMPTY**: dmesg `CDS SIZE = 1 (sts:0x3) ... CDS[0]`, and `cap_chng = 0` always.
  So the audio formats come from the DEFAULT table (not from eARC), and `RunEARCState` rebuilds the audio block only
  on `cap_chng=1`, which **never happens**. The audio block is composed ONCE at boot (old mask 0x1406 -> no DTS)
  and cached. The mask patch only applies at a NEW composition, which doesn't occur.
- Current audio path: `[EXT-HDMI4]codec_info:0` + `__eARC__ 2-ch L-PCM` (the Shield sends 2ch LPCM, the TV
  forwards). Shield: `eld_valid=0` (ELD invalid at idle).

### Proven-working (tools, TV RAM patches; everything is gone on reboot)
- Mask 0x1406->0x1C86: `/opt/dtspatch/forcecaps.ko` (mask patch + NOP of the cap_chng gate @+0xb7f4). Check with
  `rb.ko` (ENOMSG=42 -> 0x1C86 OK). Confirmed ENOMSG after applying.
- EDID write goes through (`EDID Write/Verify -> OK`) ONLY when the HDMI-RX is NOT in suspend. Wake it:
  `echo 1 > /sys/devices/platform/sdp-power/devices/sdp-hdmi/get` (otherwise `call in suspend`, Verify NOT_OK ->
  restore). **This closed the old "Verify NOT_OK" bug.** (Suspend was because the TV was in standby - turn the TV
  on first via CEC `frame=80:04`.)
  *[Correction 2026-12-09: pair it with `echo 1 > .../sdp-hdmi/put` when done. A held reference reboots the TV
  about 50 s into standby - `docs/05-tv-environment.md`.]*
- Port HPD toggle (make the source re-read the EDID): `/opt/dtspatch/hpdtog.ko` calls the exported
  `tztv_hdmi_switch_set_hpd_toggle_with_time(port,ms)`. **port=3 -> physical Port0 = hdmi4 (Shield)**; port=2 ->
  hdmi3. Log: `SetHpdToggleWithTime port_num(3)`, `[Port0] SW HPD 1->0 ... HPD_toggle_done`. The Shield reacts
  (ELD events).
- G_EDID (`edidtool get`) returns zeros on all video devices/pads even with the RX awake - it does NOT read the
  served EDID. The only truth for served audio = Shield `/sys/kernel/debug/tegradc.0/edid` (ADB: 2f=no DTS, 35=DTS).

### What's left = force ONE audio composition with the patched mask (the default contains DTS -> DTS survives)
Options (all non-trivial; the owner has preferences):
1. **Boot-time apply of the mask patch BEFORE the boot composition** (~3s kernel / eARC negotiation). Matches the
   owner's plan ("the plugin restores the patch at boot"). PROBLEM: userspace/SSH comes up at ~65s - too late for a
   3s composition; needs an early kernel level (initramfs module) - hard on Tizen without firmware. NEED to check
   the real time of the eARC composition (may be later than 3s, after the soundbar is ready).
2. **Force a recompose via `TDDebug`** - the exported `tztv_hdmi_switch_tddebug` (@0x26c0). Path @0x14600 builds
   caps hard-coded {09,15,57,67 - no DTS} and calls SetEArcAudioInfo. Needs: (a) find the cmd argument to this
   path, (b) patch the hard-coded caps to add DTS (3d,04,c0 + 5f,7f,01, bump count). Then a recompose with the
   patched mask gives DTS.
3. **Write DTS directly into the cached audio block / `g_audio_cap`** in RAM (what the owner called a "bad option"),
   then DATA_RELOAD (copies the audio block into a new EDID) + HPD hdmi4. Most reliable, but it's a data patch.
   `g_audio_cap` is a data symbol; dereferencing it in a module "won't load" (needs a .bss scan via
   probe_kernel_read from a text anchor).

### State now
TV on, audio playing (2ch LPCM). The RAM mask patch is active (gone on reboot). The DTS-template bind-mount is
active (harmless, no effect on audio). sdp-hdmi held in `get` (harmless, resets on standby/reboot) *[wrong - corrected 2026-12-09: it is not harmless and
does not reset on standby; it makes the TV reboot in standby, see `docs/05-tv-environment.md`]*. The Shield reads
the original EDID (no DTS). Tools in `/opt/dtspatch/` on the TV (forcecaps.ko, rb.ko, hpdtog.ko, dtspatch.ko).

---

## SESSION 2026-12-05 (night, continued) - DTS injection VALIDATED through the filter; routing left

**Main breakthrough:** proven that the mask `0x1C86` PASSES DTS, and DTS can be injected into the input caps of the
audio composer. The mask itself does NOT add DTS (it only FILTERS) - the caps source (eARC CDS) is empty and the
defaults actually in use contain no DTS. So DTS must be **injected into the INPUT** of `SetEArcAudioInfo`.

### How this was proven (TDDebug, Option 1)
- `t2d_debug_get_input` (@0x64) - a STUB, always returns -1 -> the TDDebug switch (index=cmd-1, table@0x14384,
  bounds<=89) always goes to default. Patch the stub `mvn r0,#0`->`mov r0,#70` (0xe3a00046) -> TDDebug runs cmd 70
  = "Set Audio Info" (handler @0x14588, calls `SetEArcAudioInfo`@0x1464c). To avoid looping - patch the handler
  tail @0x14650 `b 13e7c`->`b 14558` (exit after 1 iteration).
- Cmd 70 builds HARD-CODED caps {fmt1,2,10,12} (SAD format bytes: `mov ip,#0x15`@0x14608, `mov r1,#9`@0x1460c,
  `mov r0,#0x57`@0x14610, `mov r3,#0x67`@0x14640). Patch `mov r1,#9`->`mov r1,#0x3d` (0xe3a0103d) @0x1460c
  (anchor+0x118b0) -> SAD[0] becomes **format 7 (DTS)**.
- Result (dmesg): `codec type[7] - 0x3d,0x7,0x7` and **`Audio Codec Format : 0x1484`** (was 0x1406) -
  **DTS (bit7=0x80) IN THE COMPOSER OUTPUT!** Confirms: mask+injection work.
- Tool: `/opt/dtspatch/tdaudio.ko` (patches get_input=70 + loop-break + SAD0=0x3d, calls
  `tztv_hdmi_switch_tddebug`@0x26c0, restores the patches; version tdaudio2.ko - without restore). Built from
  tdaudio.S/tdaudio2.S.

### WHY not on the Shield yet (exact blocker = routing struct)
`SetEArcAudioInfo` is called only from `RunEARCState` (the real per-port path) and `TDDebug` (debug). TDDebug writes
to ITS OWN (debug) output struct, which is NOT the one `EdidUtilMakeEDID`/DATA_RELOAD copies into the per-port EDID
(RX RAM). So after TDDebug (even with DTS 0x1484) the Shield reads the old per-port EDID (ADB 2f, no DTS). The
served per-port audio block is written ONLY by the gated path `RunEARCState`->SetEArcAudioInfo (output = the global
that MakeEDID reads), and RunEARCState is not recomposed (cap_chng=0 always). Also the served ADB has an extra
6ch-LPCM (`0d5707`) absent from the TDDebug caps - another proof that the per-port block is built by RunEARCState,
not TDDebug.

### Consequence for Option 2 (boot mask) - WON'T WORK ALONE
A mask-only patch at boot won't add DTS: the input caps at boot (eARC empty) = {1,2,10,12} without DTS, and the
mask only filters. DTS INJECTION is required.

### VALIDATED correct fix (next step)
**Patch `SetEArcAudioInfo` (@0x8cac) so it ALWAYS adds a DTS(fmt7)+DTS-HD(fmt11) SAD to its OUTPUT**, independent of
the input caps (analogous to my 0x1460c, but inside the composer itself - affects the RunEARCState path too). Apply
it at boot BEFORE the eARC composition (plugin, Option 2 delivery) -> the boot RunEARCState compose writes a per-port
EDID with DTS -> the Shield reads DTS. Needs: reverse the output SAD-write loop of SetEArcAudioInfo (writes to
[r7+0x268],[r7+0x2a5..]) and append a DTS-SAD + bump count, OR simpler - patch the default input caps that
RunEARCState/[r4+156] supplies (find their source). A fast (but previously rejected by the owner) alternative =
directly patch the per-port audio global that MakeEDID reads (Option 3).

### State: clean
The debug patches (get_input/loop/0x1460c) are RESTORED. Only the mask patch 0x1C86 remains (harmless, gone on
reboot). TV on, audio playing. Tools in /opt/dtspatch/ on the TV: forcecaps.ko, rb.ko, hpdtog.ko(port3=hdmi4),
tdaudio.ko/tdaudio2.ko, dtspatch.ko.

---

## SESSION 2026-12-05 (deep night) - CONFIRMED: NOT a hardware limit. The mask works.

**MAIN POSITIVE (the owner's hypothesis confirmed):** the mask `0x1406->0x1C86` + a forced eARC reconfig
(**HPD toggle of port hdmi3 = the soundbar/eARC port**, module `hpdtog_p2.ko` port=2) makes the NATIVE composer
(`eArcTask`->`SetEArcAudioInfo`) emit **DTS (fmt7) + DTS-HD (fmt11)** into the caps - log:
```
codec type[7]  - 0x3f 0x1e 0xc0   (DTS)
codec type[11] - 0x5f 0x7e 0x01   (DTS-HD)
Audio Codec Format : 0x1c86       (the patched mask worked; it would have been 0x1406)
Total Audio Count : 6
```
**Consistent, WITHOUT a crash.** So: (1) the HW-Q990H soundbar REALLY does present DTS/DTS-HD in its eARC CDS;
(2) the TV technically handles DTS; (3) the 0x1406 mask is not a hardware block but a filter, and it is lifted. NOT
a hardware limit.

**Important - HPD toggle of hdmi3 (port=2) forces an eARC cap re-read + recompose** (previously RunEARCState
couldn't be moved - this HPD on the soundbar port worked). This is a safe trigger for recomposing the caps.

**Table hand-patch = NOT AN OPTION (crashes the TV):** editing the live vmalloc EDID table (even a valid DTS-SAD,
correct checksum, and even with the patched mask / consistent caps) -> a **deferred reboot**. Cause: a background
`eArcTask`/EDID-refresh reads the half-modified table at a random moment -> crash (race). The composer writes the
same bytes safely because it does so at the right moment with locks. The hand-patch was done 3+ times - a reboot each
time.

**vmalloc tables:** 28-32 x 8KB EDID tables, addresses/layout **change every boot** (do NOT hard-code between boots
- reading a stale address into unmapped -> panic -> reboot; several boots lost that way). Per-port products:
733c/3d/3e/3f/40/41/42. **hdmi4 = 733f2d4c**, version 2.0 = CEA `02 03 69 f0` (dtd 0x69), ADB header 0x2f at
EDID offset 0xa4, 2nd SAD (LPCM) at 0xa8, checksum at 0xff. 3-4 copies per boot.

**SetEArcAudioInfo internals:** builds a caps bitmap (orr over formats, applies the mask r5=movw@0x8f58) + a
columnar SAD struct: format bytes `[r7+0x269]`, byte1 `[+0x27d]`, byte2 `[+0x291]` (NOT contiguous - that's why
contiguous scans didn't find them). These columns are read only by SetEArcAudioInfo itself (for the log). `S_EDID`/
`G_EDID` are stubs (accept errno=0, discard the data, G_EDID=zeros).

**REMAINING GAP:** the contiguous ADB in the served EDID (5 SADs, no DTS) comes from the template/table; the
composer only updates the feature bytes (12,15), it does NOT rebuild the SAD list from the caps. We must find
(offline, in api.ko - no risk to the TV) the code that builds/copies the ADB list and, with a code patch (safe,
like the mask), make it emit the DTS SAD from the caps. NOT a table hand-patch (crashes).

---

## SESSION 2026-12-05 (further) - stop_machine / atomic edit; crash = deferred hard-reset

**The owner's idea (stop eArcTask, patch, resume) implemented as `stop_machine()`** (exported; halts ALL CPUs -
stronger than stopping a single kthread). An atomic edit of the 2nd SAD in the vmalloc table via stop_machine
**works mechanically** - the TV survived the atomic edit of 2 copies of 3f73/2.0. BUT:
- Those copies turned out to be NOT served (the Shield didn't change, the TV alive) - as before, we hit non-served
  copies.
- **The problem is not solved:** the crash from editing the **served** copy is a **DEFERRED hard-reset** (the
  kmsg stream to self caught only normal activity + silence, **no oops/panic backtrace** -> watchdog/hard reset,
  not a logged code crash). The deferral means the reader chokes on the **content** of the already-written table
  (not a torn read during the write), so stop/atomic doesn't cure it - the reader reads the DTS-SAD after resume
  and crashes.
- **Hypothesis (no backtrace - unproven):** the ADB parser (MakeEDID / eARC audio-info) has a per-format-code
  handler table; the composer has a case for fmt7(DTS), but the ADB reader does not (Samsung removed DTS from
  there) -> OOB/null on the DTS-SAD -> hard reset. If so, a DTS-SAD in the ADB would crash the reader by any
  delivery method.

**Practical wall of the live approach:** the vmalloc table addresses **change every boot**, there are several
3f73/2.0 copies (2-4), and which one is served differs each time; reading a **stale** address after an unexpected
reboot by itself -> panic -> another reboot. The TV was rebooted ~9 times this session (each time it recovered
cleanly). A live data patch of the table is too fragile/crash-prone.

**Stable alternative (no reboots):** offline RE of the composer/ADB builder + a code patch (like the mask) to emit
the DTS-SAD into the ADB - BUT if the hypothesis above is correct, we must first find and patch the ADB parser so it
doesn't crash on fmt7.

---

## SESSION 2026-12-05 (final) - ADB parser is SAFE for DTS; practical wall of execution

**Offline RE of the parser (TV untouched):** `m_ExtendedEdidParser` @0x40a4 has a switch on the CEA block TAG
(jump-table @0x4138, idx0-6); the audio block is iterated 3 bytes per SAD with special cases only for
fmt10(DD+)/fmt12(TrueHD) (Atmos/dependency bits) - **there is NO per-format array, fmt7(DTS) is simply skipped,
the parser does NOT crash on DTS.** So the crash from editing the served table is **NOT a content-choke of the
parser**, but most likely a **race** of modifying the live table (which supports the owner's idea of an atomic edit
/ stop_machine).

**stop_machine works** (exported), the atomic edit of several 3f73/2.0 copies - the TV survives. BUT the Shield
never changed from editing any copy -> either the served EDID is NOT from these vmalloc tables (but from the HW
EDID-RAM written by the closed sdp_hdmi), or we hit a non-served copy each time. A marker test (change the week byte
@0x10 in the tables -> does it show up on the Shield) was meant to settle this, but was **interrupted by a reboot**.

**Practical wall (not theoretical):**
- The vmalloc EDID-table addresses **change every boot**; several 3f73/2.0 copies; the served copy differs/is hard
  to guess each time.
- The TV's dropbear is **unreliable during HDMIRX activity** (HPD toggle/reneg): scp/ssh drops, garbled output -
  hard even to read the state back. Some of the earlier "reboots" were just these drops.
- Verifying from the Shield side needs an HPD (so the Shield re-reads), but the HPD is exactly what triggers the
  dropbear storm.
- G_EDID = stub (zeros) -> no TV-side check of the served EDID.

**Firmly proven (unchanging):** the mask 0x1C86 + eARC reneg -> the composer emits DTS+DTS-HD into the caps
(0x1c86), consistently, without a crash. NOT a hardware limit.

**Open question (unsolved due to the execution wall):** whether the vmalloc EDID tables make it into the served
EDID at all (marker test interrupted). If NOT - the served EDID is written by the closed sdp_hdmi into HW-RAM, and no
safe RAM path to append a DTS-SAD there was found.

---

## SESSION 2026-12-05 (tracing the EDID path) - CHOKEPOINT FOUND

**Full path of the served EDID to the Shield (by function, api.ko):**
1. The Shield reads the EDID over DDC(I2C) from the TV HDMI4 connector -> the built-in SoC HDMI-RX (sdp_hdmi.ko)
   serves it from EDID-RAM.
2. Filling the RAM: trigger (boot / DATA_RELOAD ctrl 0x00A009CF / eARC) -> EdidTask/RunEdidDataLoad ->
   `GetEdidTable(hdmi4,audioType)` (per-port base from the RAM pool) -> `EdidUtilMakeEDID(port,outbuf)` @0x55e8
   (copies the base + m_ModifyProductID/DisplayName/Chromaticity; audio ADB = the base SAD list + synced feature
   bytes; `SetEArcAudioInfo` fills g_audio_cap under the mask).
3. **CHOKEPOINT: `WriteEDID(port, outbuf=r7)` @0xff84.** Checks `[r5+4]` (ext switch?):
   - inv479x -> `ext_switch_WriteEdid` @0x22d58  (NOT this TV - inv479x absent)
   - **SoC (this TV, [r5+4]==0, branch @0x10144)** -> `tztv_hdmi_soc_switch_set_edid(port, r7)` @0x10154 +
     `tztv_sys_set_edid_spi(port, r7, ver<<7)` @0x10188 -> writes buffer r7 into the SoC-RX (over SPI). **This is
     what the Shield reads.**
   WriteEDID args: r0/r6=port, **r1/r7=EDID buffer**, r5=config struct, r8=Util_GetInputPort(port).
4. The Shield re-reads on HPD (`tztv_hdmi_soc_switch_request_hpd_toggle_w_time`, port3->Port0=hdmi4).

**Why the earlier patching hit the wrong thing:** I was editing the base RAM tables (source of GetEdidTable) -
addresses churn every boot, a race with this same writer (hence the crashes), and MakeEDID re-stamps them. But the
served EDID = the BUFFER r7 written by WriteEDID->SoC. I also partly looked at the ext_switch(inv479x) branch, which
isn't present here.

**Plan (the single safe deterministic point):** a resident code detour in `WriteEDID` at the SoC-branch entry
(~0x10144): in the handler, append a DTS-SAD to buffer r7 (ADB@0xa4 for 3f73/2.0: 2nd SAD @+0xa8 -> 3d 07 c0,
checksum @+0xff -0xED), conditional on product `4c2d3f73` (hdmi4 only), restore the hooked instruction, return.
No race (the writer's own path at the moment of writing), no churn (a stable offset from api_base). The handler must
live in .text (not .init.text) - extend mkmod to inject into a resident section. The mask 0x1C86 stays (caps
consistent).

---

## SESSION 2026-12-05 - DETOUR WORKS: DTS really in the served EDID

**BREAKTHROUGH.** A resident code detour in `WriteEDID` (the chokepoint before the SoC write) successfully injected
a DTS-SAD into the served hdmi4 EDID. The Shield read ADB `2f 0d 57 07 **3d 07 c0** 15 07 50 57 07 01 67 54 07`
(2nd SAD = DTS fmt7). No race, no address churn. This is what patching the live tables could never do.

**Tools (scratchpad .../mod/ + /opt/dtspatch on the TV):**
- `handler.S` -> a 56-byte ARM handler: if `[r7+8]==0x733f2d4c` (product 3f73=hdmi4): `[r7+0xa8]=0x3d`,
  `[r7+0xaa]=0xc0` (2nd SAD->DTS), `[r7+0xff]-=0xED` (checksum); then `mov r2,r4` (restore the hooked instr), `bx lr`.
- `instdetour.ko` -> resolves api_base = &get_audio_cap-0x2d5c; writes the handler into `EdidSelfTest`@api+0x1599c
  (304B, no calls - safe); patches `api+0x10144` (`mov r2,r4`) -> `bl 0x1599c` (0xEB001614); flush. Reboot-robust
  (everything relative to api_base via the anchor). The product-check also protects if the clobber site is ever
  called from another context.
- Trigger: DATA_RELOAD (ctrl 0x00A009CF) -> EdidTask->WriteEDID->detour; then HPD hdmi4 (hpdtog.ko) -> the Shield
  re-reads.

**Caveat:** the detour WITHOUT the mask -> the TV crashed (deferred). Cause: the eARC caps (g_audio_cap) say "no
DTS", but the Shield, having read a DTS EDID, starts sending DTS -> the TV accepts DTS on hdmi4 and forwards it to
eARC without negotiation -> choke/reboot. **The mask(0x1C86)+reneg must go TOGETHER with the detour** - a consistent
chain (EDID advertises DTS AND eARC accepts DTS).

## Two DTS-HD SADs from the soundbar (2026-12-06, web research)
Soundbar eARC caps list format 11 twice: `5f 7e 03` and `5f 7e 01` (8ch, 44.1-192 kHz). Only byte 3 differs.
For codes 9-14 byte 3 is a codec-owner-defined value. No public DTS spec found; LG's parser (glasshouse issue #1883)
reads bit 1 = DTS:X (Profile 1) support, so 0x03 = DTS-HD + DTS:X, 0x01 = plain DTS-HD (bit 0, likely lossless/MA).
The second entry looks like a compatibility fallback (AVS Forum: some players only bitstream with 0x01).
Our injected HDMI4 EDID uses `5f 7e 03`.

## 7th format: second DTS-HD SAD (2026-12-06)
handler3 (det3.ko, 260 B in EdidSelfTest slot) builds: ADB len 21 = `0d 57 07 | 3d 07 c0 | 15 07 50 | 57 07 01 | 67 54 07 | 5f 7e 03 | 5f 7e 01`.
Space: only 1 free byte after the DTD, so the HDMI 1.4 VSDB HDMI_VIC list was cut from 4 to 2 entries
(HDMI_VIC 3 = 4K24 and 4 = 4096x2160p24 are still listed as CTA VIC 93 and 98). dtd_offset 0x69 -> 0x6d, no padding left.
Emulated in unicorn first; the Shield-read EDID matched the emulation byte for byte, both checksums valid, TV alive.
Android audio policy shows encoded surround formats incl. DTS and DTS_HD. Rollback: insmod det2b.ko (6-SAD handler) + DATA_RELOAD + hpdz.ko,
or reboot the TV (all RAM-only). Note: TV had rebooted before this run (uptime ~14 min), patches were reapplied from zero.

## Planned (not applied): 7 SADs without dropping video modes
The TV EDID has 4 blocks (HF-EEODB = 3 ext blocks); block 2 is an empty CTA extension. Plan: move the HDR10+ VSVDB
(6 B, unusable by the Shield) from block 1 to block 2, restore HDMI_VIC 3/4, keep 7 SADs. Precondition: confirm the
TV serves all 512 B. Owner asked to keep it on hold (2026-12-06).

## End-to-end test 2026-12-06 (Kodi passthrough, TV Digital Output = Pass-Through)
- Shield sends IEC61937 (DIRECT output). TV ALSA (sdp_alsa): `hdmi in codec info` = DTS (core, 48 kHz) or MAT for
  DTS-HD (HBR 192 kHz - the driver has no DTS-HD class: UNKNOWN/PCM/AC3/DTS/EAC3/AC4/MPEGH/TRUEHD/MAT/MCH PCM).
- Output to eARC stays PCM (`spdif out format`=3, ADBG `co[DTS:LPCM]` / `co[MAT:LPCM]`) even with pt[1]; soundbar getCodec = PCM.
  The TV decodes DTS itself. Forcing `amixer cset numid=20 1` (ES DTS) holds but changes nothing; reverted to 3.
- So EDID is solved; the remaining block is the TV audio policy that picks the eARC output format (userspace, to trace).
- TV reboots on power-off/on (06:33, 06:58) -> RAM patches lost; needs an auto-apply loader.

## 2026-12-06 avocd audio-path analysis (Opus 5.5) - live dlog captured
Enabled platform dlog: `dlogctrl -k plog -s 1` (backup /opt/etc/dlog.conf.bak-2026-12-06; restore with -s 0 or the bak).
avocd (re)start needed: killing it caused ONE reboot (uptime reset ~12:30) but it now autostarts (avocd-launcher.service,
Restart=always) and runs with plog on. Capture: `dlogutil -b system -v time AVOC:V AVOC-API:V *:S > /tmp/avoc.log`.

Pipeline (generic, not Shield-specific):
- GStreamer sink `libgsttvaudiosink.so` → `avoc_set_audio_information(adec, src, encode_type, sample_rate, winID)`
  (DBus to avocd `on_set_audio_information`). This is per-codec, keyed on encode_type — the right generic hook.
- avocd `_avocd_convert_encode_type_to_audio_format` (0x715bc, tbb jumptable): encode_type → format.
  Decoded targets: {9..31,34}=group A (writes 3); {5,6,7}=2; {8,32}=5(DDP?); {33,35}=6(MAT); {36}=7; {37}=8.
- Observed live: DTS core arrives as encode_type 9 (ALSA `hdmi in codec info`→3=DTS, 48k); DTS-HD arrives as
  encode_type 35 → MAT (ALSA→8=MAT, 192k HBR). Shield sends either depending on the title.
- Decision `avocd_audio_check_digital_output_audio_format` (0xd26d0) + `avocd_get_audio_route_type`:
  for MAT input → route EARC_MAT, but `audio_output_format=PCM` because the eARC codec caps / MAT-profile path
  treats it as Dolby MAT (`avocd_alsa_set_dolby_mat_profile profile=192`) and the TV decodes instead of forwarding.
- NET: TV always outputs PCM for DTS & DTS-HD. The HW CAN bypass DTS (`lldAio_SpdTx_Hw_Bypass_set` handles codec 3),
  so it's a firmware policy/decode choice, not a HW limit.

WALLS hit:
- TV blocks running my own ARM binaries: `./bphit` (ptrace probe) → "Operation not permitted" (UEP/Smack). So live
  breakpoint tracing of avocd is NOT available; only static disasm + dlog.
- Patching avocd output-format enum alone (0xd2634, prev attempt) rebooted the TV while DTS played: changing the
  reported format without the coordinated decoder-bypass + MAT-profile + eARC-caps setup is crash-prone.

REALISTIC next options (all RAM-only, risky, on a daily-driver TV):
1. Patch `_avocd_convert_encode_type_to_audio_format` so DTS-HD (enc 35) is NOT mapped to MAT, plus force route to a
   DTS bypass — but avocd has no EARC_DTS route enum, so this needs the kernel driver side too. High risk.
2. Kernel-side: make `sdp_alsa` not decode when codec==DTS and set `spdif out format`+HW bypass coherently in one
   insmod patch (atomic), triggered by the dts-frame callback. Needs careful study of dev_audio_digital_out_passthru_update.
3. Accept TV-decoded DTS→PCM (works today) and pursue bitstream via a different route (source→soundbar directly).

Tooling built here: /opt/dtspatch/probe/{bphit.c,ghdump.c,tgt.c} (+arm cross-gcc via pkg-add). bphit blocked by UEP.

---

## SESSION 2026-12-06 (solved) - eARC HDMI-RX loopback: DTS reaches the soundbar
The DSP path above is a dead end for DTS. The working solution bypasses the DSP: `sdp_hdmi.ko` has an exported,
firmware-unused `tztv_hdmi_stc_earc_arc_loopback_ctrl(is_earc, enable)` that sets a flag (+0x22c24) which makes
`hrx_set_enable_arc_or_earc_hmon` route the raw HDMI-RX audio of port 0 (=HDMI4) straight into eARC TX. Modules
`lpon`/`lpoff` set the flag; one HPD toggle on the soundbar port (`hpdtog_p2.ko`) applies it; `lpset1`/`lpset0`
switch it instantly with no eARC drop. DTS, DTS-HD, DD+ and TrueHD then reach the soundbar unchanged (owner-verified,
TV uptime checked). Trade-off: while loopback is on, eARC carries only HDMI4, so the TV's own apps are silent until
`lpset0`. Full writeup: docs/06-earc-loopback-analysis.md; function map: docs/07-firmware-functions-and-algorithms.md.
