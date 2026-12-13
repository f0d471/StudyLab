/* ecall_probe.S -- ecall 对参数寄存器的影响实测：write 前后各留一份 a3(=x13) 的影子，
 * write 后比对影子，被改则置错码。退出码 0 = a3 在 ecall 后保持不变。
 * （本沙箱实测 write 的返回值覆盖 a0、a1-a6 保持；EEI 不承诺保留，防御性写法放 s 系。） */
    .section .text
    .globl _start
_start:
    li a0, 1                # fd
    la a1, msg
    li a2, 2
    li a7, 64               # write
    li a3, 1234             # 循环计数假设放在 a3
    ecall
    li x29, 1234            # 影子：期望值
    bne a3, x29, broken     # a3 被改 -> broken
    li a0, 0
    li a7, 93
    ecall
broken:
    li a0, 7                # a3 在 ecall 后被改的错码
    li a7, 93
    ecall
    .section .rodata
msg: .ascii "OK"
