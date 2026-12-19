package npc

import chisel3._
import chisel3.util._

/** Pure synthesizable single-cycle RV32E / minirv processor core.
  * Contains zero DPI-C calls, zero BlackBoxes, and zero simulation-only side effects.
  */
class NpcCore(val cfg: CoreConfig) extends Module {
  val imem   = IO(new ImemPort)
  val dmem   = IO(new DmemPort)
  val commit = IO(new CommitV1)
  val dbgGpr = if (cfg.exportDbgGpr) Some(IO(Output(Vec(16, UInt(32.W))))) else None

  val isReset = reset.asBool

  // 1. IFU: sole PC register.
  val pc = RegInit(cfg.resetPc.U(32.W))
  val snpc = pc + 4.U(32.W)

  val pcMisalign = pc(1, 0) =/= 0.U
  imem.valid := !isReset && !pcMisalign
  imem.addr  := pc

  val ifetchFault = !isReset && (pcMisalign || imem.fault)
  val inst = Mux(ifetchFault, 0.U(32.W), imem.inst)

  // 2. IDU: single declarative decode source + unified immediate generation.
  val idu = Module(new Idu(cfg.isa))
  idu.inst := inst
  val dec = idu.out
  val imm = idu.imm

  val rs1Raw = inst(19, 15)
  val rs2Raw = inst(24, 20)
  val rdRaw  = inst(11, 7)

  // RV32E check: bit4 checked ONLY on register fields actually consumed by the instruction.
  val regIllegal = (dec.usesRs1 && rs1Raw(4)) || (dec.usesRs2 && rs2Raw(4)) || (dec.writesRd && rdRaw(4))
  val illegalFault = !isReset && !ifetchFault && (!dec.legal || regIllegal || dec.isEcall)

  // 3. RegFile: 16 x 32-bit, combinational pre-edge read, synchronous rising-edge write.
  val rf = Module(new RegFile)
  rf.raddr1 := rs1Raw(3, 0)
  rf.raddr2 := rs2Raw(3, 0)
  val rs1Val = rf.rdata1
  val rs2Val = rf.rdata2
  dbgGpr.foreach(_ := rf.dbgGpr)

  // 4. EXU: operand mux + parameterized ALU.
  val alu = Module(new NpcAlu(32, cfg.shareAdder))
  val srcA = MuxLookup(dec.srcASel, 0.U(32.W))(Seq(
    SrcASel.rs1  -> rs1Val,
    SrcASel.pc   -> pc,
    SrcASel.zero -> 0.U(32.W)
  ))
  val srcB = Mux(dec.srcBSel === SrcBSel.rs2, rs2Val, imm)
  alu.a  := srcA
  alu.b  := srcB
  alu.op := dec.aluOp
  val aluOut = alu.y

  // 5. Branch & NextPC calculation (mutually exclusive target selection).
  val eq  = rs1Val === rs2Val
  val lt  = rs1Val.asSInt < rs2Val.asSInt
  val ltu = rs1Val < rs2Val
  val branchTaken = MuxLookup(dec.branchOp, false.B)(Seq(
    BranchOp.eq  -> eq,
    BranchOp.ne  -> !eq,
    BranchOp.lt  -> lt,
    BranchOp.ge  -> !lt,
    BranchOp.ltu -> ltu,
    BranchOp.geu -> !ltu
  ))

  val takeTarget = dec.isJal || dec.isJalr || branchTaken
  val jalrTarget = (rs1Val + imm) & ~1.U(32.W)
  val pcRelTarget = pc + imm
  val nextPcRaw = Mux(dec.isJalr, jalrTarget, Mux(dec.isJal || branchTaken, pcRelTarget, snpc))

  val targetMisalign = !isReset && !ifetchFault && !illegalFault && takeTarget && (nextPcRaw(1, 0) =/= 0.U)

  // 6. LSU: byte-addressed effective address -> aligned word bus + mask + shifted data.
  val isLoad  = dec.memOp === MemOp.load
  val isStore = dec.memOp === MemOp.store
  val isMem   = isLoad || isStore

  val ea   = rs1Val + imm
  val lane = ea(1, 0)
  val wordAddr = ea & ~3.U(32.W)

  val memMisalign = isMem && MuxLookup(dec.memSize, false.B)(Seq(
    0.U -> false.B,          // byte: always aligned
    1.U -> ea(0),            // halfword: 2-byte aligned
    2.U -> (ea(1, 0) =/= 0.U) // word: 4-byte aligned
  ))
  val dataMisalignFault = !isReset && !ifetchFault && !illegalFault && !targetMisalign && memMisalign

  val baseMask = MuxLookup(dec.memSize, 0.U(4.W))(Seq(
    0.U -> "b0001".U(4.W),
    1.U -> "b0011".U(4.W),
    2.U -> "b1111".U(4.W)
  ))
  val wmask = (baseMask << lane)(3, 0)
  val shiftBits = Cat(lane, 0.U(3.W)) // lane * 8

  val storeDataMasked = MuxLookup(dec.memSize, 0.U(32.W))(Seq(
    0.U -> Cat(0.U(24.W), rs2Val(7, 0)),
    1.U -> Cat(0.U(16.W), rs2Val(15, 0)),
    2.U -> rs2Val
  ))
  val storeWdata = (storeDataMasked << shiftBits)(31, 0)

  val preMemFault = isReset || ifetchFault || illegalFault || targetMisalign || dataMisalignFault
  val isTrap = !preMemFault && dec.isEbreak

  // Even rd=x0 loads issue a valid request and honor dmem.fault.
  dmem.valid := !preMemFault && !isTrap && isMem
  dmem.write := isStore
  dmem.addr  := wordAddr
  dmem.mask  := Mux(isMem, wmask, 0.U(4.W))
  dmem.wdata := Mux(isStore, storeWdata, 0.U(32.W))

  val loadBusFault  = !preMemFault && !isTrap && isLoad && dmem.fault
  val storeBusFault = !preMemFault && !isTrap && isStore && dmem.fault
  val isFault = ifetchFault || illegalFault || targetMisalign || dataMisalignFault || loadBusFault || storeBusFault
  val isValid = !isReset && !isTrap && !isFault

  val shiftedWord = dmem.rdata >> shiftBits
  val loadByte = shiftedWord(7, 0)
  val loadHalf = shiftedWord(15, 0)
  val loadData = MuxLookup(dec.memSize, dmem.rdata)(Seq(
    0.U -> Mux(dec.memUnsigned, Cat(0.U(24.W), loadByte), Cat(Fill(24, loadByte(7)), loadByte)),
    1.U -> Mux(dec.memUnsigned, Cat(0.U(16.W), loadHalf), Cat(Fill(16, loadHalf(15)), loadHalf)),
    2.U -> dmem.rdata
  ))

  // 7. WBU & Commit v1: fault/trap freeze PC and suppress all writes.
  val wbData = MuxLookup(dec.wbSel, aluOut)(Seq(
    WbSel.alu  -> aluOut,
    WbSel.mem  -> loadData,
    WbSel.snpc -> snpc
  ))
  val realRdWrite = isValid && dec.writesRd && (rdRaw(3, 0) =/= 0.U)
  rf.wen   := realRdWrite
  rf.waddr := rdRaw(3, 0)
  rf.wdata := wbData

  when(isValid) {
    pc := nextPcRaw
  }

  val faultCause = PriorityMux(Seq(
    ifetchFault       -> FaultCause.ifetch,
    illegalFault      -> FaultCause.illegal,
    targetMisalign    -> FaultCause.targetMisalign,
    dataMisalignFault -> FaultCause.dataMisalign,
    loadBusFault      -> FaultCause.loadFault,
    storeBusFault     -> FaultCause.storeFault
  ))
  val faultAddr = PriorityMux(Seq(
    ifetchFault       -> pc,
    illegalFault      -> pc,
    targetMisalign    -> nextPcRaw,
    dataMisalignFault -> ea,
    loadBusFault      -> ea,
    storeBusFault     -> ea
  ))

  // Commit v1: unused fields strictly normalized to zero.
  commit.valid      := isValid
  commit.trap       := isTrap
  commit.fault      := isFault
  commit.pc         := Mux(isReset, 0.U(32.W), pc)
  commit.inst       := Mux(isReset || ifetchFault, 0.U(32.W), inst)
  commit.nextPc     := Mux(isReset, 0.U(32.W), Mux(isValid, nextPcRaw, pc))
  commit.rdWrite    := realRdWrite
  commit.rdAddr     := Mux(realRdWrite, Cat(0.U(1.W), rdRaw(3, 0)), 0.U(5.W))
  commit.rdData     := Mux(realRdWrite, wbData, 0.U(32.W))
  commit.memValid   := isValid && isMem
  commit.memWrite   := isValid && isStore
  commit.memSize    := Mux(isValid && isMem, dec.memSize, 0.U(2.W))
  commit.memAddr    := Mux(isValid && isMem, ea, 0.U(32.W))
  commit.memWmask   := Mux(isValid && isMem, wmask, 0.U(4.W))
  commit.memWdata   := Mux(isValid && isStore, storeWdata, 0.U(32.W))
  commit.memRdata   := Mux(isValid && isLoad, dmem.rdata, 0.U(32.W))
  commit.trapCode   := Mux(isTrap, rf.dbgGpr(10), 0.U(32.W))
  commit.faultCause := Mux(isFault, faultCause, FaultCause.none)
  commit.faultAddr  := Mux(isFault, faultAddr, 0.U(32.W))

  // Simulation assertions (independent of exact commit mux).
  when(isReset) {
    assert(!commit.valid && !commit.trap && !commit.fault, "Reset cycle must not commit/trap/fault")
    assert(!dmem.valid, "Reset cycle must not assert dmem.valid")
  }
  assert((commit.valid.asUInt +& commit.trap.asUInt +& commit.fault.asUInt) <= 1.U,
    "Commit valid/trap/fault must be mutually exclusive")
  when(!isValid) {
    assert(!rf.wen, "Non-valid cycle must not write RegFile")
  }
  when(commit.rdWrite) {
    assert(commit.rdAddr =/= 0.U, "Commit must not assert rdWrite for x0")
  }
}
