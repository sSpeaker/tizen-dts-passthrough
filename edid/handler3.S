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
    @ guards: untouched original layout only
    ldrb r0, [r7, #0xa4]
    cmp  r0, #0x2f
    bne  9f
    ldrb r0, [r7, #0x82]
    cmp  r0, #0x69
    bne  9f
    ldrb r0, [r7, #0xbf]
    cmp  r0, #0x6e
    bne  9f
    ldrb r0, [r7, #0xc9]
    cmp  r0, #0x80
    bne  9f
    @ seg2 [0xce..0xfa] -> +4 (high->low)
    mov  r0, #0xfa
1:  ldrb r1, [r7, r0]
    add  r2, r0, #4
    strb r1, [r7, r2]
    cmp  r0, #0xce
    subne r0, r0, #1
    bne  1b
    @ seg1 [0xb4..0xcb] -> +6 (high->low)
    mov  r0, #0xcb
2:  ldrb r1, [r7, r0]
    add  r2, r0, #6
    strb r1, [r7, r2]
    cmp  r0, #0xb4
    subne r0, r0, #1
    bne  2b
    mov  r0, #0x35          @ ADB len 15 -> 21
    strb r0, [r7, #0xa4]
    mov  r0, #0x3d          @ SAD2 -> DTS 3d 07 c0
    strb r0, [r7, #0xa8]
    mov  r0, #0xc0
    strb r0, [r7, #0xaa]
    mov  r0, #0x5f          @ SAD6 5f 7e 03, SAD7 5f 7e 01
    strb r0, [r7, #0xb4]
    strb r0, [r7, #0xb7]
    mov  r0, #0x7e
    strb r0, [r7, #0xb5]
    strb r0, [r7, #0xb8]
    mov  r0, #0x03
    strb r0, [r7, #0xb6]
    mov  r0, #0x01
    strb r0, [r7, #0xb9]
    mov  r0, #0x6c          @ VSDB len 14 -> 12
    strb r0, [r7, #0xc5]
    mov  r0, #0x40          @ HDMI_VIC_LEN 4 -> 2
    strb r0, [r7, #0xcf]
    mov  r0, #0x6d          @ dtd_offset 0x69 -> 0x6d
    strb r0, [r7, #0x82]
    mov  r0, #0x80          @ checksum
    mov  r1, #0
3:  ldrb r2, [r7, r0]
    add  r1, r1, r2
    add  r0, r0, #1
    cmp  r0, #0xff
    bne  3b
    rsb  r1, r1, #0
    and  r1, r1, #0xff
    strb r1, [r7, #0xff]
9:  mov  r2, r4
    bx   lr
