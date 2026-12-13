/* regs_probe.S -- 编程模型探针：x1..x31 各写特征值 i 并累加，x0 试图写 5 证明硬连线零。
 * 退出码 = 累加和 & 0xff = 240（0xF0）。Linux syscall 直出，无 libc。 */
    .section .text
    .globl _start
_start:
    li x1, 1
    li x2, 2
    li x3, 3
    li x4, 4
    li x5, 5
    li x6, 6
    li x7, 7
    li x8, 8
    li x9, 9
    li x10, 10
    li x11, 11
    li x12, 12
    li x13, 13
    li x14, 14
    li x15, 15
    li x16, 16
    li x17, 17
    li x18, 18
    li x19, 19
    li x20, 20
    li x21, 21
    li x22, 22
    li x23, 23
    li x24, 24
    li x25, 25
    li x26, 26
    li x27, 27
    li x28, 28
    li x29, 29
    li x30, 30
    li x31, 31
    add x1, x1, x2          # 累加 x1..x31 -> x1
    add x1, x1, x3
    add x1, x1, x4
    add x1, x1, x5
    add x1, x1, x6
    add x1, x1, x7
    add x1, x1, x8
    add x1, x1, x9
    add x1, x1, x10
    add x1, x1, x11
    add x1, x1, x12
    add x1, x1, x13
    add x1, x1, x14
    add x1, x1, x15
    add x1, x1, x16
    add x1, x1, x17
    add x1, x1, x18
    add x1, x1, x19
    add x1, x1, x20
    add x1, x1, x21
    add x1, x1, x22
    add x1, x1, x23
    add x1, x1, x24
    add x1, x1, x25
    add x1, x1, x26
    add x1, x1, x27
    add x1, x1, x28
    add x1, x1, x29
    add x1, x1, x30
    add x1, x1, x31
    addi x0, x0, 5          # 试图给 x0 写 5：硬连线零，写入无效
    andi a0, x1, 0xff       # 496 & 0xff = 240 = 0xF0
    li a7, 93               # Linux syscall: exit
    ecall
