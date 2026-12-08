.syntax unified
.arm
.section .init.text,"ax",%progbits
.globl init_module
.type init_module,%function
init_module:
    push {r4,lr}
    mov  r0, #3           @ port (hdmi4? test)
    movw r1, #1500        @ ms HPD low
    bl   tztv_hdmi_switch_set_hpd_toggle_with_time
    mvn  r0, #0           @ return -1 (clean, no load)
    pop  {r4,pc}
