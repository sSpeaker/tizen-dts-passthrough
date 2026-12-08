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
    sub  r4, r4, r5
    movw r5, #0x599c
    movt r5, #0x0001
    add  r0, r4, r5
    adr  r1, blob
    mov  r2, #260
    bl   probe_kernel_write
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
    .word 0x1a000039
    .word 0xe5d700a4
    .word 0xe350002f
    .word 0x1a000036
    .word 0xe5d70082
    .word 0xe3500069
    .word 0x1a000033
    .word 0xe5d700bf
    .word 0xe350006e
    .word 0x1a000030
    .word 0xe5d700c9
    .word 0xe3500080
    .word 0x1a00002d
    .word 0xe3a000fa
    .word 0xe7d71000
    .word 0xe2802004
    .word 0xe7c71002
    .word 0xe35000ce
    .word 0x12400001
    .word 0x1afffff9
    .word 0xe3a000cb
    .word 0xe7d71000
    .word 0xe2802006
    .word 0xe7c71002
    .word 0xe35000b4
    .word 0x12400001
    .word 0x1afffff9
    .word 0xe3a00035
    .word 0xe5c700a4
    .word 0xe3a0003d
    .word 0xe5c700a8
    .word 0xe3a000c0
    .word 0xe5c700aa
    .word 0xe3a0005f
    .word 0xe5c700b4
    .word 0xe5c700b7
    .word 0xe3a0007e
    .word 0xe5c700b5
    .word 0xe5c700b8
    .word 0xe3a00003
    .word 0xe5c700b6
    .word 0xe3a00001
    .word 0xe5c700b9
    .word 0xe3a0006c
    .word 0xe5c700c5
    .word 0xe3a00040
    .word 0xe5c700cf
    .word 0xe3a0006d
    .word 0xe5c70082
    .word 0xe3a00080
    .word 0xe3a01000
    .word 0xe7d72000
    .word 0xe0811002
    .word 0xe2800001
    .word 0xe35000ff
    .word 0x1afffffa
    .word 0xe2611000
    .word 0xe20110ff
    .word 0xe5c710ff
    .word 0xe1a02004
    .word 0xe12fff1e
