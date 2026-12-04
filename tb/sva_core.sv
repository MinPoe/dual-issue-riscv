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
  input logic [31:0] ex_result,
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
  input logic issue_valid,
  input logic issue_valid_1,
  input logic raw_hazard,
  input logic waw_hazard,
  input logic load_use_1,
  input logic id1_alu_only,
  input logic id_branch,
  input logic id_jal,
  input logic id_jalr,
  input logic [2:0] fb_count,

  // counters
  input logic [31:0] cnt_cycle,
  input logic [31:0] cnt_instret,
  input logic [31:0] cnt_load_use,
  input logic [31:0] cnt_flush,
  input logic [31:0] cnt_fetch_empty,
  input logic [31:0] cnt_dual,
  input logic [31:0] cnt_pair_hazard,
  input logic [31:0] cnt_div_stall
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


  /* issue rules (section 5) */

  // rule 2: lane 1 only issues ALU ops
  a_lane1_alu_only: assert property (@(posedge clk) disable iff (!rst_n)
    issue_valid_1 |-> id1_alu_only
  ) else $error("SVA: lane 1 issued non-ALU instruction");

  // rule 3: no dual-issue with branch/jump in lane 0
  a_no_dual_branch: assert property (@(posedge clk) disable iff (!rst_n)
    issue_valid_1 |-> !(id_branch || id_jal || id_jalr)
  ) else $error("SVA: dual-issue with branch/jump in lane 0");

  // rule 4: no dual-issue when RAW hazard
  a_no_dual_raw: assert property (@(posedge clk) disable iff (!rst_n)
    issue_valid_1 |-> !raw_hazard
  ) else $error("SVA: dual-issue despite RAW hazard");

  // rule 5: no dual-issue when WAW hazard
  a_no_dual_waw: assert property (@(posedge clk) disable iff (!rst_n)
    issue_valid_1 |-> !waw_hazard
  ) else $error("SVA: dual-issue despite WAW hazard");

  // rule 6: no dual-issue when lane 1 has load-use dependency
  a_no_dual_load_use_1: assert property (@(posedge clk) disable iff (!rst_n)
    issue_valid_1 |-> !load_use_1
  ) else $error("SVA: dual-issue despite lane 1 load-use hazard");


  /* forwarding priority: EX1 > EX0 > MEM when all match */

  logic [31:0] ex_fwd_val;
  assign ex_fwd_val = (ex_jal || ex_jalr) ? ex_link_pc : ex_result;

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
    cnt_instret + 32'd2 * (cnt_load_use + cnt_flush + cnt_fetch_empty + cnt_div_stall)
    + cnt_pair_hazard == cnt_cycle * 32'd2
  ) else $error("SVA: counter sum check failed");


  /* cover properties: each hazard row x lane combination */

  // H1: EX0->ID0 forwarding
  c_fwd_ex0_id0_rs1: cover property (@(posedge clk) disable iff (!rst_n)
    ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr);

  c_fwd_ex0_id0_rs2: cover property (@(posedge clk) disable iff (!rst_n)
    ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == id_rs2_addr);

  // H1: MEM0->ID0 forwarding (without EX0 or EX1 conflict)
  c_fwd_mem0_id0_rs1: cover property (@(posedge clk) disable iff (!rst_n)
    mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == rf_rs1_addr
    && !(ex_rd_we && ex_rd_addr == rf_rs1_addr)
    && !(ex1_rd_we && ex1_rd_addr == rf_rs1_addr));

  // H1: EX1->ID0 cross-lane forwarding
  c_fwd_ex1_id0_rs1: cover property (@(posedge clk) disable iff (!rst_n)
    ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == rf_rs1_addr);

  // H1: EX0 and MEM0 both forward to same source (priority case)
  c_fwd_priority: cover property (@(posedge clk) disable iff (!rst_n)
    ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr
    && mem_rd_we && mem_rd_addr == rf_rs1_addr);

  // H1: EX1 and EX0 both forward (EX1 wins)
  c_fwd_ex1_beats_ex0: cover property (@(posedge clk) disable iff (!rst_n)
    ex1_rd_we && ex1_rd_addr != 5'd0
    && ex_rd_we && ex_rd_addr == ex1_rd_addr
    && ex1_rd_addr == rf_rs1_addr);

  // H2: load-use stall (lane 0)
  c_load_use: cover property (@(posedge clk) disable iff (!rst_n) stall);

  // H5: RAW within pair blocks dual-issue
  c_pair_raw: cover property (@(posedge clk) disable iff (!rst_n)
    issue_valid && fb_count > 3'd1 && raw_hazard && !can_dual_issue);

  // H6: WAW within pair blocks dual-issue
  c_pair_waw: cover property (@(posedge clk) disable iff (!rst_n)
    issue_valid && fb_count > 3'd1 && waw_hazard && !can_dual_issue);

  // H6: x0 WAW should not block (both rd = x0)
  // covered implicitly - if both write x0, rd_we is false for both

  // H8: structural - non-ALU in lane 1 position blocks dual-issue
  c_structural: cover property (@(posedge clk) disable iff (!rst_n)
    issue_valid && fb_count > 3'd1 && !id1_alu_only && !can_dual_issue);

  // H8: lane 1 load-use blocks dual-issue
  c_load_use_1: cover property (@(posedge clk) disable iff (!rst_n)
    issue_valid && fb_count > 3'd1 && load_use_1 && !can_dual_issue);

  // H9: flush from taken branch
  c_flush_branch: cover property (@(posedge clk) disable iff (!rst_n)
    ex_valid && ex_branch && ex_branch_taken);

  // H9: flush from JAL
  c_flush_jal: cover property (@(posedge clk) disable iff (!rst_n)
    ex_valid && ex_jal);

  // H9: flush from JALR
  c_flush_jalr: cover property (@(posedge clk) disable iff (!rst_n)
    ex_valid && ex_jalr);

  // H9: branch in lane 0 blocks lane 1
  c_branch_blocks_dual: cover property (@(posedge clk) disable iff (!rst_n)
    issue_valid && fb_count > 3'd1 && (id_branch || id_jal || id_jalr)
    && !can_dual_issue);

  // dual-issue happened
  c_dual_issue: cover property (@(posedge clk) disable iff (!rst_n)
    can_dual_issue);

  // dual-issue with both lanes retiring
  c_dual_retire: cover property (@(posedge clk) disable iff (!rst_n)
    wb_valid && wb1_valid);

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
  .ex_result(ex_result),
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
  .issue_valid(issue_valid),
  .issue_valid_1(issue_valid_1),
  .raw_hazard(raw_hazard),
  .waw_hazard(waw_hazard),
  .load_use_1(load_use_1),
  .id1_alu_only(id1_alu_only),
  .id_branch(id_branch),
  .id_jal(id_jal),
  .id_jalr(id_jalr),
  .fb_count(fb_count),
  .cnt_cycle(cnt_cycle),
  .cnt_instret(cnt_instret),
  .cnt_load_use(cnt_load_use),
  .cnt_flush(cnt_flush),
  .cnt_fetch_empty(cnt_fetch_empty),
  .cnt_dual(cnt_dual),
  .cnt_pair_hazard(cnt_pair_hazard),
  .cnt_div_stall(cnt_div_stall)
);
