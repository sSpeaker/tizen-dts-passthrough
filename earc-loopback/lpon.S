.syntax unified
.arm
.section .init.text,"ax",%progbits
.globl init_module
.type init_module,%function
@ eARC TX audio source = HDMI-RX loopback (on)
@ tztv_hdmi_stc_earc_arc_loopback_ctrl(is_earc=1, enable=1)  (sdp_hdmi.ko export)
init_module:
    push {r4,lr}
    mov  r0, #1
    mov  r1, #1
    bl   tztv_hdmi_stc_earc_arc_loopback_ctrl
    mvn  r0, #0           @ return -1 -> module never stays loaded
    pop  {r4,pc}
