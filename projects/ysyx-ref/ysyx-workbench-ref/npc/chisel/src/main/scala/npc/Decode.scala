package npc

import chisel3._
import chisel3.util._

final case class InsnSpec(
  name: String,
  pat: String,
  immFmt: UInt,
  usesRs1: Boolean,
  usesRs2: Boolean,
  writesRd: Boolean,
  srcASel: UInt,
  srcBSel: UInt,
  aluOp: UInt,
  branchOp: UInt = BranchOp.none,
  isJal: Boolean = false,
  isJalr: Boolean = false,
  memOp: UInt = MemOp.none,
  memSize: UInt = 0.U(2.W),
  memUnsigned: Boolean = false,
  wbSel: UInt = WbSel.alu,
  isEbreak: Boolean = false,
  isEcall: Boolean = false
) {
  val bitPat: BitPat = BitPat(pat)
}

object DecodeTable {
  private val minirvEntries: Seq[InsnSpec] = Seq(
    InsnSpec("lui",    "b?????????????????????????0110111", ImmFmt.u, false, false, true,  SrcASel.zero, SrcBSel.imm, AluOp.ADD),
    InsnSpec("jalr",   "b?????????????????000?????1100111", ImmFmt.i, true,  false, true,  SrcASel.rs1,  SrcBSel.imm, AluOp.ADD, isJalr = true, wbSel = WbSel.snpc),
    InsnSpec("lw",     "b?????????????????010?????0000011", ImmFmt.i, true,  false, true,  SrcASel.rs1,  SrcBSel.imm, AluOp.ADD, memOp = MemOp.load, memSize = 2.U, wbSel = WbSel.mem),
    InsnSpec("lbu",    "b?????????????????100?????0000011", ImmFmt.i, true,  false, true,  SrcASel.rs1,  SrcBSel.imm, AluOp.ADD, memOp = MemOp.load, memSize = 0.U, memUnsigned = true, wbSel = WbSel.mem),
    InsnSpec("sb",     "b?????????????????000?????0100011", ImmFmt.s, true,  true,  false, SrcASel.rs1,  SrcBSel.imm, AluOp.ADD, memOp = MemOp.store, memSize = 0.U),
    InsnSpec("sw",     "b?????????????????010?????0100011", ImmFmt.s, true,  true,  false, SrcASel.rs1,  SrcBSel.imm, AluOp.ADD, memOp = MemOp.store, memSize = 2.U),
    InsnSpec("addi",   "b?????????????????000?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1,  SrcBSel.imm, AluOp.ADD),
    InsnSpec("add",    "b0000000??????????000?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1,  SrcBSel.rs2, AluOp.ADD),
    InsnSpec("ebreak", "b00000000000100000000000001110011", ImmFmt.none, false, false, false, SrcASel.zero, SrcBSel.imm, AluOp.ADD, isEbreak = true)
  )

  private val rv32eExtraEntries: Seq[InsnSpec] = Seq(
    InsnSpec("auipc",  "b?????????????????????????0010111", ImmFmt.u, false, false, true,  SrcASel.pc,  SrcBSel.imm, AluOp.ADD),
    InsnSpec("jal",    "b?????????????????????????1101111", ImmFmt.j, false, false, true,  SrcASel.pc,  SrcBSel.imm, AluOp.ADD, isJal = true, wbSel = WbSel.snpc),

    InsnSpec("beq",    "b?????????????????000?????1100011", ImmFmt.b, true,  true,  false, SrcASel.pc,  SrcBSel.imm, AluOp.ADD, branchOp = BranchOp.eq),
    InsnSpec("bne",    "b?????????????????001?????1100011", ImmFmt.b, true,  true,  false, SrcASel.pc,  SrcBSel.imm, AluOp.ADD, branchOp = BranchOp.ne),
    InsnSpec("blt",    "b?????????????????100?????1100011", ImmFmt.b, true,  true,  false, SrcASel.pc,  SrcBSel.imm, AluOp.ADD, branchOp = BranchOp.lt),
    InsnSpec("bge",    "b?????????????????101?????1100011", ImmFmt.b, true,  true,  false, SrcASel.pc,  SrcBSel.imm, AluOp.ADD, branchOp = BranchOp.ge),
    InsnSpec("bltu",   "b?????????????????110?????1100011", ImmFmt.b, true,  true,  false, SrcASel.pc,  SrcBSel.imm, AluOp.ADD, branchOp = BranchOp.ltu),
    InsnSpec("bgeu",   "b?????????????????111?????1100011", ImmFmt.b, true,  true,  false, SrcASel.pc,  SrcBSel.imm, AluOp.ADD, branchOp = BranchOp.geu),

    InsnSpec("lb",     "b?????????????????000?????0000011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.ADD, memOp = MemOp.load, memSize = 0.U, wbSel = WbSel.mem),
    InsnSpec("lh",     "b?????????????????001?????0000011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.ADD, memOp = MemOp.load, memSize = 1.U, wbSel = WbSel.mem),
    InsnSpec("lhu",    "b?????????????????101?????0000011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.ADD, memOp = MemOp.load, memSize = 1.U, memUnsigned = true, wbSel = WbSel.mem),
    InsnSpec("sh",     "b?????????????????001?????0100011", ImmFmt.s, true,  true,  false, SrcASel.rs1, SrcBSel.imm, AluOp.ADD, memOp = MemOp.store, memSize = 1.U),

    InsnSpec("slti",   "b?????????????????010?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.SLT),
    InsnSpec("sltiu",  "b?????????????????011?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.SLTU),
    InsnSpec("xori",   "b?????????????????100?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.XOR),
    InsnSpec("ori",    "b?????????????????110?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.OR),
    InsnSpec("andi",   "b?????????????????111?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.AND),
    InsnSpec("slli",   "b0000000??????????001?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.SLL),
    InsnSpec("srli",   "b0000000??????????101?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.SRL),
    InsnSpec("srai",   "b0100000??????????101?????0010011", ImmFmt.i, true,  false, true,  SrcASel.rs1, SrcBSel.imm, AluOp.SRA),

    InsnSpec("sub",    "b0100000??????????000?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.SUB),
    InsnSpec("sll",    "b0000000??????????001?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.SLL),
    InsnSpec("slt",    "b0000000??????????010?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.SLT),
    InsnSpec("sltu",   "b0000000??????????011?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.SLTU),
    InsnSpec("xor",    "b0000000??????????100?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.XOR),
    InsnSpec("srl",    "b0000000??????????101?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.SRL),
    InsnSpec("sra",    "b0100000??????????101?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.SRA),
    InsnSpec("or",     "b0000000??????????110?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.OR),
    InsnSpec("and",    "b0000000??????????111?????0110011", ImmFmt.none, true, true, true, SrcASel.rs1, SrcBSel.rs2, AluOp.AND),

    // Base FENCE (fm=0000, funct3=000, rs1=0, rd=0) retires in-order as no-op on single-cycle core.
    InsnSpec("fence",  "b0000????????00000000000000001111", ImmFmt.none, false, false, false, SrcASel.zero, SrcBSel.imm, AluOp.ADD),
    // ECALL explicitly raises fault cause=2 (unsupported environment call in v1).
    InsnSpec("ecall",  "b00000000000000000000000001110011", ImmFmt.none, false, false, false, SrcASel.zero, SrcBSel.imm, AluOp.ADD, isEcall = true)
  )

  def entriesFor(mode: IsaMode): Seq[InsnSpec] = {
    val seq = mode match {
      case IsaMinirv => minirvEntries
      case IsaRv32e  => minirvEntries ++ rv32eExtraEntries
    }
    checkNoOverlap(seq)
    seq
  }

  /** Static elaboration-time check: ((v1 ^ v2) & m1 & m2) != 0 for every distinct pair. */
  private def checkNoOverlap(entries: Seq[InsnSpec]): Unit = {
    for (i <- entries.indices; j <- (i + 1) until entries.length) {
      val a = entries(i)
      val b = entries(j)
      val commonMask = a.bitPat.mask & b.bitPat.mask
      val diffBits = (a.bitPat.value ^ b.bitPat.value) & commonMask
      require(
        diffBits != 0,
        s"Decode table overlap detected between '${a.name}' (${a.pat}) and '${b.name}' (${b.pat})"
      )
    }
  }
}

class Idu(mode: IsaMode) extends Module {
  val inst = IO(Input(UInt(32.W)))
  val out  = IO(Output(new DecodeOut))
  val imm  = IO(Output(UInt(32.W)))

  val specs = DecodeTable.entriesFor(mode)

  // Default: illegal encoding with all side effects disabled.
  val dec = Wire(new DecodeOut)
  dec.legal       := false.B
  dec.isEbreak    := false.B
  dec.isEcall     := false.B
  dec.isJal       := false.B
  dec.isJalr      := false.B
  dec.usesRs1     := false.B
  dec.usesRs2     := false.B
  dec.writesRd    := false.B
  dec.immFmt      := ImmFmt.none
  dec.srcASel     := SrcASel.zero
  dec.srcBSel     := SrcBSel.imm
  dec.aluOp       := AluOp.ADD
  dec.branchOp    := BranchOp.none
  dec.memOp       := MemOp.none
  dec.memSize     := 0.U
  dec.memUnsigned := false.B
  dec.wbSel       := WbSel.alu

  val hits = specs.map(s => inst === s.bitPat)
  for ((s, hit) <- specs.zip(hits)) {
    when(hit) {
      dec.legal       := true.B
      dec.isEbreak    := s.isEbreak.B
      dec.isEcall     := s.isEcall.B
      dec.isJal       := s.isJal.B
      dec.isJalr      := s.isJalr.B
      dec.usesRs1     := s.usesRs1.B
      dec.usesRs2     := s.usesRs2.B
      dec.writesRd    := s.writesRd.B
      dec.immFmt      := s.immFmt
      dec.srcASel     := s.srcASel
      dec.srcBSel     := s.srcBSel
      dec.aluOp       := s.aluOp
      dec.branchOp    := s.branchOp
      dec.memOp       := s.memOp
      dec.memSize     := s.memSize
      dec.memUnsigned := s.memUnsigned.B
      dec.wbSel       := s.wbSel
    }
  }

  // Elaboration + simulation invariant: at most one decode pattern may match.
  val hitCount = PopCount(hits)
  assert(hitCount <= 1.U, "IDU internal error: multiple decode entries matched one instruction")

  out := dec

  // Unified immediate generation (B/J bit 0 appended exactly once).
  val immI = Cat(Fill(20, inst(31)), inst(31, 20))
  val immS = Cat(Fill(20, inst(31)), inst(31, 25), inst(11, 7))
  val immB = Cat(Fill(19, inst(31)), inst(31), inst(7), inst(30, 25), inst(11, 8), 0.U(1.W))
  val immU = Cat(inst(31, 12), 0.U(12.W))
  val immJ = Cat(Fill(11, inst(31)), inst(31), inst(19, 12), inst(20), inst(30, 21), 0.U(1.W))

  imm := MuxLookup(dec.immFmt, 0.U(32.W))(Seq(
    ImmFmt.i -> immI,
    ImmFmt.s -> immS,
    ImmFmt.b -> immB,
    ImmFmt.u -> immU,
    ImmFmt.j -> immJ
  ))
}
