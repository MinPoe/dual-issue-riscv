// DE1-SoC top-level wrapper
// KEY[0] = reset (active low), SW[2:0] selects counter on HEX display
// LEDR[0] = PLL locked, LEDR[1] = core running, LEDR[2] = halted

module top (
  input  logic CLOCK_50,
  input  logic [3:0] KEY,
  input  logic [9:0] SW,
  output logic [9:0] LEDR,
  output logic [6:0] HEX0,
  output logic [6:0] HEX1,
  output logic [6:0] HEX2,
  output logic [6:0] HEX3,
  output logic [6:0] HEX4,
  output logic [6:0] HEX5
);

  logic clk, locked;
  logic rst_n;

  pll u_pll (
    .refclk(CLOCK_50),
    .outclk(clk),
    .locked(locked)
  );

  /* halt: freeze core when program writes to tohost (0x80010000) */

  logic halt;
  logic core_rst_n;

  assign core_rst_n = KEY[0] & locked;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      halt <= 1'b0;

    else if (retire_valid && retire_mem_addr == 32'h8001_0000)
      halt <= 1'b1;
  end

  assign rst_n = KEY[0] & locked;


  /* instruction memory (banked M10K for dual-issue fetch) */
  // split into even/odd hex files so Quartus can infer M10K directly

  logic [31:0] imem_addr, imem_rdata_lo, imem_rdata_hi;
  logic [31:0] imem_even [0:4095];
  logic [31:0] imem_odd  [0:4095];

  initial $readmemh("program_even.hex", imem_even);
  initial $readmemh("program_odd.hex", imem_odd);

  always_ff @(posedge clk) begin
    imem_rdata_lo <= imem_even[imem_addr[14:3]];
    imem_rdata_hi <= imem_odd[imem_addr[14:3]];
  end


  /* data memory (LUT RAM, combinational read) */

  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0] dmem_we;
  logic [31:0] dmem [0:1023];

  assign dmem_rdata = dmem[dmem_addr[11:2]];

  always_ff @(posedge clk) begin
    if (dmem_we[0]) dmem[dmem_addr[11:2]][7:0] <= dmem_wdata[7:0];
    if (dmem_we[1]) dmem[dmem_addr[11:2]][15:8] <= dmem_wdata[15:8];
    if (dmem_we[2]) dmem[dmem_addr[11:2]][23:16] <= dmem_wdata[23:16];
    if (dmem_we[3]) dmem[dmem_addr[11:2]][31:24] <= dmem_wdata[31:24];
  end


  /* core */

  logic retire_valid;
  logic [31:0] retire_pc, retire_insn, retire_rd_data, retire_mem_addr, retire_mem_data;
  logic [4:0] retire_rd;
  logic retire1_valid;
  logic [31:0] retire1_pc, retire1_insn, retire1_rd_data;
  logic [4:0] retire1_rd;
  logic [31:0] cnt_cycle, cnt_instret, cnt_load_use, cnt_flush, cnt_fetch_empty;
  logic [31:0] cnt_dual, cnt_pair_hazard, cnt_div_stall;

  core u_core (
    .clk(clk),
    .rst_n(core_rst_n),
    .halt(halt),
    .imem_addr(imem_addr),
    .imem_rdata_lo(imem_rdata_lo),
    .imem_rdata_hi(imem_rdata_hi),
    .dmem_addr(dmem_addr),
    .dmem_wdata(dmem_wdata),
    .dmem_we(dmem_we),
    .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid),
    .retire_pc(retire_pc),
    .retire_insn(retire_insn),
    .retire_rd(retire_rd),
    .retire_rd_data(retire_rd_data),
    .retire_mem_addr(retire_mem_addr),
    .retire_mem_data(retire_mem_data),
    .retire1_valid(retire1_valid),
    .retire1_pc(retire1_pc),
    .retire1_insn(retire1_insn),
    .retire1_rd(retire1_rd),
    .retire1_rd_data(retire1_rd_data),
    .cnt_cycle(cnt_cycle),
    .cnt_instret(cnt_instret),
    .cnt_load_use(cnt_load_use),
    .cnt_flush(cnt_flush),
    .cnt_fetch_empty(cnt_fetch_empty),
    .cnt_dual(cnt_dual),
    .cnt_pair_hazard(cnt_pair_hazard),
    .cnt_div_stall(cnt_div_stall)
  );


  /* counter display - SW[2:0] selects which counter */

  logic [31:0] display_val;

  always_comb begin
    case (SW[2:0])
      3'd0: display_val = cnt_cycle;
      3'd1: display_val = cnt_instret;
      3'd2: display_val = cnt_load_use;
      3'd3: display_val = cnt_flush;
      3'd4: display_val = cnt_fetch_empty;
      3'd5: display_val = cnt_dual;
      3'd6: display_val = cnt_pair_hazard;
      3'd7: display_val = cnt_div_stall;
    endcase
  end

  hex_display u_hex0 (.val(display_val[3:0]),   .seg(HEX0));
  hex_display u_hex1 (.val(display_val[7:4]),   .seg(HEX1));
  hex_display u_hex2 (.val(display_val[11:8]),  .seg(HEX2));
  hex_display u_hex3 (.val(display_val[15:12]), .seg(HEX3));
  hex_display u_hex4 (.val(display_val[19:16]), .seg(HEX4));
  hex_display u_hex5 (.val(display_val[23:20]), .seg(HEX5));


  /* LEDs */

  assign LEDR[0] = locked;
  assign LEDR[1] = retire_valid;
  assign LEDR[2] = halt;
  assign LEDR[9:3] = 7'd0;

endmodule
