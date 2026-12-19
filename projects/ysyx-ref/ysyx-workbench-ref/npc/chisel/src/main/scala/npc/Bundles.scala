package npc

import chisel3._

class ImemPort extends Bundle {
  val valid = Output(Bool())
  val addr  = Output(UInt(32.W))
  val inst  = Input(UInt(32.W))
  val fault = Input(Bool())
}

class DmemPort extends Bundle {
  val valid = Output(Bool())
  val write = Output(Bool())
  val addr  = Output(UInt(32.W)) // 4-byte aligned word address
  val mask  = Output(UInt(4.W))
  val wdata = Output(UInt(32.W)) // lane-shifted write data
  val rdata = Input(UInt(32.W))  // aligned full 32-bit word
  val fault = Input(Bool())
}

class CommitV1 extends Bundle {
  val valid       = Output(Bool())
  val trap        = Output(Bool())
  val fault       = Output(Bool())
  val pc          = Output(UInt(32.W))
  val inst        = Output(UInt(32.W))
  val nextPc      = Output(UInt(32.W))
  val rdWrite     = Output(Bool())
  val rdAddr      = Output(UInt(5.W))
  val rdData      = Output(UInt(32.W))
  val memValid    = Output(Bool())
  val memWrite    = Output(Bool())
  val memSize     = Output(UInt(2.W)) // 0=1B, 1=2B, 2=4B
  val memAddr     = Output(UInt(32.W))
  val memWmask    = Output(UInt(4.W))
  val memWdata    = Output(UInt(32.W))
  val memRdata    = Output(UInt(32.W))
  val trapCode    = Output(UInt(32.W))
  val faultCause  = Output(UInt(8.W))
  val faultAddr   = Output(UInt(32.W))
}

object FaultCause {
  val none           = 0.U(8.W)
  val ifetch         = 1.U(8.W)
  val illegal        = 2.U(8.W)
  val targetMisalign = 3.U(8.W)
  val dataMisalign   = 4.U(8.W)
  val loadFault      = 5.U(8.W)
  val storeFault     = 6.U(8.W)
}

object AluOp {
  val ADD  = 0.U(4.W)
  val SUB  = 1.U(4.W)
  val SLL  = 2.U(4.W)
  val SLT  = 3.U(4.W)
  val SLTU = 4.U(4.W)
  val XOR  = 5.U(4.W)
  val SRL  = 6.U(4.W)
  val SRA  = 7.U(4.W)
  val OR   = 8.U(4.W)
  val AND  = 9.U(4.W)
}

object SrcASel {
  val rs1  = 0.U(2.W)
  val pc   = 1.U(2.W)
  val zero = 2.U(2.W)
}

object SrcBSel {
  val rs2 = 0.U(1.W)
  val imm = 1.U(1.W)
}

object BranchOp {
  val none = 0.U(3.W)
  val eq   = 1.U(3.W)
  val ne   = 2.U(3.W)
  val lt   = 3.U(3.W)
  val ge   = 4.U(3.W)
  val ltu  = 5.U(3.W)
  val geu  = 6.U(3.W)
}

object MemOp {
  val none  = 0.U(2.W)
  val load  = 1.U(2.W)
  val store = 2.U(2.W)
}

object WbSel {
  val alu  = 0.U(2.W)
  val mem  = 1.U(2.W)
  val snpc = 2.U(2.W)
}

object ImmFmt {
  val none = 0.U(3.W)
  val i    = 1.U(3.W)
  val s    = 2.U(3.W)
  val b    = 3.U(3.W)
  val u    = 4.U(3.W)
  val j    = 5.U(3.W)
}

class DecodeOut extends Bundle {
  val legal        = Bool()
  val isEbreak     = Bool()
  val isEcall      = Bool()
  val isJal        = Bool()
  val isJalr       = Bool()
  val usesRs1      = Bool()
  val usesRs2      = Bool()
  val writesRd     = Bool()
  val immFmt       = UInt(3.W)
  val srcASel      = UInt(2.W)
  val srcBSel      = UInt(1.W)
  val aluOp        = UInt(4.W)
  val branchOp     = UInt(3.W)
  val memOp        = UInt(2.W)
  val memSize      = UInt(2.W)
  val memUnsigned  = Bool()
  val wbSel        = UInt(2.W)
}
