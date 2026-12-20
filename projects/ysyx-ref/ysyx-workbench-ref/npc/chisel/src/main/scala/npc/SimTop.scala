package npc

import chisel3._

class SimMemBridge extends BlackBox {
  val io = IO(new Bundle {
    val clock      = Input(Clock())
    val reset      = Input(Reset())
    val cycle_id   = Input(UInt(64.W))
    val imem_valid = Input(Bool())
    val imem_addr  = Input(UInt(32.W))
    val imem_inst  = Output(UInt(32.W))
    val imem_fault = Output(Bool())
    val dmem_valid = Input(Bool())
    val dmem_write = Input(Bool())
    val dmem_addr  = Input(UInt(32.W))
    val dmem_mask  = Input(UInt(4.W))
    val dmem_wdata = Input(UInt(32.W))
    val dmem_rdata = Output(UInt(32.W))
    val dmem_fault = Output(Bool())
  })
}

/** Simulation wrapper instantiating pure synthesizable NpcCore + DPI-C memory bridge. */
class SimTop(val cfg: CoreConfig) extends Module {
  // Export the elaborated ISA identity, independent of host arguments.
  val rv32e = IO(Output(Bool()))
  rv32e := (cfg.isa == IsaRv32e).B
  val cycleId = IO(Input(UInt(64.W)))
  val commit  = IO(new CommitV1)
  val dbgGpr  = IO(Output(Vec(16, UInt(32.W))))

  val core = Module(new NpcCore(cfg))
  val bridge = Module(new SimMemBridge)

  bridge.io.clock      := clock
  bridge.io.reset      := reset
  bridge.io.cycle_id   := cycleId
  bridge.io.imem_valid := core.imem.valid
  bridge.io.imem_addr  := core.imem.addr
  core.imem.inst       := bridge.io.imem_inst
  core.imem.fault      := bridge.io.imem_fault

  bridge.io.dmem_valid := core.dmem.valid
  bridge.io.dmem_write := core.dmem.write
  bridge.io.dmem_addr  := core.dmem.addr
  bridge.io.dmem_mask  := core.dmem.mask
  bridge.io.dmem_wdata := core.dmem.wdata
  core.dmem.rdata      := bridge.io.dmem_rdata
  core.dmem.fault      := bridge.io.dmem_fault

  commit := core.commit
  dbgGpr := core.dbgGpr.getOrElse(VecInit(Seq.fill(16)(0.U(32.W))))
}
