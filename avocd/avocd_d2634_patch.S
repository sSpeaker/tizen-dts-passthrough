@ avocd  avocd_audio_check_digital_output_audio_format  @ file-offset 0xd2634 (Thumb)
@ Original 20 bytes (little-endian, from /opt/dtspatch/avocd_orig_d2634.oct):
@   4b f2 14 03  c0 f2 13 03  c7 22  cd f8 04 80  cd f8 00 a0  05 e7
@ Decoded original (route "MCH/other" fallthrough that logs & returns PCM path):
@     movw r3,#45076 ; movt r3,#19 ; movs r2,#199 ; str.w sl,[sp,#4] ; str.w sl,[sp] ; b.n 0x2454
@ Experimental patch (avocd_patch_d2634.oct): insert  cmp r4,#1 ; beq 0x25aa  before the block,
@ to divert DTS-HD(MAT) input to the ES_DTS output branch instead of PCM.
@   01 2c  b8 d0  4b f2 14 03  c0 f2 13 03  c7 22  cd e9 00 a8  05 e7
@     cmp r4,#1 ; beq.n 0x25aa ; movw r3,#45076 ; movt r3,#19 ; movs r2,#199 ; strd sl,r8,[sp] ; b.n 0x2454
@ RESULT: TV rebooted when DTS actually started (decoder/MAT-profile/eARC-caps left incoherent). DEAD END as-is.
