package npc

import circt.stage.ChiselStage
import java.nio.file.{Files, Paths}

object Generate {
  def main(args: Array[String]): Unit = {
    require(args.length >= 2, "usage: Generate <profile|alu> <output-dir> [width] [shared|direct]")
    val target = args(0)
    val outDir = args(1)
    Files.createDirectories(Paths.get(outDir))

    val firtoolOpts = Array(
      "--disable-all-randomization",
      "--strip-debug-info",
      "--lowering-options=disallowLocalVariables,disallowPackedArrays"
    )
    val stageOpts = Array("--target-dir", outDir)

    if (target == "alu") {
      val width = if (args.length >= 3) args(2).toInt else 32
      val share = if (args.length >= 4) args(3) == "shared" else true
      ChiselStage.emitSystemVerilogFile(new NpcAlu(width, share), stageOpts, firtoolOpts)
    } else if (target == "core-nodbg") {
      require(args.length >= 3, "usage: Generate core-nodbg <output-dir> <profile>")
      val profile = args(2)
      val cfg = CoreProfiles.byName.getOrElse(
        profile,
        throw new IllegalArgumentException(s"Unknown profile '$profile'")
      ).copy(exportDbgGpr = false)
      ChiselStage.emitSystemVerilogFile(new NpcCore(cfg), stageOpts, firtoolOpts)
    } else {
      val cfg = CoreProfiles.byName.getOrElse(
        target,
        throw new IllegalArgumentException(s"Unknown profile '$target'. Valid: ${CoreProfiles.byName.keys.mkString(", ")}")
      )
      // Emit standalone synthesizable NpcCore.sv AND simulation wrapper SimTop.sv
      val coreDir = Paths.get(outDir, "core").toString
      val simDir  = Paths.get(outDir, "sim").toString
      Files.createDirectories(Paths.get(coreDir))
      Files.createDirectories(Paths.get(simDir))
      ChiselStage.emitSystemVerilogFile(new NpcCore(cfg), Array("--target-dir", coreDir), firtoolOpts)
      ChiselStage.emitSystemVerilogFile(new SimTop(cfg), Array("--target-dir", simDir), firtoolOpts)
    }
  }
}
