.syntax unified
.arm
.section .init.text,"ax",%progbits
.globl init_module
.type init_module,%function
init_module:
    movw r4, #:lower16:tztv_hdmi_switch_get_audio_cap
    movt r4, #:upper16:tztv_hdmi_switch_get_audio_cap
    movw r5, #0x61fc
    add  r4, r4, r5
    ldr  r2, [r4]
    movw r3, #0x5c86
    movt r3, #0xe301
    cmp  r2, r3
    moveq r0, #42
    beq  .Le
    movw r3, #0x5406
    movt r3, #0xe301
    cmp  r2, r3
    moveq r0, #17
    movne r0, #5
.Le:
    rsb  r0, r0, #0
    bx   lr
