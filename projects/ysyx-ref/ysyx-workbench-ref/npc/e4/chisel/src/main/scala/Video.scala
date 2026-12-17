import chisel3._
import chisel3.util._
import chisel3.util.experimental.loadMemoryFromFileInline

class E4Vga extends Module {
  val hsync = IO(Output(Bool()))
  val vsync = IO(Output(Bool()))
  val active = IO(Output(Bool()))
  val red = IO(Output(UInt(8.W)))
  val green = IO(Output(UInt(8.W)))
  val blue = IO(Output(UInt(8.W)))

  val x = RegInit(0.U(10.W))
  val y = RegInit(0.U(10.W))
  val lastPixel = x === 799.U
  val visible = x < 640.U && y < 480.U
  x := Mux(lastPixel, 0.U, x + 1.U)
  y := Mux(lastPixel, Mux(y === 524.U, 0.U, y + 1.U), y)

  val picture = SyncReadMem(640 * 480, UInt(12.W))
  loadMemoryFromFileInline(picture, "obj_dir/e4/image.hex")
  val address = (y * 640.U + x)(18, 0)
  val pixel = picture.read(Mux(visible, address, 0.U), !reset.asBool)

  // Keep the timing and blanking aligned with the synchronous image ROM.
  val display = RegNext(visible, false.B)
  active := display
  hsync := RegNext(!(x >= 656.U && x < 752.U), true.B)
  vsync := RegNext(!(y >= 490.U && y < 492.U), true.B)
  val color = Mux(display, pixel, 0.U(12.W))
  red := Cat(color(11, 8), 0.U(4.W))
  green := Cat(color(7, 4), 0.U(4.W))
  blue := Cat(color(3, 0), 0.U(4.W))
}
