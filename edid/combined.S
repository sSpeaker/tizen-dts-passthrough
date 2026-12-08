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
    @ --- patch mask at sym+0x61fc ---
    movw r5, #0x61fc
    add  r5, r4, r5
    ldr  r6, [r5]
    movw r0, #0x5406
    movt r0, #0xe301          @ 0xE3015406
    cmp  r6, r0
    bne  .Lcall              @ already patched or unexpected -> skip write
    movw r0, #0x5c86
    movt r0, #0xe301          @ 0xE3015C86
    str  r0, [sp]
    mov  r0, r5
    mov  r1, sp
    mov  r2, #4
    bl   probe_kernel_write
    bl   v7_flush_kern_cache_all
.Lcall:
    @ --- call RunEARCState() at sym+0xb228 ---
    movw r0, #0xb228
    add  r0, r4, r0
    blx  r0
    mvn  r0, #0              @ return -1 (clean unload)
    add  sp, sp, #8
    pop  {r4,r5,r6,pc}
