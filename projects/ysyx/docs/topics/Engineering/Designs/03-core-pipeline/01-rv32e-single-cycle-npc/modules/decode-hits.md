# RV32E 译码与执行记录

[回到单周期核](../design.md) · `35c4533` · `npc/chisel/src/main/scala/npc/Decode.scala` 对照 `edge_rv32e.log`。

将每个 32 位模式中的问号置为掩码 0，其余位置为 1。每一行独立对 208 个原始机器字计算 `(inst & mask) == value`，再与覆盖脚本按助记符得到的次数交叉核对。位置列为源码行，PC 和机器字均为十六进制。操作数依次表示读 rs1、读 rs2、写 rd 的译码意图，目的 x0 最终仍须抑制写回。ECALL 走故障路径，故正常流为 0。

|位置|指令|mask / value|格式|操作数|源 A / B、运算及附加控制|首个 PC / 字|次数|
|---:|---|---|---|---|---|---|---:|
|31|lui|`0000007f / 00000037`|u|001|zero, imm, ADD|0x80000000 / 80010437|34|
|32|jalr|`0000707f / 00000067`|i|101|rs1, imm, ADD, isJalr=true, wbSel=snpc|0x80000364 / 00008067|2|
|33|lw|`0000707f / 00002003`|i|101|rs1, imm, ADD, memOp=load, memSize=2.U, wbSel=mem|0x80000290 / 00442003|5|
|34|lbu|`0000707f / 00004003`|i|101|rs1, imm, ADD, memOp=load, memSize=0.U, memUnsigned=true, wbSel=mem|0x80000298 / 00744303|4|
|35|sb|`0000707f / 00000023`|s|110|rs1, imm, ADD, memOp=store, memSize=0.U|0x8000030c / 007402a3|1|
|36|sw|`0000707f / 00002023`|s|110|rs1, imm, ADD, memOp=store, memSize=2.U|0x8000000c / 00542023|4|
|37|addi|`0000707f / 00000013`|i|101|rs1, imm, ADD|0x80000008 / eef28293|60|
|38|add|`fe00707f / 00000033`|none|111|rs1, rs2, ADD|0x80000128 / 006283b3|2|
|39|ebreak|`ffffffff / 00100073`|none|000|zero, imm, ADD, isEbreak=true|0x8000035c / 00100073|1|
|43|auipc|`0000007f / 00000017`|u|001|pc, imm, ADD|0x80000028 / 00000297|4|
|44|jal|`0000007f / 0000006f`|j|001|pc, imm, ADD, isJal=true, wbSel=snpc|0x80000250 / 110000ef|1|
|46|beq|`0000707f / 00000063`|b|110|pc, imm, ADD, branchOp=eq|0x800001e4 / 00528663|2|
|47|bne|`0000707f / 00001063`|b|110|pc, imm, ADD, branchOp=ne|0x80000024 / 34629263|50|
|48|blt|`0000707f / 00004063`|b|110|pc, imm, ADD, branchOp=lt|0x80000204 / 0062c663|2|
|49|bge|`0000707f / 00005063`|b|110|pc, imm, ADD, branchOp=ge|0x80000214 / 00535663|2|
|50|bltu|`0000707f / 00006063`|b|110|pc, imm, ADD, branchOp=ltu|0x80000224 / 00536663|2|
|51|bgeu|`0000707f / 00007063`|b|110|pc, imm, ADD, branchOp=geu|0x80000234 / 0062f663|2|
|53|lb|`0000707f / 00000003`|i|101|rs1, imm, ADD, memOp=load, memSize=0.U, wbSel=mem|0x800002a4 / 00740303|1|
|54|lh|`0000707f / 00001003`|i|101|rs1, imm, ADD, memOp=load, memSize=1.U, wbSel=mem|0x800002d4 / 00641303|2|
|55|lhu|`0000707f / 00005003`|i|101|rs1, imm, ADD, memOp=load, memSize=1.U, memUnsigned=true, wbSel=mem|0x800002e4 / 00645303|1|
|56|sh|`0000707f / 00001023`|s|110|rs1, imm, ADD, memOp=store, memSize=1.U|0x80000324 / 00741323|1|
|58|slti|`0000707f / 00002013`|i|101|rs1, imm, SLT|0x80000068 / 00032293|2|
|59|sltiu|`0000707f / 00003013`|i|101|rs1, imm, SLTU|0x8000007c / fff33293|2|
|60|xori|`0000707f / 00004013`|i|101|rs1, imm, XOR|0x80000098 / fff2c313|1|
|61|ori|`0000707f / 00006013`|i|101|rs1, imm, OR|0x800000a8 / 0f02e313|1|
|62|andi|`0000707f / 00007013`|i|101|rs1, imm, AND|0x800000b8 / 0ff2f313|1|
|63|slli|`fe00707f / 00001013`|i|101|rs1, imm, SLL|0x8000003c / 00329013|4|
|64|srli|`fe00707f / 00005013`|i|101|rs1, imm, SRL|0x800000ec / 0012d313|2|
|65|srai|`fe00707f / 40005013`|i|101|rs1, imm, SRA|0x80000104 / 4012d313|2|
|67|sub|`fe00707f / 40000033`|none|111|rs1, rs2, SUB|0x80000134 / 40638633|1|
|68|sll|`fe00707f / 00001033`|none|111|rs1, rs2, SLL|0x80000154 / 006293b3|1|
|69|slt|`fe00707f / 00002033`|none|111|rs1, rs2, SLT|0x80000184 / 0062a3b3|1|
|70|sltu|`fe00707f / 00003033`|none|111|rs1, rs2, SLTU|0x80000190 / 0062b3b3|1|
|71|xor|`fe00707f / 00004033`|none|111|rs1, rs2, XOR|0x800001a8 / 0062c3b3|1|
|72|srl|`fe00707f / 00005033`|none|111|rs1, rs2, SRL|0x80000160 / 0062d3b3|1|
|73|sra|`fe00707f / 40005033`|none|111|rs1, rs2, SRA|0x8000016c / 4062d3b3|1|
|74|or|`fe00707f / 00006033`|none|111|rs1, rs2, OR|0x800001b8 / 0062e3b3|1|
|75|and|`fe00707f / 00007033`|none|111|rs1, rs2, AND|0x800001c8 / 0062f3b3|1|
|78|fence|`f00fffff / 0000000f`|none|000|zero, imm, ADD|0x8000028c / 0ff0000f|1|
|80|ecall|`ffffffff / 00000073`|none|000|zero, imm, ADD, isEcall=true|—|0|

|分支|采用|顺序|
|---|---:|---:|
|beq|1|1|
|bne|3|47|
|blt|1|1|
|bge|1|1|
|bltu|1|1|
|bgeu|1|1|
