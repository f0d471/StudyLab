import chisel3.RawModule
import circt.stage.ChiselStage
import java.nio.file.{Files, Paths}
import scala.jdk.CollectionConverters._

object Generate {
  def main(args: Array[String]): Unit = {
    require(args.length == 2, "usage: Generate <output-directory> <sum.hex>")
    val bytes = Files.readAllLines(Paths.get(args(1))).asScala.map(_.trim)
      .filter(_.nonEmpty).map(Integer.parseInt(_, 16)).toSeq
    require(bytes.nonEmpty && bytes.length <= 256 && bytes.forall(n => n >= 0 && n < 256))
    val modules: Seq[() => RawModule] = Seq(
      () => new E4Encoder, () => new E4Alu, () => new E4Shift,
      () => new E4Keyboard, () => new E4Vga, () => new E4Cpu(bytes))
    modules.foreach { module =>
      ChiselStage.emitSystemVerilogFile(module(), Array("--target-dir", args(0)),
        Array("--disable-all-randomization", "--strip-debug-info"))
    }
  }
}
