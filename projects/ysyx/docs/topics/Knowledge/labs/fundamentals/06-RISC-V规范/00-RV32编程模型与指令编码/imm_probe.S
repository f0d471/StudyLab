/* imm_probe.S -- B/J 立即数拼接行为探针：负偏移循环三次（blt 回跳）、jal 正偏移并存返回
 * 地址到 x1（ra）、陷阱指令不执行。退出码 = 3 表示拼接全部正确。 */
    .section .text
    .globl _start
_start:
    li x10, 0               # 循环计数
    li x11, 3
loop:
    addi x10, x10, 1
    blt x10, x11, loop      # B 型负偏移：往回跳到 loop
    jal x1, forward         # J 型正偏移：跳过陷阱，把返回地址写进 x1（ra）
    li x29, 99              # 陷阱：拼接错误才会执行到
    j bad
forward:
    bnez x29, bad           # x29 被写 99 说明踩了陷阱
    li a0, 3                # 期望退出码 3
    li a7, 93
    ecall
bad:
    li a0, 99               # 陷阱退出码
    li a7, 93
    ecall
