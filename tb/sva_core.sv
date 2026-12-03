// SVA assertions for dual-issue core, attached via bind

module sva_core (
  input logic clk,
  input logic rst_n,
  input logic wb_valid,
  input logic wb_rd_we,
  input logic wb1_valid,
  input logic wb1_rd_we,
  input logic mem_valid,
  input logic [3:0] dmem_we,
  input logic retire_valid,
  input logic [4:0] retire_rd,
  input logic [31:0] retire_rd_data,
  input logic retire1_valid,
  input logic [4:0] retire1_rd,
  input logic [31:0] retire1_rd_data,

  // forwarding signals
  input logic ex_rd_we,
  input logic [4:0] ex_rd_addr,
  input logic [31:0] ex_alu_result,
  input logic [31:0] ex_link_pc,
  input logic ex_jal,
  input logic ex_jalr,
  input logic ex1_rd_we,
  input logic [4:0] ex1_rd_addr,
  input logic [31:0] ex1_alu_result,
  input logic mem_rd_we,
  input logic [4:0] mem_rd_addr,
  input logic [4:0] rf_rs1_addr,
  input logic [4:0] id_rs2_addr,
  input logic [31:0] id_rs1_fwd,
  input logic [31:0] id_rs2_fwd,

  // hazard signals
  input logic stall,
  input logic flush,
  input logic ex_valid,
  input logic ex_branch,
  input logic ex_branch_taken,
  input logic can_dual_issue,

  // counters
  input logic [31:0] cnt_cycle,
  input logic [31:0] cnt_instret,
  input logic [31:0] cnt_load_use,
  input logic [31:0] cnt_flush,
  input logic [31:0] cnt_fetch_empty,
  input logic [31:0] cnt_dual,
  input logic [31:0] cnt_pair_hazard
);

  // x0 never carries a nonzero value out of the pipeline (lane 0)
  a_x0_zero: assert property (@(posedge clk) disable iff (!rst_n)
    retire_valid && retire_rd == 5'd0 |-> retire_rd_data == 32'd0
  ) else $error("SVA: x0 retired with nonzero rd_data (lane 0)");

  // x0 never carries a nonzero value out of the pipeline (lane 1)
  a_x0_zero_1: assert property (@(posedge clk) disable iff (!rst_n)
    retire1_valid && retire1_rd == 5'd0 |-> retire1_rd_data == 32'd0
  ) else $error("SVA: x0 retired with nonzero rd_data (lane 1)");

  // no register write from a bubble (lane 0)
  a_no_ghost_rd: assert property (@(posedge clk) disable iff (!rst_n)
    !wb_valid |-> !wb_rd_we
  ) else $error("SVA: register write from invalid instruction (lane 0)");

  // no register write from a bubble (lane 1)
  a_no_ghost_rd_1: assert property (@(posedge clk) disable iff (!rst_n)
    !wb1_valid |-> !wb1_rd_we
  ) else $error("SVA: register write from invalid instruction (lane 1)");

  // no store from a bubble
  a_no_ghost_st: assert property (@(posedge clk) disable iff (!rst_n)
    !mem_valid |-> dmem_we == 4'b0000
  ) else $error("SVA: store from invalid instruction");

  // lane 1 can't retire without lane 0 (lane 1 only issues with lane 0)
  a_lane1_needs_lane0: assert property (@(posedge clk) disable iff (!rst_n)
    wb1_valid |-> wb_valid
  ) else $error("SVA: lane 1 retired without lane 0");


  /* forwarding priority: EX1 > EX0 > MEM when all match */

  logic [31:0] ex_fwd_val;
  assign ex_fwd_val = (ex_jal || ex_jalr) ? ex_link_pc : ex_alu_result;

  // rs1: if EX0 and MEM both forward (and EX1 does not), EX0 must win
  a_fwd_pri_rs1: assert property (@(posedge clk) disable iff (!rst_n)
    (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr &&
     mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == rf_rs1_addr &&
     !(ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == rf_rs1_addr))
    |-> id_rs1_fwd == ex_fwd_val
  ) else $error("SVA: forwarding priority wrong for rs1");

  // rs2: same check
  a_fwd_pri_rs2: assert property (@(posedge clk) disable iff (!rst_n)
    (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == id_rs2_addr &&
     mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == id_rs2_addr &&
     !(ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == id_rs2_addr))
    |-> id_rs2_fwd == ex_fwd_val
  ) else $error("SVA: forwarding priority wrong for rs2");

  // EX1 beats everything when it matches
  a_fwd_ex1_pri_rs1: assert property (@(posedge clk) disable iff (!rst_n)
    (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == rf_rs1_addr)
    |-> id_rs1_fwd == ex1_alu_result
  ) else $error("SVA: EX1 forwarding not highest priority for rs1");

  a_fwd_ex1_pri_rs2: assert property (@(posedge clk) disable iff (!rst_n)
    (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == id_rs2_addr)
    |-> id_rs2_fwd == ex1_alu_result
  ) else $error("SVA: EX1 forwarding not highest priority for rs2");


  /* counter invariant: 2 slots per cycle */
  // when lane 0 is lost, both slots are lost (counts double)
  // when lane 0 issues but lane 1 can't, pair_hazard accounts for the lane 1 slot

  a_counter_sum: assert property (@(posedge clk) disable iff (!rst_n)
    cnt_instret + 32'd2 * (cnt_load_use + cnt_flush + cnt_fetch_empty) + cnt_pair_hazard
    == cnt_cycle * 32'd2
  ) else $error("SVA: counter sum check failed");


  /* cover properties: verify each hazard/forwarding path is exercised */

  // EX0->ID forwarding
  c_fwd_ex_rs1: cover property (@(posedge clk) disable iff (!rst_n)
    ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr);

  c_fwd_ex_rs2: cover property (@(posedge clk) disable iff (!rst_n)
    ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == id_rs2_addr);

  // MEM->ID forwarding
  c_fwd_mem_rs1: cover property (@(posedge clk) disable iff (!rst_n)
    mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == rf_rs1_addr
    && !(ex_rd_we && ex_rd_addr == rf_rs1_addr));

  c_fwd_mem_rs2: cover property (@(posedge clk) disable iff (!rst_n)
    mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == id_rs2_addr
    && !(ex_rd_we && ex_rd_addr == id_rs2_addr));

  // EX1->ID forwarding (cross-lane)
  c_fwd_ex1_rs1: cover property (@(posedge clk) disable iff (!rst_n)
    ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == rf_rs1_addr);

  // EX and MEM both forward to same source (priority case)
  c_fwd_priority: cover property (@(posedge clk) disable iff (!rst_n)
    ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr
    && mem_rd_we && mem_rd_addr == rf_rs1_addr);

  // load-use stall
  c_load_use: cover property (@(posedge clk) disable iff (!rst_n) stall);

  // flush from taken branch
  c_flush_branch: cover property (@(posedge clk) disable iff (!rst_n)
    ex_valid && ex_branch && ex_branch_taken);

  // flush from JAL
  c_flush_jal: cover property (@(posedge clk) disable iff (!rst_n)
    ex_valid && ex_jal);

  // flush from JALR
  c_flush_jalr: cover property (@(posedge clk) disable iff (!rst_n)
    ex_valid && ex_jalr);

  // dual-issue happened
  c_dual_issue: cover property (@(posedge clk) disable iff (!rst_n)
    can_dual_issue);

endmodule

bind core sva_core u_sva (
  .clk(clk),
  .rst_n(rst_n),
  .wb_valid(wb_valid),
  .wb_rd_we(wb_rd_we),
  .wb1_valid(wb1_valid),
  .wb1_rd_we(wb1_rd_we),
  .mem_valid(mem_valid),
  .dmem_we(dmem_we),
  .retire_valid(retire_valid),
  .retire_rd(retire_rd),
  .retire_rd_data(retire_rd_data),
  .retire1_valid(retire1_valid),
  .retire1_rd(retire1_rd),
  .retire1_rd_data(retire1_rd_data),
  .ex_rd_we(ex_rd_we),
  .ex_rd_addr(ex_rd_addr),
  .ex_alu_result(ex_alu_result),
  .ex_link_pc(ex_link_pc),
  .ex_jal(ex_jal),
  .ex_jalr(ex_jalr),
  .ex1_rd_we(ex1_rd_we),
  .ex1_rd_addr(ex1_rd_addr),
  .ex1_alu_result(ex1_alu_result),
  .mem_rd_we(mem_rd_we),
  .mem_rd_addr(mem_rd_addr),
  .rf_rs1_addr(rf_rs1_addr),
  .id_rs2_addr(id_rs2_addr),
  .id_rs1_fwd(id_rs1_fwd),
  .id_rs2_fwd(id_rs2_fwd),
  .stall(stall),
  .flush(flush),
  .ex_valid(ex_valid),
  .ex_branch(ex_branch),
  .ex_branch_taken(ex_branch_taken),
  .can_dual_issue(can_dual_issue),
  .cnt_cycle(cnt_cycle),
  .cnt_instret(cnt_instret),
  .cnt_load_use(cnt_load_use),
  .cnt_flush(cnt_flush),
  .cnt_fetch_empty(cnt_fetch_empty),
  .cnt_dual(cnt_dual),
  .cnt_pair_hazard(cnt_pair_hazard)
);
