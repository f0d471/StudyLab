/* enc_probe.S -- 六格式编码探针：汇编区（合法助记符）与手织区（.word 机器码）各来一份，
 * qemu -d in_asm 读回证明手织解码成预期指令；执行路径把手织结果累进退出码。
 * 退出码 = 10(x5+x5) + 42(手织 addi x11) + 10(手织 add x12) + 0x12345 = 74627，低 8 位 131。
 * 教学点：第一版手织把 rd 字段算错位，addi 写成了覆盖 x5——qemu in_asm 一眼定位。
 * 末尾 exit 之后的"死区"手织 S/B/J 型，专供反汇编读名，不执行。 */
    .section .text
    .globl _start
_start:
    addi x5, x0, 5          # I 型（汇编版）：x5 = 5
    .word 0x02a00593        # I 型（手织）：addi x11, x0, 42 -> x11 = 42
    addi x11, x0, 42        # I 型（汇编对照）：与手织同字节，objdump 计数判据
    add x6, x5, x5          # R 型（汇编版）：x6 = 10
    .word 0x00528633        # R 型（手织）：add x12, x5, x5 -> x12 = 10
    lui x7, 0x12345         # U 型（汇编版）：x7 = 0x12345000
    .word 0x123453b7        # U 型（手织）：lui x14, 0x12345（不影响退出码）
    add x6, x6, x11         # x6 = 10 + 42 = 52
    add x6, x6, x12         # x6 = 62
    srli x7, x7, 12         # x7 = 0x12345
    add x6, x6, x7          # x6 = 62 + 74565 = 74627
    andi a0, x6, 0xff       # 0x12383 & 0xff = 131
    li a7, 93               # exit
    ecall
after_exit:
    # ---- 死区：S/B/J 型手织，只给反汇编读，永不执行 ----
    .word 0x0062a423        # S 型手织：sw x6, 8(x5)
    .word 0x00000463        # B 型手织：beq x0, x0, 8
    .word 0x008000ef        # J 型手织：jal x1, 16
