/* preserve_probe.S -- 寄存器保存责任实测（psABI Table 1）：
 * t 系 caller-saved：callee 随便踩，caller 不能指望；s 系 callee-saved：
 * 好callee 保存恢复（s0 保持），坏callee 不保存（s0 被踩，对照）。
 * 退出码：全对 0；t0 未被踩=1；好callee 后 s0 错=2；坏callee 后 s0 未被踩=3。 */
    .section .text
    .globl _start
_start:
    li t0, 0x1111
    call destroy_t0         # 这个函数故意把 t0 写成 0x2222
    li t1, 0x2222
    beq t0, t1, 1f
    li a0, 1                # t0 居然没被踩：不符合 caller-saved 口径
    j fin
1:
    li s0, 0x3333
    call bad_touch_s0       # 坏callee：改 s0 不保存恢复
    li t1, 0x4444
    beq s0, t1, 2f          # s0 被坏callee 踩成 0x4444：符合 caller 不能指望 s0 的预期
    li a0, 3                # 坏callee 后 s0 居然没被踩：不符合被踩预期
    j fin
2:
    li s0, 0x5555
    call good_save_s0       # 好callee：改 s0 前保存、返回前恢复
    li t1, 0x5555
    beq s0, t1, 3f
    li a0, 2                # 好callee 后 s0 却变了：保存恢复没做对
    j fin
3:
    li a0, 0                # 三项全对
fin:
    li a7, 93
    ecall

destroy_t0:
    li t0, 0x2222
    ret

bad_touch_s0:
    li s0, 0x4444           # 故意不保存恢复（坏例子，对照用）
    ret

good_save_s0:
    addi sp, sp, -16
    sw s0, 12(sp)           # 保存 s0
    li s0, 0x6666           # 随便用
    lw s0, 12(sp)           # 返回前恢复
    addi sp, sp, 16
    ret
