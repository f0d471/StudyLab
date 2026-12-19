`ifndef SYNTHESIS
import "DPI-C" function int npc_imem_read(input int addr, output int fault);
import "DPI-C" function int npc_dmem_read(input int addr, input byte mask, input longint unsigned cycle_id, output int fault);
import "DPI-C" function int npc_dmem_check_write(input int addr, input int wdata, input byte mask, input longint unsigned cycle_id);
import "DPI-C" function void npc_dmem_write(input int addr, input int wdata, input byte mask, input longint unsigned cycle_id);
`endif

module SimMemBridge(
  input  logic        clock,
  input  logic        reset,
  input  logic [63:0] cycle_id,
  input  logic        imem_valid,
  input  logic [31:0] imem_addr,
  output logic [31:0] imem_inst,
  output logic        imem_fault,
  input  logic        dmem_valid,
  input  logic        dmem_write,
  input  logic [31:0] dmem_addr,
  input  logic [3:0]  dmem_mask,
  input  logic [31:0] dmem_wdata,
  output logic [31:0] dmem_rdata,
  output logic        dmem_fault
);
`ifndef SYNTHESIS
  always @(reset or cycle_id or imem_valid or imem_addr or dmem_valid or dmem_write or dmem_addr or dmem_mask or dmem_wdata) begin
    int ifault;
    int dfault;
    imem_inst  = 32'd0;
    imem_fault = 1'b0;
    dmem_rdata = 32'd0;
    dmem_fault = 1'b0;
    ifault = 0;
    dfault = 0;
    if (!reset && imem_valid) begin
      imem_inst  = npc_imem_read(imem_addr, ifault);
      imem_fault = (ifault != 0);
    end
    if (!reset && dmem_valid) begin
      if (!dmem_write) begin
        dmem_rdata = npc_dmem_read(dmem_addr, {4'b0, dmem_mask}, cycle_id, dfault);
        dmem_fault = (dfault != 0);
      end else begin
        dfault = npc_dmem_check_write(dmem_addr, dmem_wdata, {4'b0, dmem_mask}, cycle_id);
        dmem_fault = (dfault != 0);
      end
    end
  end

  // Sole writer to guest PMEM and MMIO devices: rising edge of clock only.
  always @(posedge clock) begin
    if (!reset && dmem_valid && dmem_write && !dmem_fault) begin
      npc_dmem_write(dmem_addr, dmem_wdata, {4'b0, dmem_mask}, cycle_id);
    end
  end
`else
  assign imem_inst  = 32'd0;
  assign imem_fault = 1'b0;
  assign dmem_rdata = 32'd0;
  assign dmem_fault = 1'b0;
`endif
endmodule
