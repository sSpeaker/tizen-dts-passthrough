# Everything we tried (incl. dead ends)

Chronological-ish list of approaches, what happened, and the lesson. Dead ends are kept deliberately so the
next attempt doesn't repeat them.

## STAGE A — EDID (these converged to the working solution)
1. **Patch the base RAM EDID tables** (source of `GetEdidTable`). Dead end: the table addresses churn every
   boot, and a background `eArcTask` reads the table while we edit -> half-modified read -> TV hard-reset.
   Lesson: don't patch the live vmalloc EDID tables; patch at the single WriteEDID chokepoint instead.
2. **Boot-mask only (option 2).** Just widening the eARC cap mask doesn't add SADs to the served EDID, because
   the audio block is composed once at boot and cached (`cap_chng=0`); it never recomposes. Lesson: you need
   the WriteEDID detour to actually change the SADs, plus the mask for consistency.
3. **WriteEDID detour, DTS-only handler** (`handler.S`) -> worked: Shield saw DTS. Then **+ DTS-HD, 6 SADs**
   (`handler2.S`/`det2b`), then **7 SADs incl. 2nd DTS-HD** (`handler3.S`/`det3`), trimming the HDMI_VIC list
   for space. WORKING and verified.
4. **Module loading pitfalls.** A hollowed module whose init returns `>=0` stays resident and blocks later
   loads with `File exists`; `rmmod` of a hollowed module runs the donor's real exit -> crash. Fixed by
   returning `-1` from the installer (self-unload) and giving every module a unique `this_module` name.
5. **Detour without the mask** -> TV crashed when the Shield actually sent DTS (advertised caps vs internal
   caps inconsistent). Lesson: mask + detour must be applied together.
6. **Verify-not-OK on EDID write** was caused by the HDMI-RX being in runtime suspend (TV standby). Fixed by
   `echo 1 > /sys/devices/platform/sdp-power/devices/sdp-hdmi/get` and waking the TV first.
   **That `get` must be paired with a `put`** (found 2026-12-09): we left the reference held for days, and a
   held reference reboots the TV about 50 s into standby. See `docs/05-tv-environment.md`.

## 7th format / "don't drop video modes"
- Owner disliked trimming HDMI_VIC. Planned (NOT applied) "option 1": the TV EDID is really 4 blocks
  (HF-EEODB `e2 78 03`); block 2 is an empty CTA extension. Move the HDR10+ VSVDB (6 B, which the Shield can't
  output anyway) from block 1 into block 2, restore both HDMI_VICs, keep 7 SADs, keep block0[0x7e]=1.
  Precondition: confirm the TV serves all 512 B. Left on hold.

## STAGE B/C — getting the bitstream OUT through the DSP path (all dead ends)
These all tried to make the TV's own audio DSP forward DTS. They are dead ends; the DSP path cannot carry DTS
at any layer. The working solution bypasses the DSP entirely (eARC HDMI-RX loopback, see
[`06-earc-loopback-analysis.md`](06-earc-loopback-analysis.md)).

7. **Menu "Digital output = Pass-Through."** Helps for Dolby but DTS/DTS-HD still decode to PCM
   (`pt[1]` in the kernel log, but `co[DTS:LPCM]`). The menu passthrough path doesn't cover DTS.
8. **Force `spdif out format = ES DTS`** via `amixer -c0 cset numid=20 1`. The value sticks but the pipeline
   doesn't reconfigure; the TV keeps decoding. Reverted. **Why it can't work:** the ALSA format table at
   `.rodata+0x12a8` in `sdp_alsa.ko` maps both `ES DTS` and `ES DTS NEO` to `PCM(1)`, so the value is
   translated back to PCM before the TX.
9. **Patch avocd decision at 0xd2634** to divert DTS-HD(MAT) to the ES_DTS branch (`avocd/`). **Rebooted the
   TV** when DTS started — decoder/MAT-profile/eARC-caps left incoherent. The avocd service autostarts
   (`Restart=always`) so the patch is lost on the reboot anyway. Dead end as a standalone change.
10. **Kill/restart avocd to re-read with plog on.** Killing avocd once caused a reboot; it then autostarts.
    Not a fix, just a tracing side effect.
11. **ptrace live tracer of avocd** (`probe/bphit.c`, a one-shot breakpoint-on-all-threads tool). **Blocked:**
    the TV refuses to exec our own native ARM binary ("Operation not permitted"). This is *why* the
    `/dev/video40`+dotnet physmem path matters. `probe/tgt.c` was the local self-test; `probe/ghdump.c` a
    GHashTable dumper for avocd's property store (also needs native exec, so unused on the TV).
12. **Patch the eARC descriptor builder `dev_audio_info_update_to_earc_tx` to send DTS down the AC3 case**
    (modules `earcdts.ko` / `earcdts2.ko` / `earcdts3.ko`, redirecting `r5==3` into the AC3 branch). **Wrong
    premise:** `r5` is the eARC **output format enum**, not the input codec, and `3` in that enum is **ES AAC**,
    not DTS — and the enum has no DTS value at all. So the redirected case never fires for DTS. One cave-handler
    variant of this produced **silence**, but the test was unclean (the log showed `in=0`, i.e. no DTS was
    actually arriving at that moment); the patch was rolled back (`earcrev.ko`) and sound returned. Lesson:
    decode the enum before patching, and only test with the real codec confirmed live (`hdmi in codec info` = DTS).
13. **Hardware SPDIF/eARC bypass `lldAio_SpdTx_Hw_Bypass_set` via `audio asb test`.** The function does handle
    the DTS codec id (3), but its only live caller reachable from userspace, `audio_asb_test_put`, is a
    **factory self-test**: it runs a test and returns a canned result, it does not switch the playback route.
    Not usable as a route switch.
14. **The `hdmi-loopback` byte in the 8-byte eARC descriptor.** The log flag `[non-hdmi-loopback]` looked like
    the source selector, and `sdp_swi_set_earc_alsa_info` does store that byte (around `+0x22c34`), but
    **nothing reads it to choose the eARC source.** Setting it from the ALSA side changes nothing. The real
    source switch is a different flag (`+0x22c24`) driven by the state machine — that is the working path.

## Methodology dead end (cost us a false "it works")
- **Trusting a result without re-checking TV uptime.** On 2026-12-06 ~22:29 the TV rebooted silently a few
  minutes after loopback was first enabled (`MICOM ... ErrorState(0x06) ... call reboot`, `WDC(22)`). The
  owner's "DTS-HD / DD+ / TrueHD / YouTube all OK" checks at ~22:40 then ran on an **unpatched, rebooted** TV
  and were counted as success by mistake. Lesson (now a standing rule): check `uptime` before and after every
  test; if it reset, the RAM patches are gone and the result is invalid. The simplified chain was re-verified
  from a clean boot afterwards.

## Diagnostics enabled for tracing
- Platform dlog turned on: `dlogctrl -k plog -s 1` (was `plog=0`). Backup `/opt/etc/dlog.conf.bak-2026-12-06`.
  Revert: `dlogctrl -k plog -s 0`. Needed because `avocd`'s decision logs only appear with plog on.

## Operational gotchas worth remembering
- **`ssh tv` runs through the Vetro root agent (a serial queue).** A long/blocking command stalls every root
  command on the TV. Run long jobs detached writing to a file, poll with short reads.
- **`ssh tv` does not pass stdin** (writes empty files). Copy with scp/sftp to a staging path, verify md5,
  then `cp`.
- **scp straight to `/opt/edidtool/edidtool.dll` is unreliable** (lands wrong md5). Stage in `/tmp`, md5-check,
  `cp` into place.
- The TV reboots on power-off/standby cycles; all RAM patches vanish -> a boot-time applier is required.
  *Correction 2026-12-09:* a reboot in standby is what a leaked `sdp-hdmi/get` reference causes
  (`docs/05-tv-environment.md`). With the reference released, the TV stayed up through 180 s of standby and
  woke without a reboot (3 runs), so the RAM patches survive that. Longer and deep standby are not tested.
