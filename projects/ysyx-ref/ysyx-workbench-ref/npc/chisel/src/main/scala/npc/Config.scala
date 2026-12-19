package npc

sealed trait IsaMode { def name: String }
case object IsaMinirv extends IsaMode { val name = "minirv" }
case object IsaRv32e  extends IsaMode { val name = "rv32e" }

final case class CoreConfig(
  profileName: String,
  resetPc: BigInt,
  isa: IsaMode,
  shareAdder: Boolean = true,
  exportDbgGpr: Boolean = true
) {
  require(resetPc >= 0 && resetPc <= BigInt("ffffffff", 16), s"resetPc out of u32 range: $resetPc")
  require((resetPc & 3) == 0, s"resetPc must be 4-byte aligned: $resetPc")
}

object CoreProfiles {
  val e5Minirv  = CoreConfig("e5-minirv", BigInt("0", 16), IsaMinirv, shareAdder = true)
  val minirvNpc = CoreConfig("minirv-npc", BigInt("80000000", 16), IsaMinirv, shareAdder = true)
  val rv32eNpc  = CoreConfig("riscv32e-npc", BigInt("80000000", 16), IsaRv32e, shareAdder = true)

  val byName: Map[String, CoreConfig] = Map(
    e5Minirv.profileName  -> e5Minirv,
    minirvNpc.profileName -> minirvNpc,
    rv32eNpc.profileName  -> rv32eNpc
  )
}
