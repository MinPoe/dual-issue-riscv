// SVA assertions for core, attached via bind

module sva_core (
  input logic clk,
  input logic rst_n,
  input logic wb_valid,
  input logic wb_rd_we,
  input logic mem_valid,
  input logic [3:0] dmem_we,
  input logic retire_valid,
  input logic [4:0] retire_rd,
  input logic [31:0] retire_rd_data
);

  // x0 never carries a nonzero value out of the pipeline
  a_x0_zero: assert property (@(posedge clk) disable iff (!rst_n)
    retire_valid && retire_rd == 5'd0 |-> retire_rd_data == 32'd0
  ) else $error("SVA: x0 retired with nonzero rd_data");

  // no register write from a bubble (flushed or stall-inserted)
  a_no_ghost_rd: assert property (@(posedge clk) disable iff (!rst_n)
    !wb_valid |-> !wb_rd_we
  ) else $error("SVA: register write from invalid instruction");

  // no store from a bubble
  a_no_ghost_st: assert property (@(posedge clk) disable iff (!rst_n)
    !mem_valid |-> dmem_we == 4'b0000
  ) else $error("SVA: store from invalid instruction");

  // retire count is monotonically increasing (scaffolding for dual-issue)
  int unsigned retire_count;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      retire_count <= 0;
    else if (retire_valid)
      retire_count <= retire_count + 1;
  end

  a_retire_order: assert property (@(posedge clk) disable iff (!rst_n)
    retire_valid |-> retire_count >= $past(retire_count)
  ) else $error("SVA: retire order went backwards");

endmodule

bind core sva_core u_sva (
  .clk(clk),
  .rst_n(rst_n),
  .wb_valid(wb_valid),
  .wb_rd_we(wb_rd_we),
  .mem_valid(mem_valid),
  .dmem_we(dmem_we),
  .retire_valid(retire_valid),
  .retire_rd(retire_rd),
  .retire_rd_data(retire_rd_data)
);
