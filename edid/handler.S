.syntax unified
.arm
.text
.globl h
h:
    ldr  r0, [r7, #8]
    movw r1, #0x2d4c
    movt r1, #0x733f
    cmp  r0, r1
    bne  1f
    mov  r0, #0x3d
    strb r0, [r7, #0xa8]
    mov  r0, #0xc0
    strb r0, [r7, #0xaa]
    ldrb r0, [r7, #0xff]
    sub  r0, r0, #0xed
    strb r0, [r7, #0xff]
1:
    mov  r2, r4
    bx   lr
