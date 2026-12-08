.syntax unified
.arm
.section .init.text,"ax",%progbits
.globl init_module
.type init_module,%function
init_module:
    push {r4,r5,r6,lr}
    sub  sp, sp, #8
    movw r4, #:lower16:tztv_hdmi_switch_get_audio_cap
    movt r4, #:upper16:tztv_hdmi_switch_get_audio_cap
    movw r5, #0x2d5c
    sub  r4, r4, r5                 @ api_base
    @ 1) write handler blob (56 bytes) -> api_base+0x1599c (EdidSelfTest)
    movw r5, #0x599c
    movt r5, #0x0001
    add  r0, r4, r5
    adr  r1, blob
    mov  r2, #56
    bl   probe_kernel_write
    @ 2) write bl-patch 0xEB001614 -> api_base+0x10144
    movw r6, #0x1614
    movt r6, #0xeb00
    str  r6, [sp]
    movw r5, #0x0144
    movt r5, #0x0001
    add  r0, r4, r5
    mov  r1, sp
    mov  r2, #4
    bl   probe_kernel_write
    bl   v7_flush_kern_cache_all
    mvn  r0, #0
    add  sp, sp, #8
    pop  {r4,r5,r6,pc}
.align 2
blob:
    .word 0xe5970008
    .word 0xe3021d4c
    .word 0xe347133f
    .word 0xe1500001
    .word 0x1a000006
    .word 0xe3a0003d
    .word 0xe5c700a8
    .word 0xe3a000c0
    .word 0xe5c700aa
    .word 0xe5d700ff
    .word 0xe24000ed
    .word 0xe5c700ff
    .word 0xe1a02004
    .word 0xe12fff1e
