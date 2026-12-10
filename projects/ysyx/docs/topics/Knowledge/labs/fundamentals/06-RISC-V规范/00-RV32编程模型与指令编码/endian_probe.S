/* endian_probe.S -- 字节序探针：sw 0x12345678 后按小端读回 lb=0x78、lhu=0x5678；
 * 指令本身也是 16 位小端 parcel：lhu 读 _start 首条指令得低 parcel。
 * 结果经 write(2) 打一行（puthex4 子程序转 hex），退出码 0。 */
    .section .text
    .globl _start
_start:
    addi sp, sp, -16
    li x5, 0x12345678
    sw x5, 0(sp)
    lb x6, 0(sp)            # 0x78：小端最低字节在最低地址
    lhu x7, 0(sp)           # 0x5678
    la x9, _start
    lhu x18, 0(x9)          # _start 首条指令低 16 位 parcel（首条是 addi sp,sp,-16 = 0x0101_13? 见 dump）
    la x11, msg             # 打 "E="
    li x12, 2
    li a0, 1                # fd=1
    li a7, 64               # write
    mv a1, x11
    mv a2, x12
    ecall
    mv a1, x6               # 打低字节 78
    call puthex4
    mv a1, x7               # 打 5678
    call puthex4
    mv a1, x18              # 打 parcel（存 s2 防 a0 系被 write 的 fd 覆盖）
    call puthex4
    la x11, nl
    li a0, 1
    li x12, 1
    li a7, 64
    mv a1, x11
    mv a2, x12
    ecall
    li a0, 0
    li a7, 93
    ecall

# puthex4: 打印 a1 低 16 位的 4 个 hex 字符。
# 暂存全用 callee-saved 的 s 系寄存器：write 的返回值覆盖 a0，其余 a 系寄存器
# 虽在本沙箱实测保持，EEI 并不承诺保留，防御性写法放 s 系并自行保存。
puthex4:
    addi sp, sp, -32
    sw x1, 4(sp)
    sw x9, 8(sp)            # s1
    sw x18, 12(sp)          # s2
    sw x19, 16(sp)          # s3
    mv x9, a1
    la x18, hexdig
    li x19, 12
1:  srl a2, x9, x19         # 取当前 4 位
    andi a2, a2, 0xf
    add a2, a2, x18
    lb a3, 0(a2)
    sb a3, 0(sp)            # 字符落栈，write 传地址
    li a0, 1
    mv a1, sp
    li a2, 1
    li a7, 64
    ecall
    addi x19, x19, -4
    bge x19, x0, 1b
    lw x1, 4(sp)
    lw x9, 8(sp)
    lw x18, 12(sp)
    lw x19, 16(sp)
    addi sp, sp, 32
    ret

    .section .rodata
msg:    .ascii "E="
nl:     .ascii "\n"
hexdig: .ascii "0123456789abcdef"
