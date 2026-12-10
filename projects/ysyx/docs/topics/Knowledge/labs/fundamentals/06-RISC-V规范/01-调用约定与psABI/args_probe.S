/* args_probe.S -- 参数传递实测（psABI 2.1 节）：
 * sum10(a0..a7, stack1, stack2)：前八个参数恰好占满 a0-a7，第九、十个按栈传；
 * 主调方按 16 字节对齐压栈。返回和经 a0，退出码 = 和 & 0xff = 55（1..10 求和）。
 * 另测 2×XLEN 参数走寄存器对：low 在编号小的寄存器。 */
    .section .text
    .globl _start
_start:
    addi sp, sp, -16
    li t0, 9
    sw t0, 0(sp)            # 第九个参数（栈上第一个）
    li t0, 10
    sw t0, 4(sp)            # 第十个参数
    li a0, 1
    li a1, 2
    li a2, 3
    li a3, 4
    li a4, 5
    li a5, 6
    li a6, 7
    li a7, 8
    call sum10              # a0-a7 八个寄存器 + 栈上 9、10
    addi sp, sp, 16
    # sum10 返回 a0..a7 与栈上两参数之和 = 1+2+3+4+5+6+7+8+9+10 = 55
    li t2, 55
    bne a0, t2, 1f
    # 2×XLEN 参数对：低位在 a2、高位在 a3
    li a2, 100              # low
    li a3, 0                # high
    call take_pair
    li t2, 100
    bne a0, t2, 1f
    li a0, 55               # 全对：退出码 55
    j fin
1:
    li a0, 9                # 错码
fin:
    li a7, 93
    ecall

# sum10: a0..a7 八个寄存器参数 + 0(sp)/4(sp) 两个栈参数
sum10:
    add a0, a0, a1
    add a0, a0, a2
    add a0, a0, a3
    add a0, a0, a4
    add a0, a0, a5
    add a0, a0, a6
    add a0, a0, a7
    lw t0, 0(sp)            # 第九个参数（调用方 0(sp)）
    add a0, a0, t0
    lw t0, 4(sp)            # 第十个参数
    add a0, a0, t0
    ret

# take_pair: 2×XLEN 参数走 a2:a3 对（低在 a2）
take_pair:
    mv a0, a2
    ret
