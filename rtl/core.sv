// scalar 5-stage RISC-V pipeline (RV32I)
// IF → ID → EX → MEM → WB
// instruction memory is synchronous (M10K): address captured at posedge,
// data available one cycle later

module core (
  input logic clk,
  input logic rst_n,

  // instruction memory
  output logic [31:0] imem_addr,
  input logic [31:0] imem_rdata,

  // data memory
  output logic [31:0] dmem_addr,
  output logic [31:0] dmem_wdata,
  output logic [3:0] dmem_we,
  input logic [31:0] dmem_rdata,

  // retire trace
  output logic retire_valid,
  output logic [31:0] retire_pc,
  output logic [31:0] retire_insn,
  output logic [4:0] retire_rd,
  output logic [31:0] retire_rd_data,
  output logic [31:0] retire_mem_addr,
  output logic [31:0] retire_mem_data
);


  /* IF stage */

  // fetch_pc drives M10K address; imem_rdata holds the result
  // one cycle later. if_pc tracks which PC that belongs to

  logic [31:0] fetch_pc;

  assign imem_addr = fetch_pc;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      fetch_pc <= 32'h8000_0000;

    else
      fetch_pc <= fetch_pc + 32'd4;
  end


  /* IF/ID boundary */

  // M10K's internal register acts as the pipeline register for the
  // instruction. if_pc is the matching PC, delayed one cycle from
  // fetch_pc. if_valid is 0 for the one-cycle bubble after reset
  // (M10K hasn't output anything yet)

  logic if_valid;
  logic [31:0] if_pc;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      if_valid <= 1'b0;
      if_pc <= 32'd0;
    end

    else begin
      if_valid <= 1'b1;
      if_pc <= fetch_pc;
    end
  end


  /* ID/EX register */

  // ID stage is combinational: decode and register read happen between
  // imem_rdata and this register

  logic ex_valid;
  logic [31:0] ex_pc;
  logic [31:0] ex_insn;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ex_valid <= 1'b0;
      ex_pc <= 32'd0;
      ex_insn <= 32'd0;
    end

    else begin
      ex_valid <= if_valid;
      ex_pc <= if_pc;
      ex_insn <= imem_rdata;
    end
  end


  /* EX/MEM register */

  logic mem_valid;
  logic [31:0] mem_pc;
  logic [31:0] mem_insn;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mem_valid <= 1'b0;
      mem_pc <= 32'd0;
      mem_insn <= 32'd0;
    end

    else begin
      mem_valid <= ex_valid;
      mem_pc <= ex_pc;
      mem_insn <= ex_insn;
    end
  end


  /* MEM/WB register */

  logic wb_valid;
  logic [31:0] wb_pc;
  logic [31:0] wb_insn;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wb_valid <= 1'b0;
      wb_pc <= 32'd0;
      wb_insn <= 32'd0;
    end

    else begin
      wb_valid <= mem_valid;
      wb_pc <= mem_pc;
      wb_insn <= mem_insn;
    end
  end


  /* retire trace */

  assign retire_valid = wb_valid;
  assign retire_pc = wb_pc;
  assign retire_insn = wb_insn;
  assign retire_rd = 5'd0;
  assign retire_rd_data = 32'd0;
  assign retire_mem_addr = 32'd0;
  assign retire_mem_data = 32'd0;


  /* unused for now */

  assign dmem_addr = 32'd0;
  assign dmem_wdata = 32'd0;
  assign dmem_we = 4'd0;

endmodule
