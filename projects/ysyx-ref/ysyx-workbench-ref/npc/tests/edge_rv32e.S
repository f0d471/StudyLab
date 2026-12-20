# D8 Pure RV32E (x0..x15 only) Exhaustive Boundary & Coverage Microprogram
# Covers all 37 regular RV32E ops + FENCE + HINTs + EBREAK + all 6 branches in both directions
# + exact NPC-微架构与接口规范 §3 0x807f2211 lane table + neighbor sentinels + V02 imm bit4 legal.
.option norvc
.section .text.start
.globl _start
_start:
  # Helper macro: fail with distinct code in a0
  .macro FAIL code
    li a0, \code
    ebreak
  .endm

  # Base scratch RAM well above code at 0x80010000
  lui  s0, 0x80010
  # Initialize neighbor sentinels at A-4 and A+4 around A = s0 + 4
  li   t0, 0xdeadbeef
  sw   t0, 0(s0)
  li   t1, 0xcafebabe
  sw   t1, 8(s0)

  # --- U-type: LUI (bit31=1), AUIPC ---
  lui  t0, 0x80001
  li   t1, 0x80001000
  bne  t0, t1, fail_1

  auipc t0, 0
  la    t1, . - 4
  bne   t0, t1, fail_2

  # --- HINTs (write x0 must remain legal and leave x0 == 0) ---
  addi zero, t0, 123
  slli zero, t0, 3
  lui  zero, 0x12345
  bne  zero, zero, fail_3

  # --- V02 Legal case: I-type imm bit4 = 1 (bit24 of inst = 1, sits in rs2Raw[4]) ---
  addi a5, zero, 0x10
  addi a5, a5, 0x110    # imm[4]=1 -> bit24=1! Must NOT be rejected as x16
  li   t1, 0x120
  bne  a5, t1, fail_4

  # --- I-type ALU (9 ops) ---
  addi t0, zero, -2048
  addi t1, t0, 2047     # -1
  li   t2, -1
  bne  t1, t2, fail_5

  slti t0, t1, 0        # -1 <s 0 -> 1
  li   t2, 1
  bne  t0, t2, fail_6
  slti t0, t1, -2       # -1 <s -2 -> 0
  bne  t0, zero, fail_7

  sltiu t0, t1, -1      # 0xffffffff <u 0xffffffff -> 0
  bne   t0, zero, fail_8
  sltiu t0, zero, -1    # 0 <u 0xffffffff (sign-ext -1!) -> 1
  li    t2, 1
  bne   t0, t2, fail_9

  li   t0, 0x0f0f0f0f
  xori t1, t0, -1
  li   t2, 0xf0f0f0f0
  bne  t1, t2, fail_10

  ori  t1, t0, 0x0f0
  li   t2, 0x0f0f0fff
  bne  t1, t2, fail_11

  andi t1, t0, 0x0ff
  li   t2, 0x0000000f
  bne  t1, t2, fail_12

  li   t0, 0x80000001
  slli t1, t0, 0
  bne  t1, t0, fail_13
  slli t1, t0, 1
  li   t2, 0x00000002
  bne  t1, t2, fail_14
  slli t1, t0, 31
  li   t2, 0x80000000
  bne  t1, t2, fail_15

  srli t1, t0, 1
  li   t2, 0x40000000
  bne  t1, t2, fail_16
  srli t1, t0, 31
  li   t2, 1
  bne  t1, t2, fail_17

  srai t1, t0, 1
  li   t2, 0xc0000000
  bne  t1, t2, fail_18
  srai t1, t0, 31
  li   t2, 0xffffffff
  bne  t1, t2, fail_19

  # --- R-type ALU (10 ops) incl. shift amounts 32/63 & rd==rs1==rs2 ---
  li   t0, 0x7fffffff
  li   t1, 1
  add  t2, t0, t1       # 0x80000000
  li   a1, 0x80000000
  bne  t2, a1, fail_20
  sub  a2, t2, t1       # 0x7fffffff
  bne  a2, t0, fail_21
  add  t1, t1, t1       # rd==rs1==rs2 -> 2
  li   a2, 2
  bne  t1, a2, fail_22

  li   t0, 0x80000001
  li   t1, 32           # masked to 0
  sll  t2, t0, t1
  bne  t2, t0, fail_23
  li   t1, 63           # masked to 31
  srl  t2, t0, t1
  li   a2, 1
  bne  t2, a2, fail_24
  sra  t2, t0, t1
  li   a2, 0xffffffff
  bne  t2, a2, fail_25

  li   t0, 0x80000000
  li   t1, 0x7fffffff
  slt  t2, t0, t1       # -2^31 <s 2^31-1 -> 1
  li   a2, 1
  bne  t2, a2, fail_26
  sltu t2, t0, t1       # 0x80000000 <u 0x7fffffff -> 0
  bne  t2, zero, fail_27

  li   t0, 0x55aa33cc
  li   t1, 0x0f0f0f0f
  xor  t2, t0, t1
  li   a2, 0x5aa53cc3
  bne  t2, a2, fail_28
  or   t2, t0, t1
  li   a2, 0x5faf3fcf
  bne  t2, a2, fail_29
  and  t2, t0, t1
  li   a2, 0x050a030c
  bne  t2, a2, fail_30

  # --- All 6 branches: BOTH taken AND not-taken ---
  li   t0, 0x80000000
  li   t1, 0x7fffffff
  # beq
  beq  t0, t0, 1f
  FAIL 31
1:
  beq  t0, t1, fail_32
  # bne
  bne  t0, t1, 2f
  FAIL 33
2:
  bne  t0, t0, fail_34
  # blt
  blt  t0, t1, 3f
  FAIL 35
3:
  blt  t1, t0, fail_36
  # bge
  bge  t1, t0, 4f
  FAIL 37
4:
  bge  t0, t1, fail_38
  # bltu
  bltu t1, t0, 5f
  FAIL 39
5:
  bltu t0, t1, fail_40
  # bgeu
  bgeu t0, t1, 6f
  FAIL 41
6:
  bgeu t1, t0, fail_42

  # --- Backward loop & JAL/JALR (odd target bit0 cleared, rd==rs1) ---
  li   t0, 3
loop_back:
  addi t0, t0, -1
  bne  t0, zero, loop_back

  jal  ra, sub_fn
  li   t1, 0x5a
  bne  a0, t1, fail_43

  # JALR with odd source address and rd == rs1
  la   t0, jalr_tgt
  addi t0, t0, 1        # odd target!
  jalr t0, 0(t0)
jalr_ret:
  FAIL 44
jalr_tgt:
  la   t1, jalr_ret
  bne  t0, t1, fail_45

  # --- LSU §3 exact spec table on 0x807f2211 at A = s0 + 4 ---
  li   t0, 0x807f2211
  sw   t0, 4(s0)
  fence
  lw   zero, 4(s0)      # load to x0 must execute cleanly & keep x0 == 0
  bne  zero, zero, fail_46

  # LBU / LB A+3
  lbu  t1, 7(s0)
  li   t2, 0x00000080
  bne  t1, t2, fail_47
  lb   t1, 7(s0)
  li   t2, 0xffffff80
  bne  t1, t2, fail_48
  # Also check A+0..A+2 byte reads
  lbu  t1, 4(s0)
  li   t2, 0x11
  bne  t1, t2, fail_49
  lbu  t1, 5(s0)
  li   t2, 0x22
  bne  t1, t2, fail_50
  lbu  t1, 6(s0)
  li   t2, 0x7f
  bne  t1, t2, fail_51

  # LH / LHU A+2 and A+0
  lh   t1, 6(s0)
  li   t2, 0xffff807f
  bne  t1, t2, fail_52
  lhu  t1, 6(s0)
  li   t2, 0x0000807f
  bne  t1, t2, fail_53
  lh   t1, 4(s0)
  li   t2, 0x00002211
  bne  t1, t2, fail_54

  # SB A+1 with 0x123456ab -> 0x807fab11
  li   t2, 0x123456ab
  sb   t2, 5(s0)
  lw   t1, 4(s0)
  li   a1, 0x807fab11
  bne  t1, a1, fail_55

  # Restore 0x807f2211; SH A+2 with 0x123456ab -> 0x56ab2211
  sw   t0, 4(s0)
  sh   t2, 6(s0)
  lw   t1, 4(s0)
  li   a1, 0x56ab2211
  bne  t1, a1, fail_56

  # Verify neighbor sentinels at A-4 (0(s0)) and A+4 (8(s0)) untouched!
  lw   t1, 0(s0)
  li   a1, 0xdeadbeef
  bne  t1, a1, fail_57
  lw   t1, 8(s0)
  li   a1, 0xcafebabe
  bne  t1, a1, fail_58

  # All checks passed
  li   a0, 0
  ebreak

sub_fn:
  li   a0, 0x5a
  jalr zero, 0(ra)

fail_1:  FAIL 1
fail_2:  FAIL 2
fail_3:  FAIL 3
fail_4:  FAIL 4
fail_5:  FAIL 5
fail_6:  FAIL 6
fail_7:  FAIL 7
fail_8:  FAIL 8
fail_9:  FAIL 9
fail_10: FAIL 10
fail_11: FAIL 11
fail_12: FAIL 12
fail_13: FAIL 13
fail_14: FAIL 14
fail_15: FAIL 15
fail_16: FAIL 16
fail_17: FAIL 17
fail_18: FAIL 18
fail_19: FAIL 19
fail_20: FAIL 20
fail_21: FAIL 21
fail_22: FAIL 22
fail_23: FAIL 23
fail_24: FAIL 24
fail_25: FAIL 25
fail_26: FAIL 26
fail_27: FAIL 27
fail_28: FAIL 28
fail_29: FAIL 29
fail_30: FAIL 30
fail_32: FAIL 32
fail_34: FAIL 34
fail_36: FAIL 36
fail_38: FAIL 38
fail_40: FAIL 40
fail_42: FAIL 42
fail_43: FAIL 43
fail_45: FAIL 45
fail_46: FAIL 46
fail_47: FAIL 47
fail_48: FAIL 48
fail_49: FAIL 49
fail_50: FAIL 50
fail_51: FAIL 51
fail_52: FAIL 52
fail_53: FAIL 53
fail_54: FAIL 54
fail_55: FAIL 55
fail_56: FAIL 56
fail_57: FAIL 57
fail_58: FAIL 58
