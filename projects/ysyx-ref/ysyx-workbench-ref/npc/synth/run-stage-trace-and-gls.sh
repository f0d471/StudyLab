#!/usr/bin/env bash
# D6 T3: Yosys stage-by-stage checkpoints + iverilog post-synthesis gate-level replay
set -euo pipefail
export LC_ALL=C
test "${STUDYLAB_PROJECT:-}" = "ysyx-ref" || exit 2

PROFILE="${1:-minirv-npc}"
NPC_DIR="${YSYX_HOME:?}/npc"
RTL_DIR="$NPC_DIR/build/${PROFILE}/rtl/core"
OUT="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d6/t3-${PROFILE}"
mkdir -p "$OUT"

SV_LIST=$(find "$RTL_DIR" -maxdepth 1 -name '*.sv' | sort | tr '\n' ' ')

cat > "$OUT/stages.ys" <<EOF
read_verilog -sv $SV_LIST
tee -o $OUT/01_stat_hier.txt hierarchy -check -top NpcCore
write_rtlil $OUT/01_hier.il
proc
tee -o $OUT/02_stat_proc.txt stat
show -format dot -prefix $OUT/02_regfile RegFile
opt
tee -o $OUT/03_stat_opt.txt stat
fsm; opt
memory -nomap; tee -o $OUT/04_mem_report.txt stat
memory; opt
tee -o $OUT/04_stat_fsm_mem.txt stat
techmap; opt
tee -o $OUT/05_stat_techmap.txt stat
abc -g AND,NAND,OR,NOR,XOR,XNOR,MUX
opt_clean -purge
tee -o $OUT/06_stat_cmos.txt stat
write_verilog -noattr -noexpr $OUT/npccore_cmos_netlist.v
EOF

echo "=== [1] Yosys 6-stage pipeline ($PROFILE) ==="
yosys -l "$OUT/yosys_stages.log" -s "$OUT/stages.ys" > /dev/null
for f in "$OUT"/0*_stat_*.txt; do
  echo "--- $(basename "$f") ---"
  grep -E "Number of cells:|Number of wires:|memories|memory bits" "$f" || true
done
echo "--- RegFile memory handling ---"
grep -iE "memory|dff|mem" "$OUT/yosys_stages.log" | head -n 20 || true

echo "=== [2] Gate-level functional equivalence replay in iverilog ==="
# Generate E5 8-instruction test image if missing
E5_BIN="${EVIDENCE_ROOT:-/workspace/cache/evidence}/e5/e5_all8_good.bin"
test -f "$E5_BIN" || python3 "$NPC_DIR/tests/gen-e5-micro.py" ${EVIDENCE_ROOT:-/workspace/cache/evidence}/e5
# Rebuild CMOS netlist at reset=0 for e5-minirv replay
E5_RTL="$NPC_DIR/build/e5-minirv/rtl/core"
E5_SV=$(find "$E5_RTL" -maxdepth 1 -name '*.sv' | sort | tr '\n' ' ')
cat > "$OUT/e5_gls.ys" <<EOF
read_verilog -sv $E5_SV
hierarchy -check -top NpcCore
flatten
proc; opt; fsm; opt; memory; opt; techmap; opt
abc -g AND,NAND,OR,NOR,XOR,XNOR,MUX
opt_clean -purge
write_verilog -noattr -noexpr $OUT/e5_cmos_netlist.v
EOF
yosys -q -l "$OUT/e5_gls_yosys.log" -s "$OUT/e5_gls.ys"

# Write a minimal Verilog RAM/driver testbench matching SimMemBridge
SIMCELLS="/usr/share/yosys/simcells.v"
test -f "$SIMCELLS" || SIMCELLS="$(yosys-config --datdir)/simcells.v"
cat > "$OUT/tb_gls.v" <<'EOF'
`timescale 1ns/1ps
module tb_gls;
  reg clock = 0;
  reg reset = 1;
  wire imem_valid;
  wire [31:0] imem_addr;
  wire [31:0] imem_inst;
  wire imem_fault = 1'b0;
  wire dmem_valid, dmem_write;
  wire [31:0] dmem_addr, dmem_wdata;
  wire [3:0] dmem_mask;
  wire [31:0] dmem_rdata;
  wire dmem_fault = 1'b0;

  wire commit_valid, commit_trap, commit_fault;
  wire [31:0] commit_pc, commit_inst, commit_nextPc, commit_rdData, commit_trapCode;
  wire commit_rdWrite;
  wire [4:0] commit_rdAddr;
  wire commit_memValid, commit_memWrite;
  wire [1:0] commit_memSize;
  wire [31:0] commit_memAddr, commit_memWdata, commit_memRdata, commit_faultAddr;
  wire [3:0] commit_memWmask;
  wire [7:0] commit_faultCause;

  reg [7:0] mem [0:65535];
  integer i, fd, n, cyc;

  initial begin
    for (i = 0; i < 65536; i = i + 1) mem[i] = 8'h00;
    fd = $fopen("${EVIDENCE_ROOT:-/workspace/cache/evidence}/e5/e5_all8_good.bin", "rb");
    if (fd == 0) begin $display("GLS_FAIL cannot open bin"); $finish; end
    n = $fread(mem, fd);
    $fclose(fd);
    $display("GLS_LOADED bytes=%0d", n);
  end

  assign imem_inst = {mem[imem_addr+3], mem[imem_addr+2], mem[imem_addr+1], mem[imem_addr]};
  assign dmem_rdata = {mem[dmem_addr+3], mem[dmem_addr+2], mem[dmem_addr+1], mem[dmem_addr]};

  always @(posedge clock) begin
    if (!reset && dmem_valid && dmem_write) begin
      if (dmem_mask[0]) mem[dmem_addr+0] <= dmem_wdata[7:0];
      if (dmem_mask[1]) mem[dmem_addr+1] <= dmem_wdata[15:8];
      if (dmem_mask[2]) mem[dmem_addr+2] <= dmem_wdata[23:16];
      if (dmem_mask[3]) mem[dmem_addr+3] <= dmem_wdata[31:24];
    end
  end

  NpcCore dut(
    .clock(clock), .reset(reset),
    .imem_valid(imem_valid), .imem_addr(imem_addr), .imem_inst(imem_inst), .imem_fault(imem_fault),
    .dmem_valid(dmem_valid), .dmem_write(dmem_write), .dmem_addr(dmem_addr),
    .dmem_mask(dmem_mask), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata), .dmem_fault(dmem_fault),
    .commit_valid(commit_valid), .commit_trap(commit_trap), .commit_fault(commit_fault),
    .commit_pc(commit_pc), .commit_inst(commit_inst), .commit_nextPc(commit_nextPc),
    .commit_rdWrite(commit_rdWrite), .commit_rdAddr(commit_rdAddr), .commit_rdData(commit_rdData),
    .commit_memValid(commit_memValid), .commit_memWrite(commit_memWrite), .commit_memSize(commit_memSize),
    .commit_memAddr(commit_memAddr), .commit_memWmask(commit_memWmask), .commit_memWdata(commit_memWdata),
    .commit_memRdata(commit_memRdata), .commit_trapCode(commit_trapCode),
    .commit_faultCause(commit_faultCause), .commit_faultAddr(commit_faultAddr)
  );

  initial begin
    reset = 1;
    repeat(2) begin #5 clock = 1; #5 clock = 0; end
    reset = 0;
    for (cyc = 0; cyc < 500; cyc = cyc + 1) begin
      #1;
      if (commit_trap) begin
        $display("GLS_TRAP cyc=%0d pc=0x%08x code=%0d", cyc, commit_pc, commit_trapCode);
        if (commit_trapCode == 32'd0) $display("GLS_PASS");
        else $display("GLS_FAIL bad_trap=%0d", commit_trapCode);
        $finish;
      end
      if (commit_fault) begin
        $display("GLS_FAIL fault=%0d pc=0x%08x addr=0x%08x", commit_faultCause, commit_pc, commit_faultAddr);
        $finish;
      end
      #4 clock = 1;
      #5 clock = 0;
    end
    $display("GLS_FAIL timeout");
    $finish;
  end
endmodule
EOF

iverilog -o "$OUT/gls.vvp" "$SIMCELLS" "$OUT/e5_cmos_netlist.v" "$OUT/tb_gls.v"
vvp "$OUT/gls.vvp" | tee "$OUT/gls_run.log"
grep -q "GLS_PASS" "$OUT/gls_run.log"
echo "D6_T3_STAGES_AND_GLS PASS ($PROFILE)"
