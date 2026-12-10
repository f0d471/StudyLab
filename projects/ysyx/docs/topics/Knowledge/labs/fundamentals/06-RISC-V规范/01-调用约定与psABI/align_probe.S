/* align_probe.S -- 栈对齐实测（psABI：sp 按 16 字节对齐）：
 * callee 入口断言 sp 低 4 位为 0；主调方压栈后仍对齐。
 * 退出码 0 = 两处断言都通过；7 = callee 入口不对齐；9 = 压栈后不对齐。 */
    .section .text
    .globl _start
_start:
    # 入口处 sp 由 qemu/启动例程按 ABI 对齐
    andi t0, sp, 15
    bnez t0, bad_align
    addi sp, sp, -16        # 按 ABI 压栈（16 的倍数）
    andi t0, sp, 15
    bnez t0, bad_unaligned
    call check_entry        # callee 入口断言
    addi sp, sp, 16
    li a0, 0
    li a7, 93
    ecall
bad_align:
    li a0, 7
    li a7, 93
    ecall
bad_unaligned:
    li a0, 9
    li a7, 93
    ecall

check_entry:
    andi t0, sp, 15
    bnez t0, 1f
    ret
1:  li a0, 7                # callee 入口不对齐：错码
    li a7, 93
    ecall
