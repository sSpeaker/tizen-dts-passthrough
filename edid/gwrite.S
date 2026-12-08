.syntax unified
.arm
.section .init.text,"ax",%progbits
.globl init_module
.type init_module,%function
init_module:
    push {r4,r5,r6,r7,lr}
    sub  sp, sp, #8
    movw r4, #:lower16:tztv_hdmi_switch_get_audio_cap
    movt r4, #:upper16:tztv_hdmi_switch_get_audio_cap
    movw r5, #0x5f7c
    add  r5, r4, r5
    ldr  r0, [r5]
    movw r6, #0x5f8c
    add  r6, r4, r6
    ldr  r1, [r6]
    ubfx r2, r0, #0, #12
    ubfx r3, r0, #16, #4
    orr  r2, r2, r3, lsl #12
    ubfx r7, r1, #0, #12
    ubfx r3, r1, #16, #4
    orr  r7, r7, r3, lsl #12
    orr  r2, r2, r7, lsl #16        @ r2 = &g_audio_cap
    ldr  r3, [r2]                   @ current word
    uxth r0, r3
    movw r1, #0x1406
    cmp  r0, r1
    bne  .Lnot
    orr  r3, r3, #0x880             @ set DTS(7)+DTS-HD(11) -> 0x1C86
    str  r3, [sp]
    mov  r0, r2
    mov  r1, sp
    mov  r2, #4
    bl   probe_kernel_write
    cmp  r0, #0
    movne r0, #13
    moveq r0, #42
    b    .Ld
.Lnot:
    and  r1, r0, #0x880
    cmp  r1, #0x880
    moveq r0, #17
    movne r0, #5
.Ld:
    rsb  r0, r0, #0
    add  sp, sp, #8
    pop  {r4,r5,r6,r7,pc}
