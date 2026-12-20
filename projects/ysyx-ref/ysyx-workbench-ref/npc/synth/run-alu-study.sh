#!/usr/bin/env bash
# D6 T4: Parameterized NpcAlu (4,8,16,32-bit) direct vs shared equivalence + Nangate45 synthesis
set -euo pipefail
export LC_ALL=C
test "${STUDYLAB_PROJECT:-}" = "ysyx-ref" || exit 2

NPC_DIR="${YSYX_HOME:?}/npc"
YSTA="/workspace/cache/d6-deps/yosys-sta"
LIB="$YSTA/pdk/nangate45/lib/Nangate45_typ.lib"
OUT="${EVIDENCE_ROOT:-/workspace/cache/evidence}/d6/t4-alu"
mkdir -p "$OUT"

test -f "$LIB" || { echo "Missing Nangate45 liberty at $LIB" >&2; exit 2; }

echo "width,mode,cells,area_um2,delay_ps,equiv_vectors,mismatches" > "$OUT/alu_summary.csv"

for W in 4 8 16 32; do
  for M in direct shared; do
    mkdir -p "$OUT/${W}_${M}"
    cd "$NPC_DIR/chisel"
    PATH="/workspace/cache/llvm-firtool/1.160.0/bin:$PATH" \
      COURSIER_REPOSITORIES=https://repo.maven.apache.org/maven2 \
      java -XX:ActiveProcessorCount=2 -Xmx1400m \
        -Dsbt.repository.config="$NPC_DIR/chisel/repositories" \
        -Dsbt.override.build.repos=true -Dsbt.log.noformat=true \
        -jar /workspace/cache/e4-tools/sbt-launch.jar \
        "runMain npc.Generate alu $OUT/${W}_${M} $W $M" > "$OUT/${W}_${M}/gen.log" 2>&1
    cd "$NPC_DIR"
    cat > "$OUT/${W}_${M}/synth.ys" <<EOF
read_verilog -sv $OUT/${W}_${M}/NpcAlu.sv
hierarchy -check -top NpcAlu
synth -top NpcAlu -flatten
dfflibmap -liberty $LIB
abc -D 2000 -liberty $LIB
opt_clean -purge
tee -o $OUT/${W}_${M}/stat.txt stat -liberty $LIB
write_verilog -noattr -noexpr -nohex -nodec $OUT/${W}_${M}/netlist.v
EOF
    yosys -q -l "$OUT/${W}_${M}/yosys.log" -s "$OUT/${W}_${M}/synth.ys"
  done

  # Functional equivalence (4-bit exhaustive 2560 vectors; 8/16/32 directed + 10000 random)
  cat > "$OUT/tb_equiv_${W}.v" <<EOF
module tb_equiv;
  reg [${W}-1:0] a, b;
  reg [3:0] op;
  wire [${W}-1:0] y_d, y_s;
  NpcAlu_direct u_d(.a(a), .b(b), .op(op), .y(y_d));
  NpcAlu_shared u_s(.a(a), .b(b), .op(op), .y(y_s));
  integer i, j, k, cnt, mis;
  reg [31:0] rng;
  initial begin
    cnt = 0; mis = 0; rng = 32'h12345678 ^ ${W};
    if (${W} == 4) begin
      for (i = 0; i < 16; i = i + 1)
        for (j = 0; j < 16; j = j + 1)
          for (k = 0; k < 10; k = k + 1) begin
            a = i[3:0]; b = j[3:0]; op = k[3:0]; #1;
            cnt = cnt + 1;
            if (y_d !== y_s) begin mis = mis + 1; \$display("MIS W=4 a=%x b=%x op=%d d=%x s=%x", a, b, op, y_d, y_s); end
          end
    end else begin
      for (i = 0; i < 10000; i = i + 1) begin
        rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5); a = rng[${W}-1:0];
        rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5); b = rng[${W}-1:0];
        op = i % 10; #1;
        cnt = cnt + 1;
        if (y_d !== y_s) begin mis = mis + 1; if (mis < 10) \$display("MIS W=${W} a=%x b=%x op=%d d=%x s=%x", a, b, op, y_d, y_s); end
      end
      // Corner vectors
      for (k = 0; k < 10; k = k + 1) begin
        a = {${W}{1'b0}}; b = {${W}{1'b0}}; op = k[3:0]; #1; cnt = cnt + 1; if (y_d !== y_s) mis = mis + 1;
        a = {1'b1, {(${W}-1){1'b0}}}; b = {1'b0, {(${W}-1){1'b1}}}; op = k[3:0]; #1; cnt = cnt + 1; if (y_d !== y_s) mis = mis + 1;
        a = {${W}{1'b1}}; b = 1; op = k[3:0]; #1; cnt = cnt + 1; if (y_d !== y_s) mis = mis + 1;
        a = {1'b1, {(${W}-1){1'b0}}}; b = ${W}-1; op = k[3:0]; #1; cnt = cnt + 1; if (y_d !== y_s) mis = mis + 1;
      end
    end
    \$display("ALU_EQUIV W=${W} vectors=%0d mismatches=%0d", cnt, mis);
    if (mis != 0) \$fatal(1, "ALU mismatch!");
    \$finish;
  end
endmodule
EOF
  sed 's/module NpcAlu(/module NpcAlu_direct(/' "$OUT/${W}_direct/NpcAlu.sv" > "$OUT/alu_d_${W}.sv"
  sed 's/module NpcAlu(/module NpcAlu_shared(/' "$OUT/${W}_shared/NpcAlu.sv" > "$OUT/alu_s_${W}.sv"
  iverilog -g2012 -o "$OUT/equiv_${W}.vvp" "$OUT/alu_d_${W}.sv" "$OUT/alu_s_${W}.sv" "$OUT/tb_equiv_${W}.v"
  vvp "$OUT/equiv_${W}.vvp" | tee "$OUT/equiv_${W}.log"
  VEC=$(sed -nE 's/.*vectors=([0-9]+).*/\1/p' "$OUT/equiv_${W}.log")
  MIS=$(sed -nE 's/.*mismatches=([0-9]+).*/\1/p' "$OUT/equiv_${W}.log")
  test "$MIS" -eq 0

  for M in direct shared; do
    CELLS=$(sed -nE 's/^[[:space:]]*Number of cells:[[:space:]]*([0-9]+).*/\1/p' "$OUT/${W}_${M}/stat.txt" | tail -n 1)
    AREA=$(sed -nE 's/.*Chip area for module .*: ([0-9.]+).*/\1/p' "$OUT/${W}_${M}/stat.txt" | tail -n 1)
    DLY=$(sed -nE 's/.*Delay[[:space:]]*=[[:space:]]*([0-9.]+)[[:space:]]*ps.*/\1/p' "$OUT/${W}_${M}/yosys.log" | tail -n 1)
    echo "${W},${M},${CELLS:-0},${AREA:-0},${DLY:-0},${VEC},${MIS}" >> "$OUT/alu_summary.csv"
  done
done

cat "$OUT/alu_summary.csv"
echo "D6_T4_ALU_STUDY PASS"
