import chisel3._
import chisel3.util._

object HexDisplay {
  private val activeHigh = Seq(0xfc, 0x60, 0xda, 0xf2, 0x66, 0xb6, 0xbe, 0xe0,
    0xfe, 0xf6, 0xee, 0x3e, 0x9c, 0x7a, 0x9e, 0x8e)
  def digit(x: UInt): UInt = ~VecInit(activeHigh.map(_.U(8.W)))(x)
  def blank: UInt = 0xff.U(8.W)
}

class E4Encoder extends RawModule {
  val input_bits = IO(Input(UInt(8.W)))
  val enable = IO(Input(Bool()))
  val decode_sel = IO(Input(UInt(3.W)))
  val decoded = IO(Output(UInt(8.W)))
  val result = IO(Output(UInt(5.W)))
  val seg0 = IO(Output(UInt(8.W)))

  val valid = enable && input_bits.orR
  val code = Mux(valid, PriorityEncoder(Reverse(input_bits)) ^ 7.U(3.W), 0.U(3.W))
  decoded := Mux(enable, UIntToOH(decode_sel, 8), 0.U)
  result := Cat(valid, false.B, code)
  seg0 := HexDisplay.digit(code.pad(4))
}

class E4Alu extends RawModule {
  val a = IO(Input(UInt(4.W)))
  val b = IO(Input(UInt(4.W)))
  val op = IO(Input(UInt(3.W)))
  val flags_result = IO(Output(UInt(7.W)))

  val subtract = op === 1.U
  val alternateB = Mux(subtract, ~b, b)
  val sum = (a +& alternateB) + subtract.asUInt
  val arithmetic = op <= 1.U
  val result = MuxLookup(op, sum(3, 0))(Seq(
    2.U -> (~a), 3.U -> (a & b), 4.U -> (a | b), 5.U -> (a ^ b),
    6.U -> (a.asSInt < b.asSInt).asUInt, 7.U -> (a === b).asUInt))
  val overflow = arithmetic && (a(3) === alternateB(3)) && (a(3) =/= result(3))
  flags_result := Cat(arithmetic && sum(4), overflow, !result.orR, result)
}

class E4Shift extends Module {
  val data = IO(Input(UInt(8.W)))
  val amount = IO(Input(UInt(3.W)))
  val mode = IO(Input(UInt(3.W)))
  val left = IO(Input(Bool()))
  val arithmetic = IO(Input(Bool()))
  val step = IO(Input(Bool()))
  val shifted = IO(Output(UInt(8.W)))
  val barrel = IO(Output(UInt(8.W)))
  val random = IO(Output(UInt(8.W)))
  val seg0 = IO(Output(UInt(8.W)))
  val seg1 = IO(Output(UInt(8.W)))

  val register = RegInit(0.U(8.W))
  val lfsr = RegInit(1.U(8.W))
  val advance = step && !RegNext(step, false.B)
  val next = MuxLookup(mode, 0.U(8.W))(Seq(
    1.U -> data,
    2.U -> (register >> 1),
    3.U -> Cat(register(6, 0), false.B),
    4.U -> Cat(register(7), register(7, 1)),
    5.U -> Cat(data(0), register(7, 1)),
    6.U -> Cat(register(0), register(7, 1)),
    7.U -> Cat(register(6, 0), register(7))))
  val feedback = lfsr(4) ^ lfsr(3) ^ lfsr(2) ^ lfsr(0)
  register := Mux(advance, next, register)
  lfsr := Mux(advance, Mux(lfsr.orR, Cat(feedback, lfsr(7, 1)), 1.U), lfsr)

  val rightResult = Mux(arithmetic, (data.asSInt >> amount).asUInt, data >> amount)
  barrel := Mux(left, (data << amount)(7, 0), rightResult)
  shifted := register
  random := lfsr
  seg0 := HexDisplay.digit(lfsr(3, 0))
  seg1 := HexDisplay.digit(lfsr(7, 4))
}
