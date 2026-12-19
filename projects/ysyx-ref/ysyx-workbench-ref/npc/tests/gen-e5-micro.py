#!/usr/bin/env python3
"""Generate independent E5 minirv microprogram binaries from raw RV32 encodings."""

import struct
import sys
from pathlib import Path


def enc_r(funct7, rs2, rs1, funct3, rd, opcode):
    return ((funct7 & 0x7f) << 25) | ((rs2 & 0x1f) << 20) | ((rs1 & 0x1f) << 15) | \
           ((funct3 & 0x7) << 12) | ((rd & 0x1f) << 7) | (opcode & 0x7f)


def enc_i(imm, rs1, funct3, rd, opcode):
    return ((imm & 0xfff) << 20) | ((rs1 & 0x1f) << 15) | ((funct3 & 0x7) << 12) | \
           ((rd & 0x1f) << 7) | (opcode & 0x7f)


def enc_s(imm, rs2, rs1, funct3, opcode):
    im = imm & 0xfff
    return (((im >> 5) & 0x7f) << 25) | ((rs2 & 0x1f) << 20) | ((rs1 & 0x1f) << 15) | \
           ((funct3 & 0x7) << 12) | ((im & 0x1f) << 7) | (opcode & 0x7f)


def enc_u(imm20, rd, opcode):
    return ((imm20 & 0xfffff) << 12) | ((rd & 0x1f) << 7) | (opcode & 0x7f)


def ADD(rd, rs1, rs2):   return enc_r(0x00, rs2, rs1, 0, rd, 0x33)
def SUB(rd, rs1, rs2):   return enc_r(0x20, rs2, rs1, 0, rd, 0x33)
def MUL(rd, rs1, rs2):   return enc_r(0x01, rs2, rs1, 0, rd, 0x33)
def ADDI(rd, rs1, imm):  return enc_i(imm, rs1, 0, rd, 0x13)
def LUI(rd, imm20):      return enc_u(imm20, rd, 0x37)
def JALR(rd, rs1, imm):  return enc_i(imm, rs1, 0, rd, 0x67)
def LW(rd, rs1, imm):    return enc_i(imm, rs1, 2, rd, 0x03)
def LBU(rd, rs1, imm):   return enc_i(imm, rs1, 4, rd, 0x03)
def SB(rs2, rs1, imm):   return enc_s(imm, rs2, rs1, 0, 0x23)
def SW(rs2, rs1, imm):   return enc_s(imm, rs2, rs1, 2, 0x23)
EBREAK = 0x00100073

X0, RA, SP, T0, T1, T2, A0, A1, A2, A3, A4, A5 = 0, 1, 2, 5, 6, 7, 10, 11, 12, 13, 14, 15


def write_words(path: Path, words):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as f:
        for w in words:
            f.write(struct.pack("<I", w & 0xffffffff))


def fail_unless_eq(fail_addr, reg_got, reg_exp, code):
    # Minimal self-check without branches (uses minirv only):
    # caller checks in testbench or via exact sequence storing results to memory.
    return []


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("build/e5-micro")
    out.mkdir(parents=True, exist_ok=True)

    # 1. Exact E5 lecture program: a0=20 -> call fun -> a0=30 -> halt self-loop at 0xc
    write_words(out / "e5_lecture_loop.bin", [
        ADDI(A0, X0, 20),   # 0x00: 01400513
        JALR(RA, X0, 16),   # 0x04: 010000e7
        JALR(RA, X0, 12),   # 0x08: 00c000e7
        JALR(X0, X0, 12),   # 0x0c: 00c00067 (self-loop)
        ADDI(A0, A0, 10),   # 0x10: 00a50513
        JALR(X0, RA, 0),    # 0x14: 00008067
    ])

    # 2. Same lecture program with ebreak at 0xc (a0=30 -> BAD_TRAP code=30)
    write_words(out / "e5_lecture_ebreak.bin", [
        ADDI(A0, X0, 20),
        JALR(RA, X0, 16),
        JALR(RA, X0, 12),
        EBREAK,
        ADDI(A0, A0, 10),
        JALR(X0, RA, 0),
    ])

    # 3. Comprehensive 8-instruction test storing checkpoint words at 0x1000..0x103f
    #    and ending with GOOD TRAP (a0 = 0).
    base_data = 0x1000
    prog = [
        LUI(SP, base_data >> 12),         # sp = 0x1000
        # x0 hardwired zero + negative/positive addi (-2048, +2047)
        ADDI(X0, X0, 123),                # ignored
        ADDI(T0, X0, -2048),              # t0 = 0xfffff800
        SW(T0, SP, 0x00),
        ADDI(T0, T0, 2047),               # rd==rs1: t0 = 0xffffffff
        SW(T0, SP, 0x04),
        # ADD wraparound: 0xffffffff + 1 = 0
        ADDI(T1, X0, 1),
        ADD(T2, T0, T1),
        SW(T2, SP, 0x08),
        # LUI + ADDI build 0x12345678 and test LBU lanes
        LUI(A1, 0x12345),                 # a1 = 0x12345000
        ADDI(A1, A1, 0x678),              # a1 = 0x12345678 (note imm[4]=1 -> rs2 bit0=1!)
        SW(A1, SP, 0x10),
        LBU(A2, SP, 0x10),                # 0x78
        LBU(A3, SP, 0x11),                # 0x56
        LBU(A4, SP, 0x12),                # 0x34
        LBU(A5, SP, 0x13),                # 0x12
        SW(A2, SP, 0x14),
        SW(A3, SP, 0x18),
        SW(A4, SP, 0x1c),
        SW(A5, SP, 0x20),
        # SB all 4 lanes -> 0x90abcdef
        ADDI(T0, X0, 0xef),
        ADDI(T1, X0, 0xcd),
        ADDI(T2, X0, 0xab),
        ADDI(A2, X0, 0x90),
        SB(T0, SP, 0x10),
        SB(T1, SP, 0x11),
        SB(T2, SP, 0x12),
        SB(A2, SP, 0x13),
        LW(A3, SP, 0x10),                 # expect 0x90abcdef
        SW(A3, SP, 0x24),
        # Spec 0x807F2211 LBU A+3 -> 0x80, SB A+1 0xab -> 0x807fab11
        LUI(T0, 0x807f2),
        ADDI(T0, T0, 0x211),              # 0x807f2211
        SW(T0, SP, 0x30),
        LBU(T1, SP, 0x33),                # 0x80
        SW(T1, SP, 0x34),
        ADDI(T2, X0, 0xab),
        SB(T2, SP, 0x31),
        LW(T1, SP, 0x30),                 # 0x807fab11
        SW(T1, SP, 0x38),
        # Consecutive identical stores (V07): must count as 2 writes
        SW(A3, SP, 0x3c),
        SW(A3, SP, 0x3c),
        # JALR LSB clear & rd == rs1
        ADDI(RA, X0, 0),
        ADDI(A0, X0, 0),                  # GOOD code = 0
        # Compute PC of target below: keep it simple with absolute imm
    ]
    jalr_pc = len(prog) * 4
    target_pc = jalr_pc + 12
    prog.extend([
        ADDI(A1, X0, target_pc | 1),      # odd target! LSB must be cleared
        JALR(A1, A1, 0),                  # rd == rs1: jumps to target_pc, A1 <- jalr_pc + 8
        EBREAK,                           # unreachable trap if JALR fails
        SW(A1, SP, 0x28),                 # expect jalr_pc + 8
        # Store x0 readback
        SW(X0, SP, 0x2c),                 # expect 0
        EBREAK,                           # GOOD TRAP (a0=0)
    ])
    write_words(out / "e5_all8_good.bin", prog)

    # 4. BAD TRAP (code = 7) and code = 256 (must NOT truncate to exit 0!)
    write_words(out / "e5_bad_trap.bin", [ADDI(A0, X0, 7), EBREAK])
    write_words(out / "e5_bad_trap_256.bin", [ADDI(A0, X0, 256), EBREAK])

    # 5. Legal imm[4]=1 (rs2 bit0=1) in ADDI / SW / LW
    write_words(out / "e5_imm_bit4.bin", [
        ADDI(A1, X0, 0x010),  # imm=16 -> bit4=1
        ADDI(A2, X0, -16),    # negative imm with bit4=1
        ADD(A0, A1, A2),      # 0
        EBREAK,
    ])

    # 6. Illegal encodings (cause=2): MUL, SUB, real x16 rd, real x16 rs1
    write_words(out / "e5_illegal_mul.bin", [MUL(A0, A1, A2), EBREAK])
    write_words(out / "e5_illegal_sub.bin", [SUB(A0, A1, A2), EBREAK])
    write_words(out / "e5_illegal_rd16.bin", [ADDI(16, X0, 1), EBREAK])
    write_words(out / "e5_illegal_rs1_16.bin", [ADDI(A0, 16, 1), EBREAK])
    write_words(out / "e5_illegal_rs2_16.bin", [ADD(A0, X0, 16), EBREAK])

    # 7. Data misalign (cause=4)
    write_words(out / "e5_misalign_lw.bin", [LW(A0, X0, 1), EBREAK])
    write_words(out / "e5_misalign_sw.bin", [SW(A0, X0, 2), EBREAK])

    # 8. Target misalign (cause=3) -- verify ra NOT modified
    write_words(out / "e5_misalign_jalr.bin", [
        ADDI(RA, X0, 0x55),
        ADDI(A1, X0, 0x22),  # 2-byte aligned, NOT 4-byte aligned
        JALR(RA, A1, 0),
        EBREAK,
    ])

    # 9. OOB load to x0 (cause=5) -- verify rd=x0 load still faults
    write_words(out / "e5_oob_load_x0.bin", [
        LUI(A1, 0x20000),
        LW(X0, A1, 0),
        EBREAK,
    ])

    # 10. OOB store (cause=6)
    write_words(out / "e5_oob_store.bin", [
        LUI(A1, 0x20000),
        SW(X0, A1, 0),
        EBREAK,
    ])

    # 11. Spec Commit v1 exact vector: PC=0x100, x1=0x201, jalr x1, 0(x1)
    spec_words = [ADDI(X0, X0, 0)] * (0x100 // 4)
    spec_words[0] = ADDI(RA, X0, 0x201)
    spec_words[1] = JALR(A2, X0, 0x100)  # jump to 0x100
    spec_words.extend([
        JALR(RA, RA, 0),     # 0x100: expect next_pc=0x200, rd_data=0x104
    ])
    while len(spec_words) < (0x200 // 4):
        spec_words.append(ADDI(X0, X0, 0))
    spec_words.extend([
        ADDI(A0, RA, -0x104), # 0x200: 0 if RA==0x104 else non-zero
        EBREAK,
    ])
    write_words(out / "e5_jalr_spec.bin", spec_words)

    print(f"Generated E5 microprograms in {out}")


if __name__ == "__main__":
    main()
