package npc

import chisel3._
import chisel3.util._

/** Parameterized ALU supporting both direct-operator and shared-adder implementations
  * for D6/D8 Yosys synthesis comparison.
  */
class NpcAlu(val width: Int = 32, val shareAdder: Boolean = true) extends Module {
  require(width >= 4 && (width & (width - 1)) == 0, s"ALU width must be power of two >= 4, got $width")
  val shamtWidth = log2Ceil(width)

  val a  = IO(Input(UInt(width.W)))
  val b  = IO(Input(UInt(width.W)))
  val op = IO(Input(UInt(4.W)))
  val y  = IO(Output(UInt(width.W)))

  val shamt = b(shamtWidth - 1, 0)

  if (shareAdder) {
    val isSub = op === AluOp.SUB || op === AluOp.SLT || op === AluOp.SLTU
    val bInv  = Mux(isSub, ~b, b)
    val sumExt = (a +& bInv) + isSub.asUInt
    val sum    = sumExt(width - 1, 0)
    val carry  = sumExt(width)
    // Two's complement signed less-than derived directly from shared subtractor:
    //   a <s b  <=>  (sign(a) != sign(b)) ? sign(a) : sign(a - b)
    val slt  = Mux(a(width - 1) =/= b(width - 1), a(width - 1), sum(width - 1))
    val sltu = !carry // borrow occurred when carry-out of a + ~b + 1 is 0

    y := MuxLookup(op, sum)(Seq(
      AluOp.ADD  -> sum,
      AluOp.SUB  -> sum,
      AluOp.SLL  -> (a << shamt)(width - 1, 0),
      AluOp.SLT  -> Cat(0.U((width - 1).W), slt),
      AluOp.SLTU -> Cat(0.U((width - 1).W), sltu),
      AluOp.XOR  -> (a ^ b),
      AluOp.SRL  -> (a >> shamt),
      AluOp.SRA  -> (a.asSInt >> shamt).asUInt,
      AluOp.OR   -> (a | b),
      AluOp.AND  -> (a & b)
    ))
  } else {
    y := MuxLookup(op, a + b)(Seq(
      AluOp.ADD  -> (a + b),
      AluOp.SUB  -> (a - b),
      AluOp.SLL  -> (a << shamt)(width - 1, 0),
      AluOp.SLT  -> Cat(0.U((width - 1).W), (a.asSInt < b.asSInt)),
      AluOp.SLTU -> Cat(0.U((width - 1).W), (a < b)),
      AluOp.XOR  -> (a ^ b),
      AluOp.SRL  -> (a >> shamt),
      AluOp.SRA  -> (a.asSInt >> shamt).asUInt,
      AluOp.OR   -> (a | b),
      AluOp.AND  -> (a & b)
    ))
  }
}
