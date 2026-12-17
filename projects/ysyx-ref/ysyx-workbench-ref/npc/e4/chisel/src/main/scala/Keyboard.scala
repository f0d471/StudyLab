import chisel3._
import chisel3.util._

class E4Keyboard extends Module {
  val ps2_clk = IO(Input(Bool()))
  val ps2_data = IO(Input(Bool()))
  val pressed = IO(Output(Bool()))
  val scan_code = IO(Output(UInt(8.W)))
  val ascii = IO(Output(UInt(8.W)))
  val count_bcd = IO(Output(UInt(8.W)))
  val seg0 = IO(Output(UInt(8.W)))
  val seg1 = IO(Output(UInt(8.W)))
  val seg2 = IO(Output(UInt(8.W)))
  val seg3 = IO(Output(UInt(8.W)))
  val seg4 = IO(Output(UInt(8.W)))
  val seg5 = IO(Output(UInt(8.W)))

  val serialClock = RegNext(RegNext(ps2_clk, true.B), true.B)
  val serialData = RegNext(RegNext(ps2_data, true.B), true.B)
  val falling = RegNext(serialClock, true.B) && !serialClock
  val bit = RegInit(0.U(4.W))
  val payload = RegInit(0.U(8.W))
  val parity = RegInit(false.B)
  val dataBit = falling && bit >= 1.U && bit <= 8.U
  val endFrame = falling && bit === 10.U

  bit := Mux(falling,
    Mux((bit === 0.U && serialData) || bit === 10.U, 0.U, bit + 1.U), bit)
  payload := Mux(dataBit, Cat(serialData, payload(7, 1)), payload)
  parity := Mux(falling && bit === 9.U, serialData, parity)
  val valid = endFrame && serialData && (payload.xorR ^ parity)

  val letters = Seq(
    0x1c, 0x32, 0x21, 0x23, 0x24, 0x2b, 0x34, 0x33, 0x43, 0x3b, 0x42, 0x4b, 0x3a,
    0x31, 0x44, 0x4d, 0x15, 0x2d, 0x1b, 0x2c, 0x3c, 0x2a, 0x1d, 0x22, 0x35, 0x1a)
  val digits = Seq(0x45, 0x16, 0x1e, 0x26, 0x25, 0x2e, 0x36, 0x3d, 0x3e, 0x46)
  val keyMap = letters.zip('a' to 'z') ++ digits.zip('0' to '9')
  val character = MuxLookup(payload, 0.U(8.W))(keyMap.map {
    case (code, char) => code.U(8.W) -> char.toInt.U(8.W)
  })

  val breakPending = RegInit(false.B)
  val extended = RegInit(false.B)
  val prefix = payload === 0xe0.U || payload === 0xf0.U
  breakPending := Mux(valid, payload === 0xf0.U, breakPending)
  extended := Mux(valid, payload === 0xe0.U || (payload === 0xf0.U && extended), extended)

  val down = RegInit(false.B)
  val lastCode = RegInit(0.U(8.W))
  val lastChar = RegInit(0.U(8.W))
  val ownKey = valid && !prefix && !extended && character.orR
  val make = ownKey && !breakPending && !down
  val release = ownKey && breakPending && payload === lastCode
  down := (down && !release) || make
  lastCode := Mux(make, payload, lastCode)
  lastChar := Mux(make, character, lastChar)

  val ones = RegInit(0.U(4.W))
  val tens = RegInit(0.U(4.W))
  ones := Mux(make, Mux(ones === 9.U, 0.U, ones + 1.U), ones)
  tens := Mux(make && ones === 9.U, Mux(tens === 9.U, 0.U, tens + 1.U), tens)
  pressed := down
  scan_code := Mux(down, lastCode, 0.U)
  ascii := Mux(down, lastChar, 0.U)
  count_bcd := Cat(tens, ones)
  seg0 := Mux(down, HexDisplay.digit(lastCode(3, 0)), HexDisplay.blank)
  seg1 := Mux(down, HexDisplay.digit(lastCode(7, 4)), HexDisplay.blank)
  seg2 := Mux(down, HexDisplay.digit(lastChar(3, 0)), HexDisplay.blank)
  seg3 := Mux(down, HexDisplay.digit(lastChar(7, 4)), HexDisplay.blank)
  seg4 := HexDisplay.digit(ones)
  seg5 := HexDisplay.digit(tens)
}
