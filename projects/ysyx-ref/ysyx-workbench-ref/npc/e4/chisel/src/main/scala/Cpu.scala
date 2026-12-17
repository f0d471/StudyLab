import chisel3._
import chisel3.util._

class E4Cpu(program: Seq[Int]) extends Module {
  val switches = IO(Input(UInt(8.W)))
  val test_fault = IO(Input(UInt(2.W)))
  val pc = IO(Output(UInt(8.W)))
  val regs = IO(Output(UInt(32.W)))
  val instruction = IO(Output(UInt(8.W)))
  val led = IO(Output(UInt(8.W)))
  val seg0 = IO(Output(UInt(8.W)))
  val seg1 = IO(Output(UInt(8.W)))

  val address = RegInit(0.U(8.W))
  val gpr = RegInit(VecInit(Seq.fill(4)(0.U(8.W))))
  val ledOut = RegInit(0.U(8.W))
  val hexOut = RegInit(0.U(8.W))

  val rom = VecInit(program.padTo(256, 0).map(_.U(8.W)))
  val fetched = rom(address)
  val op = fetched(7, 6)
  val add = op === 0.U
  val io = op === 1.U
  val load = op === 2.U
  val branch = op === 3.U
  val rd = fetched(5, 4)
  val rhs = gpr(fetched(1, 0))
  val result = gpr(fetched(3, 2)) + rhs
  val immediate = (fetched(1, 0).pad(8) << Cat(fetched(3, 2), false.B))(7, 0)
  val offset = Cat(Fill(4, fetched(5)), fetched(5, 2))

  // Fault controls are exercised only by the differential test harness.
  val destination = rd ^ Mux(test_fault === 1.U && add, 1.U(2.W), 0.U(2.W))
  val takeBranch = branch && gpr(0) =/= rhs
  val target = address + offset + (test_fault === 2.U).asUInt
  val inputDevice = io && !fetched(3)
  val writeback = add || load || inputDevice
  val wdata = Mux(add, result, Mux(load, immediate, Mux(fetched(2, 0) === 0.U, switches, 0.U)))

  address := Mux(takeBranch, target, address + 1.U)
  for (i <- 0 until 4) {
    gpr(i) := Mux(writeback && destination === i.U, wdata, gpr(i))
  }
  val outputDevice = io && fetched(3)
  ledOut := Mux(outputDevice && fetched(2, 0) === 0.U, gpr(rd), ledOut)
  hexOut := Mux(outputDevice && fetched(2, 0) === 1.U, gpr(rd), hexOut)
  pc := address
  regs := gpr.asUInt
  instruction := fetched
  led := ledOut
  seg0 := HexDisplay.digit(hexOut(3, 0))
  seg1 := HexDisplay.digit(hexOut(7, 4))
}
