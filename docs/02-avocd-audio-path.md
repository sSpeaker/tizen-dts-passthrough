# STAGE B/C — the TV audio path, and why DTS is decoded to PCM (STUCK)

Once STAGE A makes a source send a DTS/DTS-HD bitstream, the TV **receives** it fine — but it decodes it to
PCM and sends PCM over eARC. This document is the full trace of why, so the next attempt starts from facts.
Logs here were captured live with platform logging enabled (`dlogctrl -k plog -s 1`) and the daemon's own
`AVOC` dlog tag; buffers dumped with `dlogutil -b system -v time AVOC:V AVOC-API:V *:S`.

## The players (all generic, none Shield-specific)
| Process / module | Role |
|---|---|
| `libgsttvaudiosink.so` (in `tvs-daemon`, pid of `tvs-daemon`) | GStreamer sink; tells avocd the incoming codec |
| `avocd` (`/usr/bin/avocd`, `avocd-launcher.service`, `Restart=always`) | audio policy: picks the eARC output format |
| `sdp_alsa.ko` | SoC audio driver: the HDMI-in decoder + the SPDIF/eARC TX formatter + HW bypass |

`tvs-daemon` opens the ALSA controls (`/dev/snd/controlC0`); `avocd` makes the policy decision and drives
`sdp_alsa` through `ppi_audio_*` / `amixer`-style controls.

## The decision, step by step (from live logs)
1. `libgsttvaudiosink.so` calls over D-Bus:
   `avoc_set_audio_information(adec, src=3, encode_type, sample_rate, winID)`.
   Observed `encode_type` values: **DTS core = 9**, **DTS-HD = 35**. (Silence/transition = -1/0.)
2. `avocd::_avocd_convert_encode_type_to_audio_format` (file-offset `0x715bc`, a `tbb` jump table) maps
   encode_type -> an internal audio-format enum. Decoded table targets:
   - `{9..31,34}` -> group A (writes format code 3)
   - `{5,6,7}` -> 2 ; `{8,32}` -> 5 (DD+) ; **`{33,35}` -> 6 (MAT)** ; `{36}` -> 7 ; `{37}` -> 8
   So **DTS-HD (35) is classified as MAT**, because DTS-HD rides HBR exactly like Dolby TrueHD/MAT and the
   firmware does not separate them here.
3. `avocd::on_set_audio_information` -> `avocd_get_audio_route_type` (`avoc_audio_receiver.cpp`): for a MAT
   input it logs `input_format=[MAT], ARC Codec support value[3], ARC Atmos support[1], eARC[1]` and selects
   `AUDIO_ROUTE_TYPE_EARC_MAT`. There are route enums for `EARC_DDP/DD/PCM/MAT/MCH_PCM`, TV_*, ARC_*, WIFI_*,
   SPDIF* — but **no `EARC_DTS`**.
4. `avocd::avocd_update_digital_audio_output_format` logs
   `audio_output_format[PCM], route_type[AUDIO_ROUTE_TYPE_EARC_MAT] arc_atmos[1]` and sets
   `avocd_alsa_set_dolby_mat_profile(profile=192)`. Output format = **PCM**. The TV decodes.
5. The decision function `avocd_audio_check_digital_output_audio_format` (file-offset `0xd26d0`) +
   `_avocd_get_audio_format` (`0x227`-logged: `output audio format type [7](3:PCM/7:PASS_THROUGH/8:AUTO)`):
   even with the menu set to "Pass-Through" (type 7), DTS/DTS-HD inputs resolve to a PCM eARC output.
6. The SPDIF output-format ALSA enum (`numid=20`) offers `NEO ES DTS / ES DTS / ES DolbyDigital / PCM / ES AAC
   / ES DDPlus / MAT / MCH PCM`; `avocd` tags `NEO_ES_DTS` and `ES_DTS` as **`NOT_USED`**. The DTS output
   formats physically exist in the driver but the policy daemon never selects them.

## The crucial counter-fact: the hardware CAN bitstream DTS
In `sdp_alsa.ko`, `lldAio_SpdTx_Hw_Bypass_set` explicitly handles codec ids `2`(AC3), **`3`(DTS)**, `4`(EAC3),
`12`, `13`. The ALSA `hdmi in codec info` enum is `{0 UNKNOWN,1 PCM,2 AC3,3 DTS,4 EAC3,5 AC4,6 MPEGH,7 TRUEHD,
8 MAT,9 MCH PCM}`. So the SoC's SPDIF/eARC TX formatter is capable of passing a DTS bitstream through
untouched — the block is **firmware policy in avocd + the decoder staying engaged**, not silicon.

## Observed ALSA state during DTS playback
| Control (card0) | DTS core | DTS-HD |
|---|---|---|
| `hdmi in codec info` (numid 152) | `DTS` (3) | `MAT` (8) |
| `hdmi in sf info` (numid 149) | 48000 | 192000 (HBR) |
| `spdif out format` (numid 20) | `PCM` (3) | `PCM` (3) |
| `pass through out` (numid 182) | on | on |
| soundbar `getCodec` (IP control :1516) | `PCM` | `PCM` |
| kernel ADBG line | `co[DTS:LPCM]` | `co[MAT:LPCM]` |

`co[X:Y]` = input codec X decoded to output Y. Y is always LPCM.

## Why a naive fix fails
Flipping only one knob leaves the pipeline inconsistent:
- Setting `spdif out format = ES DTS` via `amixer numid=20` **sticks but does nothing** — the decoder is still
  engaged and the route/profile still say MAT->PCM, so the TX keeps emitting decoded PCM.
- Patching avocd's decision to pick an ES_DTS output (see `../avocd/`) **reboots the TV** when DTS starts,
  because the decoder bypass, the Dolby-MAT profile and the eARC caps are not switched coherently.

## The real fix (open)
A correct DTS passthrough needs, applied **atomically** when the incoming codec is DTS/DTS-HD:
1. decoder -> **bypass** (stop decoding; `dev_audio_digital_out_passthru_update` /
   `dev_aio_dtsframesizechange_callback` in `sdp_alsa` are the entry points to study);
2. `spdif out format` -> `ES DTS` (core) or the HBR/MAT raw passthrough for DTS-HD;
3. `lldAio_SpdTx_Hw_Bypass_set` for the DTS codec id;
4. eARC caps / `dolby_mat_profile` left consistent so the state machine doesn't fault.

Doing this from the **kernel driver** (one coherent change, triggered by the dts-frame callback) is more
promising than patching `avocd`, because the driver already owns all four knobs. Apply it via the
`/dev/video40` physmem primitive (RAM-only, re-appliable) and gate on the firmware string.

## Relevant symbols (this firmware)
- avocd (userspace, Thumb, non-PIE; vaddr = 0x10000 + file-offset):
  `_avocd_convert_encode_type_to_audio_format` 0x715bc ·
  `avocd_audio_check_digital_output_audio_format` 0xd26d0 ·
  decision fallthrough patched in the experiment 0xd2634 ·
  `avocd_get_audio_route_type`, `avocd_update_digital_audio_output_format`, `avocd_alsa_set_dolby_mat_profile`.
- sdp_alsa.ko: `lldAio_SpdTx_Hw_Bypass_set`, `dev_audio_digital_out_passthru_update`,
  `dev_aio_dtsframesizechange_callback`, `_spdif_out_format_put`, `dtv_bypass_route_put`, `is_spdif_out_enable`.
