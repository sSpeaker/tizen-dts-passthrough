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
    movw r5, #0x61fc
    add  r4, r4, r5
    str  r4, [sp,#4]
    ldr  r6, [r4]
    movw r3, #0x5406
    movt r3, #0xe301
    cmp  r6, r3
    bne  .Lmis
    movw r3, #0x5c86
    movt r3, #0xe301
    str  r3, [sp]
    mov  r0, r4
    mov  r1, sp
    mov  r2, #4
    bl   probe_kernel_write
    cmp  r0, #0
    bne  .Lwf
    bl   v7_flush_kern_cache_all
    ldr  r4, [sp,#4]
    ldr  r6, [r4]
    movw r3, #0x5c86
    movt r3, #0xe301
    cmp  r6, r3
    bne  .Lrb
    mov  r0, #42
    b    .Ld
.Lmis: mov r0,#17
    b .Ld
.Lwf:  mov r0,#13
    b .Ld
.Lrb:  mov r0,#5
.Ld:
    rsb  r0, r0, #0
    add  sp, sp, #8
    pop  {r4,r5,r6,pc}
