package npc

import chisel3._

class RegFile extends Module {
  val raddr1 = IO(Input(UInt(4.W)))
  val raddr2 = IO(Input(UInt(4.W)))
  val rdata1 = IO(Output(UInt(32.W)))
  val rdata2 = IO(Output(UInt(32.W)))
  val wen    = IO(Input(Bool()))
  val waddr  = IO(Input(UInt(4.W)))
  val wdata  = IO(Input(UInt(32.W)))
  val dbgGpr = IO(Output(Vec(16, UInt(32.W))))

  // 16 x 32-bit architectural registers with synchronous reset to 0.
  val regs = RegInit(VecInit(Seq.fill(16)(0.U(32.W))))

  rdata1 := Mux(raddr1 === 0.U, 0.U(32.W), regs(raddr1))
  rdata2 := Mux(raddr2 === 0.U, 0.U(32.W), regs(raddr2))

  when(wen && waddr =/= 0.U) {
    regs(waddr) := wdata
  }

  // Keep x0 hardwired to zero in debug observation vector.
  dbgGpr(0) := 0.U(32.W)
  for (i <- 1 until 16) {
    dbgGpr(i) := regs(i)
  }

  assert(regs(0) === 0.U(32.W), "RegFile invariant violated: x0 became non-zero")
}
