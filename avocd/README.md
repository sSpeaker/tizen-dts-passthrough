# avocd/ — STAGE C audio-policy patch experiment (DEAD END: reboots the TV)

The audio policy daemon `avocd` classifies DTS-HD as MAT and always selects a PCM eARC output for DTS/DTS-HD
(full trace: `../docs/02-avocd-audio-path.md`). This folder holds the experiment that tried to divert the
decision to an ES_DTS output by patching `avocd` in memory.

- `avocd_orig_d2634.oct` / `avocd_patch_d2634.oct` — the original and patched 20 bytes at avocd file-offset
  `0xd2634` (octal-escaped for `printf | dd`).
- `avocd_d2634_patch.S` — commented disassembly of both, and the intended control-flow change
  (`cmp r4,#1; beq 0x25aa` to send MAT-classified input to the ES_DTS branch).

**Result: the TV rebooted** when DTS actually started, because changing only avocd's chosen output format
leaves the decoder engaged and the Dolby-MAT profile + eARC caps inconsistent. Kept as a documented dead end;
do not apply as-is. The promising direction is the coherent kernel-side switch described in
`../docs/02-avocd-audio-path.md` (§ "The real fix").
