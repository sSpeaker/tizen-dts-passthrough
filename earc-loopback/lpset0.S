.syntax unified
.arm
.section .init.text,"ax",%progbits
.globl init_module
.type init_module,%function
@ Switch eARC TX source instantly (no HPD): loopback flag = 0, then re-run
@ hrx_set_enable_arc_or_earc_hmon(hrx, is_arc=0, is_earc=1) so the HMON mux follows the flag.
@ anchor = tztv_hdmi_stc_earc_arc_loopback_ctrl (sdp_hdmi .text+0xe0), hmon = anchor+0x27cf8.
@ Returns: -1 (EPERM) done, -5 (EIO) guard mismatch -> nothing written.
init_module:
    push {r4,r5,r6,lr}
    movw r4, #:lower16:tztv_hdmi_stc_earc_arc_loopback_ctrl
    movt r4, #:upper16:tztv_hdmi_stc_earc_arc_loopback_ctrl
    @ guards: movw r3,#.. at +0xc, movt r3,#.. at +0x14, hmon prologue
    ldr  r0, [r4, #0xc]
    movw r1, #0xf000
    movt r1, #0xfff0
    and  r2, r0, r1
    movw r3, #0x3000
    movt r3, #0xe300
    cmp  r2, r3
    bne  bad
    ldr  r6, [r4, #0x14]
    and  r2, r6, r1
    movt r3, #0xe340
    cmp  r2, r3
    bne  bad
    movw r1, #0x7cf8
    movt r1, #0x0002
    add  r5, r4, r1               @ r5 = hmon
    ldr  r2, [r5]
    movw r3, #0xc00d
    movt r3, #0xe1a0
    cmp  r2, r3
    bne  bad
    ldr  r2, [r5, #4]
    movw r3, #0xd870
    movt r3, #0xe92d
    cmp  r2, r3
    bne  bad
    @ decode LANCHOR0 = movw imm | movt imm<<16
    ubfx r1, r0, #0, #12
    ubfx r2, r0, #16, #4
    orr  r1, r1, r2, lsl #12
    ubfx r2, r6, #0, #12
    ubfx r3, r6, #16, #4
    orr  r2, r2, r3, lsl #12
    orr  r1, r1, r2, lsl #16
    ldr  r1, [r1]                 @ *LANCHOR0
    ldr  r6, [r1, #0xb0c]         @ hrx
    cmp  r6, #0
    beq  bad
    mov  r0, #1
    mov  r1, #0
    blx  r4                       @ loopback_ctrl(1,0)
    mov  r0, r6
    mov  r1, #0
    mov  r2, #1
    blx  r5                       @ hmon(hrx,0,1)
    mvn  r0, #0
    pop  {r4,r5,r6,pc}
bad:
    mvn  r0, #4
    pop  {r4,r5,r6,pc}
