.syntax unified
.arm
.text
.globl h
h:
    ldr  r0, [r7, #8]
    movw r1, #0x2d4c
    movt r1, #0x733f
    cmp  r0, r1
    bne  9f
    @ memmove [0xb4..0xfa] -> [0xb7..0xfd] (high->low, +3)
    mov  r0, #0xfa
1:  ldrb r1, [r7, r0]
    add  r2, r0, #3
    strb r1, [r7, r2]
    cmp  r0, #0xb4
    subne r0, r0, #1
    bne  1b
    @ ADB header len 15->18
    mov  r0, #0x32
    strb r0, [r7, #0xa4]
    @ SAD2 (0xa8) -> DTS 3d 07 c0
    mov  r0, #0x3d
    strb r0, [r7, #0xa8]
    mov  r0, #0xc0
    strb r0, [r7, #0xaa]
    @ new SAD6 (0xb4) -> DTS-HD 5f 7e 03
    mov  r0, #0x5f
    strb r0, [r7, #0xb4]
    mov  r0, #0x7e
    strb r0, [r7, #0xb5]
    mov  r0, #0x03
    strb r0, [r7, #0xb6]
    @ dtd_offset 0x69 -> 0x6c
    mov  r0, #0x6c
    strb r0, [r7, #0x82]
    @ recompute block1 checksum (sum 0x80..0xfe)
    mov  r0, #0x80
    mov  r1, #0
2:  ldrb r2, [r7, r0]
    add  r1, r1, r2
    add  r0, r0, #1
    cmp  r0, #0xff
    bne  2b
    rsb  r1, r1, #0
    and  r1, r1, #0xff
    strb r1, [r7, #0xff]
9:  mov  r2, r4
    bx   lr
