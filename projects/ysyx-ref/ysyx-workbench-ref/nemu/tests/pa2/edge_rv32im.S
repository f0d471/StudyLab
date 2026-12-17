# Directed RV32IM ISA Boundary Verification Micro-Test
# Covers all 37 RV32I computational/load/store/branch/jump instructions + ebreak
# and all 8 M-extension instructions, including edge cases not hit by cpu-tests:
#   - x0 hardwired zero protection
#   - source/destination register overlap (including jalr rd == rs1 & LSB clear)
#   - signed/unsigned shift bounds (shamt 0/1/31 and rs2 >= 32 masking)
#   - load sign/zero extension and partial store adjacent-byte sentinels
#   - all 6 branches taken & not-taken with signed vs unsigned extremes
#   - mulh / mulhsu / mulhu 64-bit upper half (especially negative * 0xffffffff)
#   - div / divu / rem / remu divide-by-zero and INT32_MIN / -1 overflow

.option norvc
.section .text.entry, "ax"
.globl _start

.macro LOAD32 reg, val
  lui  \reg, %hi(\val)
  addi \reg, \reg, %lo(\val)
.endm

.macro CHECK_EQ reg, exp_val, err_code
  LOAD32 t6, \exp_val
  beq  \reg, t6, 99f
  li   a0, \err_code
  ebreak
99:
.endm

_start:
  # Initialize scratch data base in s0 = 0x80010000
  lui  s0, 0x80010

  # ---- 1. x0 hardwired zero ----
  addi x0, x0, 123
  lui  x0, 0x12345
  auipc x0, 0x1
  add  t0, x0, x0
  CHECK_EQ t0, 0, 1

  # ---- 2. LUI & AUIPC ----
  lui  t0, 0xdeadb
  CHECK_EQ t0, 0xdeadb000, 2
  auipc t1, 0
auipc_here:
  # auipc_here is PC of auipc + 4
  addi t2, t1, 4
  auipc t3, 0
  sub  t4, t3, t1
  # t3 is 2 instructions (8 bytes) after t1
  CHECK_EQ t4, 8, 3

  # ---- 3. ADDI / ADD / SUB + negative imm + rd==rs1 overlap ----
  addi t0, zero, -2048
  CHECK_EQ t0, 0xfffff800, 4
  addi t0, t0, 2047
  CHECK_EQ t0, 0xffffffff, 5
  add  t0, t0, t0
  CHECK_EQ t0, 0xfffffffe, 6
  sub  t0, t0, t0
  CHECK_EQ t0, 0, 7
  LOAD32 t1, 0x80000000
  addi t2, zero, 1
  sub  t3, t1, t2
  CHECK_EQ t3, 0x7fffffff, 8

  # ---- 4. SLTI / SLTIU / SLT / SLTU ----
  addi t0, zero, -1
  slti t1, t0, 0
  CHECK_EQ t1, 1, 9
  slti t1, t0, -2
  CHECK_EQ t1, 0, 10
  # sltiu sign-extends 12-bit imm (-1 -> 0xffffffff), then compares unsigned
  sltiu t1, zero, -1
  CHECK_EQ t1, 1, 11
  sltiu t1, t0, -1
  CHECK_EQ t1, 0, 12
  sltiu t1, t0, 1
  CHECK_EQ t1, 0, 13
  addi t2, zero, 1
  slt  t1, t0, t2
  CHECK_EQ t1, 1, 14
  sltu t1, t0, t2
  CHECK_EQ t1, 0, 15
  sltu t1, t2, t0
  CHECK_EQ t1, 1, 16

  # ---- 5. XORI / ORI / ANDI / XOR / OR / AND ----
  LOAD32 t0, 0xa5a55a5a
  xori t1, t0, -1
  CHECK_EQ t1, 0x5a5aa5a5, 17
  ori  t1, zero, -1
  CHECK_EQ t1, 0xffffffff, 18
  andi t1, t0, 0x0ff
  CHECK_EQ t1, 0x0000005a, 19
  LOAD32 t2, 0x0f0ff0f0
  xor  t3, t0, t2
  CHECK_EQ t3, 0xaaaaaaaa, 20
  or   t3, t0, t2
  CHECK_EQ t3, 0xafaffafa, 21
  and  t3, t0, t2
  CHECK_EQ t3, 0x05055050, 22

  # ---- 6. SLLI / SRLI / SRAI / SLL / SRL / SRA ----
  LOAD32 t0, 0x80000001
  slli t1, t0, 0
  CHECK_EQ t1, 0x80000001, 23
  slli t1, t0, 31
  CHECK_EQ t1, 0x80000000, 24
  srli t1, t0, 1
  CHECK_EQ t1, 0x40000000, 25
  srli t1, t0, 31
  CHECK_EQ t1, 0x00000001, 26
  srai t1, t0, 1
  CHECK_EQ t1, 0xc0000000, 27
  srai t1, t0, 31
  CHECK_EQ t1, 0xffffffff, 28
  # Register shift amount must mask to low 5 bits (32 -> 0, 33 -> 1, -1 -> 31)
  addi t2, zero, 32
  sll  t1, t0, t2
  CHECK_EQ t1, 0x80000001, 29
  srl  t1, t0, t2
  CHECK_EQ t1, 0x80000001, 30
  sra  t1, t0, t2
  CHECK_EQ t1, 0x80000001, 31
  addi t2, zero, 33
  sll  t1, t0, t2
  CHECK_EQ t1, 0x00000002, 32
  srl  t1, t0, t2
  CHECK_EQ t1, 0x40000000, 33
  sra  t1, t0, t2
  CHECK_EQ t1, 0xc0000000, 34
  addi t2, zero, -1
  sra  t1, t0, t2
  CHECK_EQ t1, 0xffffffff, 35

  # ---- 7. Loads & Stores (SW / SH / SB / LW / LH / LHU / LB / LBU) ----
  LOAD32 t0, 0xdeadbeef
  sw   t0, 0(s0)
  lw   t1, 0(s0)
  CHECK_EQ t1, 0xdeadbeef, 36
  lb   t1, 0(s0)
  CHECK_EQ t1, 0xffffffef, 37
  lbu  t1, 0(s0)
  CHECK_EQ t1, 0x000000ef, 38
  lh   t1, 0(s0)
  CHECK_EQ t1, 0xffffbeef, 39
  lhu  t1, 0(s0)
  CHECK_EQ t1, 0x0000beef, 40
  # Positive high bit check
  LOAD32 t0, 0x127f347e
  sw   t0, 4(s0)
  lb   t1, 4(s0)
  CHECK_EQ t1, 0x0000007e, 41
  lh   t1, 4(s0)
  CHECK_EQ t1, 0x0000347e, 42
  # Partial store sb & sh must preserve adjacent sentinel bytes
  LOAD32 t0, 0x11223344
  sw   t0, 8(s0)
  addi t1, zero, 0xaa
  sb   t1, 9(s0)
  lw   t2, 8(s0)
  CHECK_EQ t2, 0x1122aa44, 43
  LOAD32 t1, 0x55667788
  sh   t1, 10(s0)
  lw   t2, 8(s0)
  CHECK_EQ t2, 0x7788aa44, 44
  # Store with negative offset
  LOAD32 t0, 0xcafebabe
  sw   t0, -4(s0)
  lw   t1, -4(s0)
  CHECK_EQ t1, 0xcafebabe, 45

  # ---- 8. Branches (BEQ/BNE/BLT/BGE/BLTU/BGEU) taken & not-taken, fwd & bwd ----
  addi t0, zero, -1
  addi t1, zero, 1
  # BEQ not-taken then taken
  beq  t0, t1, fail_branch
  beq  t0, t0, 1f
  j    fail_branch
1:
  # BNE not-taken then taken
  bne  t0, t0, fail_branch
  bne  t0, t1, 1f
  j    fail_branch
1:
  # BLT (-1 < 1 signed) taken, (1 < -1 signed) not-taken
  blt  t1, t0, fail_branch
  blt  t0, t1, 1f
  j    fail_branch
1:
  # BGE (1 >= -1 signed, -1 >= -1) taken, (-1 >= 1) not-taken
  bge  t0, t1, fail_branch
  bge  t0, t0, 1f
  j    fail_branch
1:
  # BLTU (1 < 0xffffffff unsigned) taken, (0xffffffff < 1) not-taken
  bltu t0, t1, fail_branch
  bltu t1, t0, 1f
  j    fail_branch
1:
  # BGEU (0xffffffff >= 1 unsigned) taken, (1 >= 0xffffffff) not-taken
  bgeu t1, t0, fail_branch
  bgeu t0, t1, 1f
  j    fail_branch
1:
  # Backward branch loop (negative B-type offset): sum 1..5 = 15
  addi t2, zero, 5
  addi t3, zero, 0
bwd_loop:
  add  t3, t3, t2
  addi t2, t2, -1
  bne  t2, zero, bwd_loop
  CHECK_EQ t3, 15, 46

  # ---- 9. JAL & JALR (forward, backward, rd==rs1 overlap, LSB clear) ----
  jal  ra, sub_add7
  CHECK_EQ a0, 77, 47

  # JALR with rd == rs1 AND odd offset (+1) to verify LSB clearing (& ~1) and no rs1 clobber
  auipc t0, 0
  addi  t0, t0, 16   # points to jalr_target (4 instructions ahead from auipc)
  jalr  t0, 1(t0)    # target = (t0 + 1) & ~1 == jalr_target; t0 becomes snpc (jalr_ret)
jalr_ret:
  j     fail_jalr
jalr_target:
  # Verify t0 == jalr_ret == jalr_target - 4
  auipc t1, 0
  addi  t1, t1, -4
  beq   t0, t1, 1f
  li    a0, 48
  ebreak
1:
  # Test jalr with rd == x0
  auipc t0, 0
  addi  t0, t0, 16
  jalr  x0, 0(t0)
  j     fail_jalr
  CHECK_EQ x0, 0, 49

  # ---- 10. M-extension: MUL / MULH / MULHSU / MULHU ----
  LOAD32 t0, 0x12345678
  LOAD32 t1, 0x9abcdef0
  mul    t2, t0, t1
  CHECK_EQ t2, 0x242d2080, 50
  mulh   t2, t0, t1
  CHECK_EQ t2, 0xf8cc93d6, 51
  mulhu  t2, t0, t1
  CHECK_EQ t2, 0x0b00ea4e, 52

  # MULH signed extremes: (-2^31) * (-2^31) = +2^62 -> hi = 0x40000000, lo = 0
  LOAD32 t0, 0x80000000
  mul    t2, t0, t0
  CHECK_EQ t2, 0x00000000, 53
  mulh   t2, t0, t0
  CHECK_EQ t2, 0x40000000, 54
  # MULH (-2) * (3) = -6 -> hi = 0xffffffff, lo = 0xfffffffa
  addi   t0, zero, -2
  addi   t1, zero, 3
  mul    t2, t0, t1
  CHECK_EQ t2, 0xfffffffa, 55
  mulh   t2, t0, t1
  CHECK_EQ t2, 0xffffffff, 56

  # MULHSU critical trap: (-1 signed) * (0xffffffff unsigned) = -0xffffffff = 0xffffffff_00000001
  # If rs2 were mistakenly sign-extended to -1, product would be +1 (hi = 0) -> MUST CATCH!
  addi   t0, zero, -1
  addi   t1, zero, -1
  mulhsu t2, t0, t1
  CHECK_EQ t2, 0xffffffff, 57
  # MULHSU: (0x80000000 signed = -2^31) * (0xffffffff unsigned = 2^32 - 1)
  # = -2^63 + 2^31 = 0x80000000_80000000 -> hi = 0x80000000
  LOAD32 t0, 0x80000000
  addi   t1, zero, -1
  mulhsu t2, t0, t1
  CHECK_EQ t2, 0x80000000, 58
  # MULHSU: (0x7fffffff signed) * (0xffffffff unsigned)
  # = 0x7ffffffe_80000001 -> hi = 0x7ffffffe
  LOAD32 t0, 0x7fffffff
  mulhsu t2, t0, t1
  CHECK_EQ t2, 0x7ffffffe, 59
  # MULHU: 0xffffffff * 0xffffffff = 0xfffffffe_00000001 -> hi = 0xfffffffe
  addi   t0, zero, -1
  mulhu  t2, t0, t1
  CHECK_EQ t2, 0xfffffffe, 60

  # ---- 11. M-extension: DIV / DIVU / REM / REMU ----
  # Normal 4-quadrant signed division/remainder (truncate toward zero)
  addi   t0, zero, -7
  addi   t1, zero, 3
  div    t2, t0, t1
  CHECK_EQ t2, 0xfffffffe, 61   # -2
  rem    t2, t0, t1
  CHECK_EQ t2, 0xffffffff, 62   # -1
  addi   t0, zero, 7
  addi   t1, zero, -3
  div    t2, t0, t1
  CHECK_EQ t2, 0xfffffffe, 63   # -2
  rem    t2, t0, t1
  CHECK_EQ t2, 0x00000001, 64   # +1
  addi   t0, zero, -7
  addi   t1, zero, -3
  div    t2, t0, t1
  CHECK_EQ t2, 0x00000002, 65   # +2
  rem    t2, t0, t1
  CHECK_EQ t2, 0xffffffff, 66   # -1

  # Divide by zero (MUST NOT raise host SIGFPE!)
  addi   t0, zero, 42
  div    t2, t0, zero
  CHECK_EQ t2, 0xffffffff, 67   # -1
  divu   t2, t0, zero
  CHECK_EQ t2, 0xffffffff, 68   # 2^32 - 1
  rem    t2, t0, zero
  CHECK_EQ t2, 42, 69
  remu   t2, t0, zero
  CHECK_EQ t2, 42, 70
  addi   t0, zero, -7
  div    t2, t0, zero
  CHECK_EQ t2, 0xffffffff, 71
  rem    t2, t0, zero
  CHECK_EQ t2, 0xfffffff9, 72

  # Signed overflow: INT32_MIN / -1 == INT32_MIN, INT32_MIN % -1 == 0
  LOAD32 t0, 0x80000000
  addi   t1, zero, -1
  div    t2, t0, t1
  CHECK_EQ t2, 0x80000000, 73
  rem    t2, t0, t1
  CHECK_EQ t2, 0x00000000, 74

  # Unsigned division/remainder with high bit set
  LOAD32 t0, 0xffffffff
  LOAD32 t1, 0x80000000
  divu   t2, t0, t1
  CHECK_EQ t2, 1, 75
  remu   t2, t0, t1
  CHECK_EQ t2, 0x7fffffff, 76
  divu   t2, t1, t0
  CHECK_EQ t2, 0, 77
  remu   t2, t1, t0
  CHECK_EQ t2, 0x80000000, 78

  # All directed RV32IM edge checks passed!
  li   a0, 0
  ebreak

sub_add7:
  addi a0, zero, 70
  addi a0, a0, 7
  jalr zero, 0(ra)

fail_branch:
  li   a0, 91
  ebreak

fail_jalr:
  li   a0, 92
  ebreak
