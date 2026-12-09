// dual-issue RISC-V pipeline (RV32IM + minimal Zicsr)
// IF → ID → EX → MEM → WB, two lanes
// lane 0: all ops; lane 1: ALU-only (R, I, LUI, AUIPC)
// banked instruction memory (even/odd word) for dual-issue fetch

module core (
  input logic clk,
  input logic rst_n,
  input logic halt,

  // instruction memory (banked: even/odd word of aligned pair)
  output logic [31:0] imem_addr,
  input logic [31:0] imem_rdata_lo,
  input logic [31:0] imem_rdata_hi,

  // data memory
  output logic [31:0] dmem_addr,
  output logic [31:0] dmem_wdata,
  output logic [3:0] dmem_we,
  input logic [31:0] dmem_rdata,

  // retire trace (lane 0)
  output logic retire_valid,
  output logic [31:0] retire_pc,
  output logic [31:0] retire_insn,
  output logic [4:0] retire_rd,
  output logic [31:0] retire_rd_data,
  output logic [31:0] retire_mem_addr,
  output logic [31:0] retire_mem_data,

  // retire trace (lane 1)
  output logic retire1_valid,
  output logic [31:0] retire1_pc,
  output logic [31:0] retire1_insn,
  output logic [4:0] retire1_rd,
  output logic [31:0] retire1_rd_data,

  // performance counters
  output logic [31:0] cnt_cycle,
  output logic [31:0] cnt_instret,
  output logic [31:0] cnt_load_use,
  output logic [31:0] cnt_flush,
  output logic [31:0] cnt_fetch_empty,
  output logic [31:0] cnt_dual,
  output logic [31:0] cnt_pair_hazard,
  output logic [31:0] cnt_div_stall
);

  // RV32I opcodes
  localparam logic [6:0] OP_ALU_R = 7'b0110011;
  localparam logic [6:0] OP_ALU_I = 7'b0010011;
  localparam logic [6:0] OP_LUI = 7'b0110111;
  localparam logic [6:0] OP_AUIPC = 7'b0010111;
  localparam logic [6:0] OP_LOAD = 7'b0000011;
  localparam logic [6:0] OP_STORE = 7'b0100011;
  localparam logic [6:0] OP_BRANCH = 7'b1100011;
  localparam logic [6:0] OP_JAL = 7'b1101111;
  localparam logic [6:0] OP_JALR = 7'b1100111;
  localparam logic [6:0] OP_SYSTEM = 7'b1110011;

  // CSR addresses - read-only info
  localparam logic [11:0] CSR_MISA = 12'h301;

  // CSR addresses - writable trap registers
  localparam logic [11:0] CSR_MSTATUS = 12'h300;
  localparam logic [11:0] CSR_MIE = 12'h304;
  localparam logic [11:0] CSR_MTVEC = 12'h305;
  localparam logic [11:0] CSR_MSCRATCH = 12'h340;
  localparam logic [11:0] CSR_MEPC = 12'h341;
  localparam logic [11:0] CSR_MCAUSE = 12'h342;
  localparam logic [11:0] CSR_MTVAL = 12'h343;
  localparam logic [11:0] CSR_MIP = 12'h344;

  // CSR addresses - read-only performance counters
  localparam logic [11:0] CSR_MCYCLE = 12'hB00;
  localparam logic [11:0] CSR_MINSTRET = 12'hB02;
  localparam logic [11:0] CSR_MHPMCNT3 = 12'hB03;  // load_use
  localparam logic [11:0] CSR_MHPMCNT4 = 12'hB04;  // flush
  localparam logic [11:0] CSR_MHPMCNT5 = 12'hB05;  // fetch_empty
  localparam logic [11:0] CSR_MHPMCNT6 = 12'hB06;  // dual
  localparam logic [11:0] CSR_MHPMCNT7 = 12'hB07;  // pair_hazard
  localparam logic [11:0] CSR_MHPMCNT8 = 12'hB08;  // div_stall
  localparam logic [11:0] CSR_MCYCLEH = 12'hB80;
  localparam logic [11:0] CSR_MINSTRETH = 12'hB82;
  // high halves of hpmcounters return 0 (32-bit counters)

  typedef enum logic [3:0] {
    ALU_ADD, ALU_SUB, ALU_AND, ALU_OR, ALU_XOR,
    ALU_SLT, ALU_SLTU, ALU_SLL, ALU_SRL, ALU_SRA
  } alu_op_e;


  /* fetch stage - pair-aligned, +8 per cycle */

  logic [31:0] fetch_pc;
  logic fetch_stall;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      fetch_pc <= 32'h8000_0000;

    else if (flush)
      fetch_pc <= {ex_target[31:3], 3'b000};

    else if (!fetch_stall && !halt && !div_stall)
      fetch_pc <= fetch_pc + 32'd8;
  end

  assign imem_addr = fetch_pc;


  /* IF: memory response tracking */

  logic if_valid;
  logic [31:0] if_pc;
  logic if_skip_lo;
  logic redirect_odd;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      if_valid <= 1'b0;
      if_pc <= 32'd0;
      if_skip_lo <= 1'b0;
      redirect_odd <= 1'b0;
    end

    else if (flush) begin
      if_valid <= 1'b0;
      if_skip_lo <= 1'b0;
      redirect_odd <= ex_target[2];
    end

    else if (div_stall) begin
      if_valid <= 1'b0;
    end

    else begin
      if_valid <= !fetch_stall;
      if_pc <= fetch_pc;
      if_skip_lo <= redirect_odd;
      redirect_odd <= 1'b0;
    end
  end


  /* fetch buffer - 4-entry circular FIFO */

  logic [1:0] fb_head, fb_tail;
  logic [2:0] fb_count;
  logic [31:0] fb_pc [0:3];
  logic [31:0] fb_insn [0:3];

  // pop 1 or 2 entries depending on dual-issue
  logic [1:0] pop_cnt;
  assign pop_cnt = (stall || div_stall) ? 2'd0 :
                   issue_valid_1 ? 2'd2 :
                   issue_valid ? 2'd1 : 2'd0;

  // stall fetch when buffer won't have room for 2 entries next cycle
  logic [1:0] push_cnt;
  assign push_cnt = if_valid ? (if_skip_lo ? 2'd1 : 2'd2) : 2'd0;

  wire [2:0] fb_next_count = fb_count + {1'b0, push_cnt} - {1'b0, pop_cnt};
  assign fetch_stall = (fb_next_count >= 3'd3);

  // lane 0: issue from buffer head
  logic issue_valid;
  logic [31:0] issue_pc, issue_insn;

  assign issue_valid = (fb_count > 3'd0) && !halt;
  assign issue_pc = fb_pc[fb_head];
  assign issue_insn = fb_insn[fb_head];

  // lane 1: issue from buffer head + 1
  logic issue_valid_1;
  logic [31:0] issue_pc_1, issue_insn_1;

  assign issue_valid_1 = can_dual_issue;
  assign issue_pc_1 = fb_pc[fb_head + 2'd1];
  assign issue_insn_1 = fb_insn[fb_head + 2'd1];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fb_head <= 2'd0;
      fb_tail <= 2'd0;
      fb_count <= 3'd0;
    end

    else if (flush) begin
      fb_head <= 2'd0;
      fb_tail <= 2'd0;
      fb_count <= 3'd0;
    end

    else begin
      if (if_valid) begin
        if (!if_skip_lo) begin
          fb_pc[fb_tail] <= if_pc;
          fb_insn[fb_tail] <= imem_rdata_lo;
          fb_pc[fb_tail + 2'd1] <= if_pc | 32'd4;
          fb_insn[fb_tail + 2'd1] <= imem_rdata_hi;
        end

        else begin
          fb_pc[fb_tail] <= if_pc | 32'd4;
          fb_insn[fb_tail] <= imem_rdata_hi;
        end

        fb_tail <= fb_tail + push_cnt[1:0];
      end

      if (pop_cnt != 2'd0)
        fb_head <= fb_head + pop_cnt;

      fb_count <= fb_count + {1'b0, push_cnt} - {1'b0, pop_cnt};
    end
  end


  /* lane 0 ID: decode + register read */

  logic [31:0] id_insn;
  assign id_insn = issue_insn;

  logic [6:0] id_opcode;
  logic [4:0] id_rd_addr;
  logic [4:0] id_rs1_addr;
  logic [4:0] id_rs2_addr;
  logic [2:0] id_funct3;
  logic [6:0] id_funct7;

  assign id_opcode = id_insn[6:0];
  assign id_rd_addr = id_insn[11:7];
  assign id_rs1_addr = id_insn[19:15];
  assign id_rs2_addr = id_insn[24:20];
  assign id_funct3 = id_insn[14:12];
  assign id_funct7 = id_insn[31:25];

  // immediate generation
  logic [31:0] id_imm;

  always_comb begin
    case (id_opcode)
      OP_ALU_I, OP_LOAD, OP_JALR: id_imm = {{20{id_insn[31]}}, id_insn[31:20]};
      OP_LUI, OP_AUIPC: id_imm = {id_insn[31:12], 12'd0};
      OP_STORE: id_imm = {{20{id_insn[31]}}, id_insn[31:25], id_insn[11:7]};
      OP_BRANCH: id_imm = {{20{id_insn[31]}}, id_insn[7], id_insn[30:25],
                            id_insn[11:8], 1'b0};
      OP_JAL: id_imm = {{12{id_insn[31]}}, id_insn[19:12], id_insn[20],
                         id_insn[30:21], 1'b0};
      default: id_imm = 32'd0;
    endcase
  end

  // ALU operation
  alu_op_e id_alu_op;

  always_comb begin
    case (id_funct3)
      3'b000: id_alu_op = (id_opcode == OP_ALU_R && id_funct7[5]) ? ALU_SUB : ALU_ADD;
      3'b001: id_alu_op = ALU_SLL;
      3'b010: id_alu_op = ALU_SLT;
      3'b011: id_alu_op = ALU_SLTU;
      3'b100: id_alu_op = ALU_XOR;
      3'b101: id_alu_op = (id_funct7[5]) ? ALU_SRA : ALU_SRL;
      3'b110: id_alu_op = ALU_OR;
      3'b111: id_alu_op = ALU_AND;
      default: id_alu_op = ALU_ADD;
    endcase

    // LUI, AUIPC, and stores just add (src1 + imm)
    if (id_opcode == OP_LUI || id_opcode == OP_AUIPC ||
        id_opcode == OP_LOAD || id_opcode == OP_STORE ||
        id_opcode == OP_BRANCH || id_opcode == OP_JALR)
      id_alu_op = ALU_ADD;
  end

  // control signals
  logic id_use_imm;
  logic id_use_pc;
  logic id_rd_we;

  logic id_mul;
  logic id_div;
  logic id_load;
  logic id_store;
  logic id_branch;
  logic id_jal;
  logic id_jalr;

  assign id_use_imm = (id_opcode != OP_ALU_R && id_opcode != OP_BRANCH);
  assign id_use_pc = (id_opcode == OP_AUIPC);
  assign id_mul = (id_opcode == OP_ALU_R && id_funct7 == 7'b0000001 && !id_funct3[2]);
  assign id_div = (id_opcode == OP_ALU_R && id_funct7 == 7'b0000001 && id_funct3[2]);
  assign id_load = (id_opcode == OP_LOAD);
  assign id_store = (id_opcode == OP_STORE);
  assign id_branch = (id_opcode == OP_BRANCH);
  assign id_jal = (id_opcode == OP_JAL);
  assign id_jalr = (id_opcode == OP_JALR);

  // CSR decode: CSRRW/CSRRS/CSRRC and immediate variants
  logic id_csr;
  logic [11:0] id_csr_addr;
  assign id_csr = (id_opcode == OP_SYSTEM && id_funct3 != 3'b000);
  assign id_csr_addr = id_insn[31:20];

  // SYSTEM funct3=000 encodings: ecall, ebreak, mret
  logic id_ecall, id_ebreak, id_mret;
  assign id_ecall = (id_opcode == OP_SYSTEM && id_funct3 == 3'b000 && id_insn[31:20] == 12'h000);
  assign id_ebreak = (id_opcode == OP_SYSTEM && id_funct3 == 3'b000 && id_insn[31:20] == 12'h001);
  assign id_mret = (id_opcode == OP_SYSTEM && id_funct3 == 3'b000 && id_insn[31:20] == 12'h302);

  // illegal instruction: opcode not recognized
  logic id_illegal;
  assign id_illegal = !(id_opcode == OP_ALU_R || id_opcode == OP_ALU_I ||
                         id_opcode == OP_LUI || id_opcode == OP_AUIPC ||
                         id_opcode == OP_LOAD || id_opcode == OP_STORE ||
                         id_opcode == OP_BRANCH || id_opcode == OP_JAL ||
                         id_opcode == OP_JALR || id_csr ||
                         id_ecall || id_ebreak || id_mret);
  `ifdef BUG_X0_WRITE
  // bug: missing x0 guard, allows writes to x0
  assign id_rd_we = issue_valid &&
                    (id_opcode == OP_ALU_R || id_opcode == OP_ALU_I ||
                     id_opcode == OP_LUI || id_opcode == OP_AUIPC ||
                     id_opcode == OP_LOAD ||
                     id_opcode == OP_JAL || id_opcode == OP_JALR ||
                     id_csr);
  `else
  assign id_rd_we = issue_valid && id_rd_addr != 5'd0 &&
                    (id_opcode == OP_ALU_R || id_opcode == OP_ALU_I ||
                     id_opcode == OP_LUI || id_opcode == OP_AUIPC ||
                     id_opcode == OP_LOAD ||
                     id_opcode == OP_JAL || id_opcode == OP_JALR ||
                     id_csr);
  `endif


  /* lane 1 ID: decode (ALU-only subset) */

  logic [6:0] id1_opcode;
  logic [4:0] id1_rd_addr, id1_rs1_addr, id1_rs2_addr;
  logic [2:0] id1_funct3;
  logic [6:0] id1_funct7;

  assign id1_opcode = issue_insn_1[6:0];
  assign id1_rd_addr = issue_insn_1[11:7];
  assign id1_rs1_addr = issue_insn_1[19:15];
  assign id1_rs2_addr = issue_insn_1[24:20];
  assign id1_funct3 = issue_insn_1[14:12];
  assign id1_funct7 = issue_insn_1[31:25];

  logic [31:0] id1_imm;

  always_comb begin
    case (id1_opcode)
      OP_ALU_I: id1_imm = {{20{issue_insn_1[31]}}, issue_insn_1[31:20]};
      OP_LUI, OP_AUIPC: id1_imm = {issue_insn_1[31:12], 12'd0};
      default: id1_imm = 32'd0;
    endcase
  end

  alu_op_e id1_alu_op;

  always_comb begin
    case (id1_funct3)
      3'b000: id1_alu_op = (id1_opcode == OP_ALU_R && id1_funct7[5]) ? ALU_SUB : ALU_ADD;
      3'b001: id1_alu_op = ALU_SLL;
      3'b010: id1_alu_op = ALU_SLT;
      3'b011: id1_alu_op = ALU_SLTU;
      3'b100: id1_alu_op = ALU_XOR;
      3'b101: id1_alu_op = (id1_funct7[5]) ? ALU_SRA : ALU_SRL;
      3'b110: id1_alu_op = ALU_OR;
      3'b111: id1_alu_op = ALU_AND;
      default: id1_alu_op = ALU_ADD;
    endcase

    if (id1_opcode == OP_LUI || id1_opcode == OP_AUIPC)
      id1_alu_op = ALU_ADD;
  end

  logic id1_use_imm, id1_use_pc, id1_rd_we;

  assign id1_use_imm = (id1_opcode != OP_ALU_R);
  assign id1_use_pc = (id1_opcode == OP_AUIPC);
  assign id1_rd_we = issue_valid_1 && id1_rd_addr != 5'd0 &&
                     (id1_opcode == OP_ALU_R || id1_opcode == OP_ALU_I ||
                      id1_opcode == OP_LUI || id1_opcode == OP_AUIPC);

  // LUI has no rs1; force x0 so regfile returns 0
  logic [4:0] rf_rs1b_addr;
  assign rf_rs1b_addr = (id1_opcode == OP_LUI) ? 5'd0 : id1_rs1_addr;


  /* dual-issue logic */
  // lane 1 is ALU-only, never paired with branches/jumps

  logic id1_alu_only;
  assign id1_alu_only = ((id1_opcode == OP_ALU_R && id1_funct7 != 7'b0000001) ||
                         id1_opcode == OP_ALU_I ||
                         id1_opcode == OP_LUI || id1_opcode == OP_AUIPC);

  // RAW: lane 0 writes rd that lane 1 reads
  logic raw_hazard;
  assign raw_hazard = id_rd_we && id_rd_addr != 5'd0 &&
                      (id_rd_addr == rf_rs1b_addr || id_rd_addr == id1_rs2_addr);

  // WAW: both lanes write same rd
  logic waw_hazard;
  assign waw_hazard = id_rd_we && id1_rd_addr != 5'd0 &&
                      id_rd_addr == id1_rd_addr;

  // load-use: previous lane 0 load conflicts with lane 1 sources
  logic load_use_1;
  assign load_use_1 = ex_load && ex_rd_addr != 5'd0 &&
                      (ex_rd_addr == rf_rs1b_addr || ex_rd_addr == id1_rs2_addr);

  logic can_dual_issue;

  `ifdef BUG_NO_PAIR_RAW
  // bug: missing RAW check
  assign can_dual_issue = issue_valid && !stall && (fb_count > 3'd1) &&
                          id1_alu_only &&
                          !(id_branch || id_jal || id_jalr) &&
                          !waw_hazard && !load_use_1;

  `elsif BUG_NO_PAIR_WAW
  // bug: missing WAW check
  assign can_dual_issue = issue_valid && !stall && (fb_count > 3'd1) &&
                          id1_alu_only &&
                          !(id_branch || id_jal || id_jalr) &&
                          !raw_hazard && !load_use_1;

  `else
  assign can_dual_issue = issue_valid && !stall && (fb_count > 3'd1) &&
                          id1_alu_only &&
                          !(id_branch || id_jal || id_jalr) &&
                          !id_csr && !id_ecall && !id_ebreak && !id_mret && !id_illegal &&
                          !raw_hazard && !waw_hazard && !load_use_1;
  `endif


  /* register file */

  logic [31:0] id_rs1_data, id_rs2_data;
  logic [31:0] id1_rs1_data, id1_rs2_data;

  // LUI has no rs1 field; force x0 so regfile returns 0
  logic [4:0] rf_rs1_addr;
  assign rf_rs1_addr = (id_opcode == OP_LUI) ? 5'd0 : id_rs1_addr;

  regfile u_regfile (
    .clk(clk),
    .rs1a_addr(rf_rs1_addr),
    .rs2a_addr(id_rs2_addr),
    .rs1a_data(id_rs1_data),
    .rs2a_data(id_rs2_data),
    .rs1b_addr(rf_rs1b_addr),
    .rs2b_addr(id1_rs2_addr),
    .rs1b_data(id1_rs1_data),
    .rs2b_data(id1_rs2_data),
    .we_a(wb_rd_we),
    .rd_a_addr(wb_rd_addr),
    .rd_a_data(wb_rd_data),
    .we_b(wb1_rd_we),
    .rd_b_addr(wb1_rd_addr),
    .rd_b_data(wb1_rd_data)
  );


  /* load-use stall: if EX has a load whose rd matches an ID source, stall 1 cycle */
  // lane 1 load-use just prevents dual-issue, doesn't stall lane 0

  logic stall;
  assign stall = ex_load && ex_rd_addr != 5'd0 &&
                 (ex_rd_addr == rf_rs1_addr || ex_rd_addr == id_rs2_addr);


  /* forwarding: EX and MEM results bypass regfile for RAW hazards */
  // priority: EX1 > EX0 > MEM1 > MEM0 > regfile (write-through handles WB)

  logic [31:0] id_rs1_fwd, id_rs2_fwd;

  always_comb begin
    id_rs1_fwd = id_rs1_data;
    id_rs2_fwd = id_rs2_data;

    `ifdef BUG_FWD_PRI
    // bug: EX before MEM, so MEM overwrites EX (wrong priority)
    // EX0→ID0
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr)
      id_rs1_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_result;
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == id_rs2_addr)
      id_rs2_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_result;

    // MEM0→ID0
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == rf_rs1_addr)
      id_rs1_fwd = mem_rd_data;
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == id_rs2_addr)
      id_rs2_fwd = mem_rd_data;

    // MEM1→ID0
    if (mem1_rd_we && mem1_rd_addr != 5'd0 && mem1_rd_addr == rf_rs1_addr)
      id_rs1_fwd = mem1_rd_data;
    if (mem1_rd_we && mem1_rd_addr != 5'd0 && mem1_rd_addr == id_rs2_addr)
      id_rs2_fwd = mem1_rd_data;

    // EX1→ID0
    if (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == rf_rs1_addr)
      id_rs1_fwd = ex1_alu_result;
    if (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == id_rs2_addr)
      id_rs2_fwd = ex1_alu_result;

    `else
    // MEM0→ID0
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == rf_rs1_addr)
      id_rs1_fwd = mem_rd_data;
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == id_rs2_addr)
      id_rs2_fwd = mem_rd_data;

    // MEM1→ID0
    if (mem1_rd_we && mem1_rd_addr != 5'd0 && mem1_rd_addr == rf_rs1_addr)
      id_rs1_fwd = mem1_rd_data;
    if (mem1_rd_we && mem1_rd_addr != 5'd0 && mem1_rd_addr == id_rs2_addr)
      id_rs2_fwd = mem1_rd_data;

    // EX0→ID0
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr)
      id_rs1_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_result;
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == id_rs2_addr)
      id_rs2_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_result;

    // EX1→ID0 (highest priority, youngest in-flight)
    `ifdef BUG_CROSS_FWD
    // bug: cross-lane forwarding disabled
    `else
    if (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == rf_rs1_addr)
      id_rs1_fwd = ex1_alu_result;
    if (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == id_rs2_addr)
      id_rs2_fwd = ex1_alu_result;
    `endif
    `endif
  end

  // lane 1 forwarding (same priority chain)
  logic [31:0] id1_rs1_fwd, id1_rs2_fwd;

  always_comb begin
    id1_rs1_fwd = id1_rs1_data;
    id1_rs2_fwd = id1_rs2_data;

    // MEM0→ID1
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == rf_rs1b_addr)
      id1_rs1_fwd = mem_rd_data;
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == id1_rs2_addr)
      id1_rs2_fwd = mem_rd_data;

    // MEM1→ID1
    if (mem1_rd_we && mem1_rd_addr != 5'd0 && mem1_rd_addr == rf_rs1b_addr)
      id1_rs1_fwd = mem1_rd_data;
    if (mem1_rd_we && mem1_rd_addr != 5'd0 && mem1_rd_addr == id1_rs2_addr)
      id1_rs2_fwd = mem1_rd_data;

    // EX0→ID1
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1b_addr)
      id1_rs1_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_result;
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == id1_rs2_addr)
      id1_rs2_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_result;

    // EX1→ID1
    if (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == rf_rs1b_addr)
      id1_rs1_fwd = ex1_alu_result;
    if (ex1_rd_we && ex1_rd_addr != 5'd0 && ex1_rd_addr == id1_rs2_addr)
      id1_rs2_fwd = ex1_alu_result;
  end


  /* lane 0 ID/EX register */

  logic ex_valid;
  logic [31:0] ex_pc;
  logic [31:0] ex_insn;
  logic [4:0] ex_rs1_addr;
  logic [4:0] ex_rs2_addr;
  logic [31:0] ex_rs1_data;
  logic [31:0] ex_rs2_data;
  logic [31:0] ex_imm;
  alu_op_e ex_alu_op;
  logic ex_use_imm;
  logic ex_use_pc;
  logic [4:0] ex_rd_addr;
  logic ex_rd_we;
  logic ex_csr;
  logic [11:0] ex_csr_addr;
  logic ex_mul;
  logic ex_div;
  logic ex_load;
  logic ex_store;
  logic ex_branch;
  logic ex_jal;
  logic ex_jalr;
  logic [2:0] ex_funct3;
  logic ex_ecall, ex_ebreak, ex_mret, ex_illegal;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ex_valid <= 1'b0;
      ex_rd_we <= 1'b0;
      ex_csr <= 1'b0;
      ex_mul <= 1'b0;
      ex_div <= 1'b0;
      ex_load <= 1'b0;
      ex_store <= 1'b0;
      ex_branch <= 1'b0;
      ex_jal <= 1'b0;
      ex_jalr <= 1'b0;
      ex_ecall <= 1'b0;
      ex_ebreak <= 1'b0;
      ex_mret <= 1'b0;
      ex_illegal <= 1'b0;
    end

    `ifdef BUG_STALL_BUBBLE
    // bug: stall bubble doesn't clear rd_we, so stalled insn writes garbage
    else if (stall || flush) begin
      ex_valid <= 1'b0;
      ex_csr <= 1'b0;
      ex_mul <= 1'b0;
      ex_div <= 1'b0;
      ex_load <= 1'b0;
      ex_store <= 1'b0;
      ex_branch <= 1'b0;
      ex_jal <= 1'b0;
      ex_jalr <= 1'b0;
      ex_ecall <= 1'b0;
      ex_ebreak <= 1'b0;
      ex_mret <= 1'b0;
      ex_illegal <= 1'b0;
    end

    `else
    else if (div_stall) begin
      // hold EX contents while divider computes
    end

    else if (stall || flush) begin
      // insert bubble
      ex_valid <= 1'b0;
      ex_rd_we <= 1'b0;
      ex_csr <= 1'b0;
      ex_mul <= 1'b0;
      ex_div <= 1'b0;
      ex_load <= 1'b0;
      ex_store <= 1'b0;
      ex_branch <= 1'b0;
      ex_jal <= 1'b0;
      ex_jalr <= 1'b0;
      ex_ecall <= 1'b0;
      ex_ebreak <= 1'b0;
      ex_mret <= 1'b0;
      ex_illegal <= 1'b0;
    end
    `endif

    else begin
      ex_valid <= issue_valid;
      ex_pc <= issue_pc;
      ex_insn <= id_insn;
      ex_rs1_addr <= rf_rs1_addr;
      ex_rs2_addr <= id_rs2_addr;
      ex_rs1_data <= id_rs1_fwd;
      ex_rs2_data <= id_rs2_fwd;
      ex_imm <= id_imm;
      ex_alu_op <= id_alu_op;
      ex_use_imm <= id_use_imm;
      ex_use_pc <= id_use_pc;
      ex_rd_addr <= id_rd_addr;
      ex_rd_we <= id_rd_we;
      ex_csr <= id_csr;
      ex_csr_addr <= id_csr_addr;
      ex_mul <= id_mul;
      ex_div <= id_div;
      ex_load <= id_load;
      ex_store <= id_store;
      ex_branch <= id_branch;
      ex_jal <= id_jal;
      ex_jalr <= id_jalr;
      ex_funct3 <= id_funct3;
      ex_ecall <= id_ecall;
      ex_ebreak <= id_ebreak;
      ex_mret <= id_mret;
      ex_illegal <= id_illegal;
    end
  end


  /* lane 1 ID/EX register */

  logic ex1_valid;
  logic [31:0] ex1_pc, ex1_insn;
  logic [31:0] ex1_rs1_data, ex1_rs2_data;
  logic [31:0] ex1_imm;
  alu_op_e ex1_alu_op;
  logic ex1_use_imm, ex1_use_pc;
  logic [4:0] ex1_rd_addr;
  logic ex1_rd_we;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ex1_valid <= 1'b0;
      ex1_rd_we <= 1'b0;
    end

    `ifdef BUG_FLUSH_LANE1
    // bug: flush doesn't kill lane 1 EX
    else if (stall) begin
      ex1_valid <= 1'b0;
      ex1_rd_we <= 1'b0;
    end
    `else
    else if (div_stall) begin
      // hold lane 1 EX contents while divider computes
    end

    else if (stall || flush) begin
      ex1_valid <= 1'b0;
      ex1_rd_we <= 1'b0;
    end
    `endif

    else begin
      ex1_valid <= issue_valid_1;
      ex1_pc <= issue_pc_1;
      ex1_insn <= issue_insn_1;
      ex1_rs1_data <= id1_rs1_fwd;
      ex1_rs2_data <= id1_rs2_fwd;
      ex1_imm <= id1_imm;
      ex1_alu_op <= id1_alu_op;
      ex1_use_imm <= id1_use_imm;
      ex1_use_pc <= id1_use_pc;
      ex1_rd_addr <= id1_rd_addr;
      ex1_rd_we <= id1_rd_we;
    end
  end


  /* lane 0 EX: ALU */

  logic [31:0] ex_alu_a, ex_alu_b;
  logic [31:0] ex_alu_result;

  assign ex_alu_a = ex_use_pc ? ex_pc : ex_rs1_data;
  assign ex_alu_b = ex_use_imm ? ex_imm : ex_rs2_data;

  always_comb begin
    case (ex_alu_op)
      ALU_ADD: ex_alu_result = ex_alu_a + ex_alu_b;
      ALU_SUB: ex_alu_result = ex_alu_a - ex_alu_b;
      ALU_AND: ex_alu_result = ex_alu_a & ex_alu_b;
      ALU_OR: ex_alu_result = ex_alu_a | ex_alu_b;
      ALU_XOR: ex_alu_result = ex_alu_a ^ ex_alu_b;
      ALU_SLT: ex_alu_result = {31'd0, $signed(ex_alu_a) < $signed(ex_alu_b)};
      ALU_SLTU: ex_alu_result = {31'd0, ex_alu_a < ex_alu_b};
      ALU_SLL: ex_alu_result = ex_alu_a << ex_alu_b[4:0];
      ALU_SRL: ex_alu_result = ex_alu_a >> ex_alu_b[4:0];
      ALU_SRA: ex_alu_result = $unsigned($signed(ex_alu_a) >>> ex_alu_b[4:0]);
      default: ex_alu_result = 32'd0;
    endcase
  end


  /* lane 0 EX: multiplier */
  // 64-bit product, funct3 selects which 32 bits
  // MUL=000 (lo), MULH=001 (hi ss), MULHSU=010 (hi su), MULHU=011 (hi uu)

  logic [63:0] ex_mul_product;
  logic [31:0] ex_mul_result;

  always_comb begin
    case (ex_funct3[1:0])
      2'b00: ex_mul_product = $signed({{32{ex_rs1_data[31]}}, ex_rs1_data})
                            * $signed({{32{ex_rs2_data[31]}}, ex_rs2_data});
      2'b01: ex_mul_product = $signed({{32{ex_rs1_data[31]}}, ex_rs1_data})
                            * $signed({{32{ex_rs2_data[31]}}, ex_rs2_data});
      2'b10: ex_mul_product = $signed({{32{ex_rs1_data[31]}}, ex_rs1_data})
                            * $signed({32'd0, ex_rs2_data});
      2'b11: ex_mul_product = {32'd0, ex_rs1_data} * {32'd0, ex_rs2_data};
      default: ex_mul_product = 64'd0;
    endcase
  end

  assign ex_mul_result = (ex_funct3[2:0] == 3'b000) ? ex_mul_product[31:0]
                                                     : ex_mul_product[63:32];

  /* lane 0 EX: iterative divider */
  // 32-cycle restoring division, handles signed/unsigned and edge cases
  // DIV=100, DIVU=101, REM=110, REMU=111

  logic div_stall;
  logic div_busy, div_done;
  logic [4:0] div_count;
  logic [31:0] div_quot, div_rem;
  logic [32:0] div_acc;  // 33-bit for subtraction sign check
  logic [31:0] div_dsor;
  logic [31:0] div_dividend;
  logic div_neg_quot, div_neg_rem;
  logic div_by_zero;

  wire div_start = ex_valid && ex_div && !div_busy && !div_done;

  // trial subtraction
  wire [32:0] div_shifted = {div_acc[31:0], div_dividend[31]};
  wire [32:0] div_trial = div_shifted - {1'b0, div_dsor};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      div_done <= 1'b0;
    else
      div_done <= div_busy && (div_count == 5'd0);
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      div_busy <= 1'b0;
      div_count <= 5'd0;
    end

    else if (div_start) begin
      div_busy <= 1'b1;
      div_count <= 5'd31;
      div_by_zero <= (ex_rs2_data == 32'd0);

      if (ex_funct3[0]) begin
        // unsigned (DIVU, REMU)
        div_dividend <= ex_rs1_data;
        div_dsor <= ex_rs2_data;
        div_neg_quot <= 1'b0;
        div_neg_rem <= 1'b0;
      end

      else begin
        // signed (DIV, REM) - work with magnitudes
        div_dividend <= ex_rs1_data[31] ? (~ex_rs1_data + 32'd1) : ex_rs1_data;
        div_dsor <= ex_rs2_data[31] ? (~ex_rs2_data + 32'd1) : ex_rs2_data;
        div_neg_quot <= ex_rs1_data[31] ^ ex_rs2_data[31];
        div_neg_rem <= ex_rs1_data[31];
      end

      div_acc <= 33'd0;
      div_quot <= 32'd0;
    end

    else if (div_busy) begin
      // restoring division step
      div_dividend <= {div_dividend[30:0], 1'b0};

      if (!div_trial[32]) begin
        // trial >= 0: accept subtraction
        div_acc <= div_trial;
        div_quot <= {div_quot[30:0], 1'b1};
      end

      else begin
        // trial < 0: restore
        div_acc <= div_shifted;
        div_quot <= {div_quot[30:0], 1'b0};
      end

      if (div_count == 5'd0) begin
        div_busy <= 1'b0;
        div_rem <= !div_trial[32] ? div_trial[31:0] : div_shifted[31:0];
      end

      else begin
        div_count <= div_count - 5'd1;
      end
    end
  end

  // select quotient or remainder, apply sign correction and edge cases
  logic [31:0] div_result;

  always_comb begin
    if (div_by_zero) begin
      // RISC-V spec: div by zero returns all-ones for quot, dividend for rem
      div_result = ex_funct3[1] ? ex_rs1_data : 32'hFFFF_FFFF;
    end

    else if (!ex_funct3[0] && ex_rs1_data == 32'h8000_0000 &&
             ex_rs2_data == 32'hFFFF_FFFF) begin
      // signed overflow: INT_MIN / -1
      div_result = ex_funct3[1] ? 32'd0 : 32'h8000_0000;
    end

    else if (ex_funct3[1]) begin
      // REM/REMU
      div_result = div_neg_rem ? (~div_rem + 32'd1) : div_rem;
    end

    else begin
      // DIV/DIVU
      div_result = div_neg_quot ? (~div_quot + 32'd1) : div_quot;
    end
  end

  assign div_stall = div_busy || div_start;


  /* lane 0 EX: CSR read/write */
  // funct3[1:0]: 01=CSRRW, 10=CSRRS, 11=CSRRC; funct3[2]: immediate form
  // writable: mstatus, mtvec, mepc, mcause
  // read-only: counters (writes ignored)

  // writable trap CSRs
  logic [31:0] csr_mtvec;
  logic [31:0] csr_mscratch;
  logic [31:0] csr_mepc;
  logic [31:0] csr_mcause;
  logic [31:0] csr_mtval;
  logic csr_mstatus_mie;   // bit 3
  logic csr_mstatus_mpie;  // bit 7

  // mstatus read value: MIE at bit 3, MPIE at bit 7, MPP=2'b11 at bits 12:11
  wire [31:0] csr_mstatus = {19'd0, 2'b11, 3'd0, csr_mstatus_mpie, 3'd0, csr_mstatus_mie, 3'd0};

  logic [31:0] ex_csr_rdata;

  always_comb begin
    case (ex_csr_addr)
      CSR_MISA: ex_csr_rdata = 32'h4000_1100;  // RV32IM
      CSR_MSTATUS: ex_csr_rdata = csr_mstatus;
      CSR_MIE: ex_csr_rdata = 32'd0;  // no interrupts
      CSR_MTVEC: ex_csr_rdata = csr_mtvec;
      CSR_MSCRATCH: ex_csr_rdata = csr_mscratch;
      CSR_MEPC: ex_csr_rdata = csr_mepc;
      CSR_MCAUSE: ex_csr_rdata = csr_mcause;
      CSR_MTVAL: ex_csr_rdata = csr_mtval;
      CSR_MIP: ex_csr_rdata = 32'd0;  // no interrupts
      CSR_MCYCLE: ex_csr_rdata = cnt_cycle;
      CSR_MINSTRET: ex_csr_rdata = cnt_instret;
      CSR_MHPMCNT3: ex_csr_rdata = cnt_load_use;
      CSR_MHPMCNT4: ex_csr_rdata = cnt_flush;
      CSR_MHPMCNT5: ex_csr_rdata = cnt_fetch_empty;
      CSR_MHPMCNT6: ex_csr_rdata = cnt_dual;
      CSR_MHPMCNT7: ex_csr_rdata = cnt_pair_hazard;
      CSR_MHPMCNT8: ex_csr_rdata = cnt_div_stall;
      CSR_MCYCLEH: ex_csr_rdata = 32'd0;
      CSR_MINSTRETH: ex_csr_rdata = 32'd0;
      default: ex_csr_rdata = 32'd0;
    endcase
  end

  // CSR write value: rs1 or zero-extended imm[4:0] depending on funct3[2]
  logic [31:0] ex_csr_wsrc;
  assign ex_csr_wsrc = ex_funct3[2] ? {27'd0, ex_rs1_addr} : ex_rs1_data;

  // new value after read-modify-write
  logic [31:0] ex_csr_wdata;
  always_comb begin
    case (ex_funct3[1:0])
      2'b01: ex_csr_wdata = ex_csr_wsrc;  // CSRRW
      2'b10: ex_csr_wdata = ex_csr_rdata | ex_csr_wsrc;  // CSRRS
      2'b11: ex_csr_wdata = ex_csr_rdata & ~ex_csr_wsrc;  // CSRRC
      default: ex_csr_wdata = ex_csr_rdata;
    endcase
  end

  // CSR write enable: valid CSR in EX, not flushed
  wire ex_csr_we = ex_valid && ex_csr && !flush;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      csr_mtvec <= 32'd0;
      csr_mscratch <= 32'd0;
      csr_mepc <= 32'd0;
      csr_mcause <= 32'd0;
      csr_mtval <= 32'd0;
      csr_mstatus_mie <= 1'b0;
      csr_mstatus_mpie <= 1'b0;
    end

    // trap entry: hardware writes mepc, mcause, mstatus
    else if (ex_trap) begin
      csr_mepc <= ex_pc;
      csr_mcause <= ex_trap_cause;
      // mtval: target for branch misalign, faulting addr for load/store
      // misalign, faulting insn for illegal, PC for ebreak, 0 for ecall
      if (ex_branch_misalign) csr_mtval <= ex_branch_target;
      else if (ex_misalign) csr_mtval <= ex_alu_result;
      else if (ex_illegal) csr_mtval <= ex_insn;
      else if (ex_ebreak) csr_mtval <= ex_pc;
      else csr_mtval <= 32'd0;
      csr_mstatus_mpie <= csr_mstatus_mie;
      csr_mstatus_mie <= 1'b0;
    end

    // mret: restore mstatus
    else if (ex_valid && ex_mret) begin
      csr_mstatus_mie <= csr_mstatus_mpie;
      csr_mstatus_mpie <= 1'b1;
    end

    // software CSR write
    else if (ex_csr_we) begin
      case (ex_csr_addr)
        CSR_MTVEC: csr_mtvec <= ex_csr_wdata;
        CSR_MSCRATCH: csr_mscratch <= ex_csr_wdata;
        CSR_MEPC: csr_mepc <= {ex_csr_wdata[31:2], 2'b00};  // 4-byte aligned
        CSR_MCAUSE: csr_mcause <= ex_csr_wdata;
        CSR_MTVAL: csr_mtval <= ex_csr_wdata;
        CSR_MSTATUS: begin
          csr_mstatus_mie <= ex_csr_wdata[3];
          csr_mstatus_mpie <= ex_csr_wdata[7];
        end
        default: ;  // counter writes ignored
      endcase
    end
  end

  // combined EX result for forwarding and writeback
  logic [31:0] ex_result;
  assign ex_result = ex_csr ? ex_csr_rdata :
                     ex_div ? div_result :
                     ex_mul ? ex_mul_result : ex_alu_result;


  /* lane 1 EX: ALU */

  logic [31:0] ex1_alu_a, ex1_alu_b;
  logic [31:0] ex1_alu_result;

  assign ex1_alu_a = ex1_use_pc ? ex1_pc : ex1_rs1_data;
  assign ex1_alu_b = ex1_use_imm ? ex1_imm : ex1_rs2_data;

  always_comb begin
    case (ex1_alu_op)
      ALU_ADD: ex1_alu_result = ex1_alu_a + ex1_alu_b;
      ALU_SUB: ex1_alu_result = ex1_alu_a - ex1_alu_b;
      ALU_AND: ex1_alu_result = ex1_alu_a & ex1_alu_b;
      ALU_OR: ex1_alu_result = ex1_alu_a | ex1_alu_b;
      ALU_XOR: ex1_alu_result = ex1_alu_a ^ ex1_alu_b;
      ALU_SLT: ex1_alu_result = {31'd0, $signed(ex1_alu_a) < $signed(ex1_alu_b)};
      ALU_SLTU: ex1_alu_result = {31'd0, ex1_alu_a < ex1_alu_b};
      ALU_SLL: ex1_alu_result = ex1_alu_a << ex1_alu_b[4:0];
      ALU_SRL: ex1_alu_result = ex1_alu_a >> ex1_alu_b[4:0];
      ALU_SRA: ex1_alu_result = $unsigned($signed(ex1_alu_a) >>> ex1_alu_b[4:0]);
      default: ex1_alu_result = 32'd0;
    endcase
  end


  /* lane 0 EX: branch comparator */

  logic ex_branch_taken;

  always_comb begin
    case (ex_funct3)
      `ifdef BUG_BRANCH_BEQ
      3'b000: ex_branch_taken = (ex_rs1_data != ex_rs2_data); // bug: inverted
      `else
      3'b000: ex_branch_taken = (ex_rs1_data == ex_rs2_data); // BEQ
      `endif
      3'b001: ex_branch_taken = (ex_rs1_data != ex_rs2_data); // BNE
      3'b100: ex_branch_taken = ($signed(ex_rs1_data) < $signed(ex_rs2_data)); // BLT
      3'b101: ex_branch_taken = ($signed(ex_rs1_data) >= $signed(ex_rs2_data)); // BGE
      3'b110: ex_branch_taken = (ex_rs1_data < ex_rs2_data); // BLTU
      3'b111: ex_branch_taken = (ex_rs1_data >= ex_rs2_data); // BGEU
      default: ex_branch_taken = 1'b0;
    endcase
  end

  // misaligned load/store detection
  // funct3[1:0]: 00=byte, 01=half, 10=word
  logic ex_misalign;
  always_comb begin
    if (ex_load || ex_store) begin
      case (ex_funct3[1:0])
        2'b10:   ex_misalign = |ex_alu_result[1:0];  // word: 4-byte aligned
        2'b01:   ex_misalign = ex_alu_result[0];      // half: 2-byte aligned
        default: ex_misalign = 1'b0;                   // byte: always ok
      endcase
    end

    else begin
      ex_misalign = 1'b0;
    end
  end

  // branch/JAL target = pc + imm, JALR target = (rs1 + imm) & ~1
  logic [31:0] ex_branch_target;
  assign ex_branch_target = ex_jalr ? (ex_alu_result & 32'hFFFF_FFFE) :
                            (ex_pc + ex_imm);

  // misaligned branch/jump target (bit 1 set, no C extension)
  logic ex_branch_misalign;
  assign ex_branch_misalign = ((ex_branch && ex_branch_taken) || ex_jal || ex_jalr)
                              && ex_branch_target[1];

  // trap detection: exception in EX
  logic ex_trap;
  assign ex_trap = ex_valid && (ex_illegal || ex_ecall || ex_ebreak
                                || ex_misalign || ex_branch_misalign);

  // mcause value for trap entry
  logic [31:0] ex_trap_cause;
  always_comb begin
    if (ex_branch_misalign) ex_trap_cause = 32'd0;  // instruction address misaligned
    else if (ex_illegal) ex_trap_cause = 32'd2;  // illegal instruction
    else if (ex_ebreak) ex_trap_cause = 32'd3;  // breakpoint
    else if (ex_misalign && ex_load) ex_trap_cause = 32'd4;  // load address misaligned
    else if (ex_misalign && ex_store) ex_trap_cause = 32'd6;  // store address misaligned
    else ex_trap_cause = 32'd11;  // ecall from M-mode
  end

  // flush IF and ID on branch/jump, trap, or mret
  logic flush;
  logic branch_flush;
  logic [31:0] ex_target;

  assign branch_flush = ex_valid && ((ex_branch && ex_branch_taken) || ex_jal || ex_jalr)
                        && !ex_branch_misalign;
  assign flush = branch_flush || ex_trap || (ex_valid && ex_mret);

  assign ex_target = ex_trap ? csr_mtvec :
                     ex_mret ? csr_mepc :
                     ex_branch_target;

  // JAL/JALR write pc+4 to rd
  logic [31:0] ex_link_pc;
  `ifdef BUG_LINK_PC
  // bug: link register gets pc instead of pc+4
  assign ex_link_pc = ex_pc;
  `else
  assign ex_link_pc = ex_pc + 32'd4;
  `endif


  /* lane 0 EX/MEM register */

  logic mem_valid;
  logic [31:0] mem_pc;
  logic [31:0] mem_insn;
  logic [4:0] mem_rd_addr;
  logic mem_rd_we;
  logic [31:0] mem_alu_result;
  logic mem_load;
  logic mem_store;
  logic [2:0] mem_funct3;
  logic [31:0] mem_addr;
  logic [31:0] mem_store_data;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mem_valid <= 1'b0;
      mem_rd_we <= 1'b0;
      mem_load <= 1'b0;
      mem_store <= 1'b0;
    end

    else if (div_stall) begin
      // bubble MEM while divider computes
      mem_valid <= 1'b0;
      mem_rd_we <= 1'b0;
      mem_load <= 1'b0;
      mem_store <= 1'b0;
    end

    else begin
      mem_valid <= ex_valid && !ex_trap;  // trapping insns don't retire
      mem_pc <= ex_pc;
      mem_insn <= ex_insn;
      mem_rd_addr <= ex_rd_addr;
      mem_rd_we <= ex_rd_we && !ex_trap;
      mem_alu_result <= (ex_jal || ex_jalr) ? ex_link_pc : ex_result;
      mem_load <= ex_load && !ex_trap;
      mem_store <= ex_store && !ex_trap;
      mem_funct3 <= ex_funct3;
      mem_addr <= ex_alu_result;
      mem_store_data <= ex_rs2_data;
    end
  end


  /* lane 1 EX/MEM register (ALU-only, no memory ops) */

  logic mem1_valid;
  logic [31:0] mem1_pc, mem1_insn;
  logic [4:0] mem1_rd_addr;
  logic mem1_rd_we;
  logic [31:0] mem1_alu_result;

  logic [31:0] mem1_rd_data;
  assign mem1_rd_data = mem1_alu_result;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mem1_valid <= 1'b0;
      mem1_rd_we <= 1'b0;
    end

    else if (div_stall) begin
      mem1_valid <= 1'b0;
      mem1_rd_we <= 1'b0;
    end

    else begin
      mem1_valid <= ex1_valid && !ex_trap;  // lane 0 trap kills lane 1 too
      mem1_pc <= ex1_pc;
      mem1_insn <= ex1_insn;
      mem1_rd_addr <= ex1_rd_addr;
      mem1_rd_we <= ex1_rd_we && !ex_trap;
      mem1_alu_result <= ex1_alu_result;
    end
  end


  /* lane 0 MEM: data memory interface */

  assign dmem_addr = mem_addr;

  // byte-enable for stores based on funct3 and address offset
  always_comb begin
    dmem_we = 4'b0000;
    if (mem_valid && mem_store) begin
      case (mem_funct3)
        3'b000: dmem_we = 4'b0001 << mem_addr[1:0]; // SB
        3'b001: dmem_we = 4'b0011 << mem_addr[1:0]; // SH
        3'b010: dmem_we = 4'b1111; // SW
        default: dmem_we = 4'b0000;
      endcase
    end
  end

  // store data shifted to correct byte lane
  assign dmem_wdata = (mem_funct3 == 3'b000) ? {4{mem_store_data[7:0]}} :
                      (mem_funct3 == 3'b001) ? {2{mem_store_data[15:0]}} :
                      mem_store_data;

  // load data: extract and sign/zero extend based on funct3 and byte offset
  logic [31:0] mem_load_data;

  always_comb begin
    case (mem_funct3)
      3'b000: begin // LB
        `ifdef BUG_LOAD_SIGN
        // bug: sign-extend from bit 6 instead of bit 7
        case (mem_addr[1:0])
          2'd0: mem_load_data = {{24{dmem_rdata[6]}}, dmem_rdata[7:0]};
          2'd1: mem_load_data = {{24{dmem_rdata[14]}}, dmem_rdata[15:8]};
          2'd2: mem_load_data = {{24{dmem_rdata[22]}}, dmem_rdata[23:16]};
          2'd3: mem_load_data = {{24{dmem_rdata[30]}}, dmem_rdata[31:24]};
        endcase

        `else
        case (mem_addr[1:0])
          2'd0: mem_load_data = {{24{dmem_rdata[7]}}, dmem_rdata[7:0]};
          2'd1: mem_load_data = {{24{dmem_rdata[15]}}, dmem_rdata[15:8]};
          2'd2: mem_load_data = {{24{dmem_rdata[23]}}, dmem_rdata[23:16]};
          2'd3: mem_load_data = {{24{dmem_rdata[31]}}, dmem_rdata[31:24]};
        endcase
        `endif
      end

      3'b001: begin // LH
        case (mem_addr[1])
          1'b0: mem_load_data = {{16{dmem_rdata[15]}}, dmem_rdata[15:0]};
          1'b1: mem_load_data = {{16{dmem_rdata[31]}}, dmem_rdata[31:16]};
        endcase
      end

      3'b010: mem_load_data = dmem_rdata; // LW

      3'b100: begin // LBU
        case (mem_addr[1:0])
          2'd0: mem_load_data = {24'd0, dmem_rdata[7:0]};
          2'd1: mem_load_data = {24'd0, dmem_rdata[15:8]};
          2'd2: mem_load_data = {24'd0, dmem_rdata[23:16]};
          2'd3: mem_load_data = {24'd0, dmem_rdata[31:24]};
        endcase
      end

      3'b101: begin // LHU
        case (mem_addr[1])
          1'b0: mem_load_data = {16'd0, dmem_rdata[15:0]};
          1'b1: mem_load_data = {16'd0, dmem_rdata[31:16]};
        endcase
      end

      default: mem_load_data = dmem_rdata;
    endcase
  end

  // rd_data: memory data for loads, ALU result otherwise
  logic [31:0] mem_rd_data;
  assign mem_rd_data = mem_load ? mem_load_data : mem_alu_result;


  /* lane 0 MEM/WB register */

  logic wb_valid;
  logic [31:0] wb_pc;
  logic [31:0] wb_insn;
  logic [4:0] wb_rd_addr;
  logic wb_rd_we;
  logic [31:0] wb_rd_data;
  logic wb_store;
  logic [31:0] wb_mem_addr;
  logic [31:0] wb_store_data;
  logic [2:0] wb_funct3;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wb_valid <= 1'b0;
      wb_rd_we <= 1'b0;
      wb_store <= 1'b0;
    end

    else begin
      wb_valid <= mem_valid;
      wb_pc <= mem_pc;
      wb_insn <= mem_insn;
      wb_rd_addr <= mem_rd_addr;
      wb_rd_we <= mem_rd_we;
      wb_rd_data <= mem_rd_data;
      wb_store <= mem_store;
      wb_mem_addr <= mem_addr;
      wb_store_data <= mem_store_data;
      wb_funct3 <= mem_funct3;
    end
  end


  /* lane 1 MEM/WB register */

  logic wb1_valid;
  logic [31:0] wb1_pc, wb1_insn;
  logic [4:0] wb1_rd_addr;
  logic wb1_rd_we;
  logic [31:0] wb1_rd_data;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wb1_valid <= 1'b0;
      wb1_rd_we <= 1'b0;
    end

    else begin
      wb1_valid <= mem1_valid;
      wb1_pc <= mem1_pc;
      wb1_insn <= mem1_insn;
      wb1_rd_addr <= mem1_rd_addr;
      wb1_rd_we <= mem1_rd_we;
      wb1_rd_data <= mem1_alu_result;
    end
  end


  /* lane 0 retire trace */

  // mask store data to match spike's byte/half/word reporting
  logic [31:0] wb_store_masked;
  assign wb_store_masked = (wb_funct3 == 3'b000) ? {24'd0, wb_store_data[7:0]} :
                           (wb_funct3 == 3'b001) ? {16'd0, wb_store_data[15:0]} :
                           wb_store_data;

  assign retire_valid = wb_valid;
  assign retire_pc = wb_pc;
  assign retire_insn = wb_insn;
  assign retire_rd = wb_rd_we ? wb_rd_addr : 5'd0;
  assign retire_rd_data = wb_rd_we ? wb_rd_data : 32'd0;
  assign retire_mem_addr = wb_store ? wb_mem_addr : 32'd0;
  assign retire_mem_data = wb_store ? wb_store_masked : 32'd0;


  /* lane 1 retire trace */

  assign retire1_valid = wb1_valid;
  assign retire1_pc = wb1_pc;
  assign retire1_insn = wb1_insn;
  assign retire1_rd = wb1_rd_we ? wb1_rd_addr : 5'd0;
  assign retire1_rd_data = wb1_rd_we ? wb1_rd_data : 32'd0;


  /* performance counters */
  // every cycle is either a retired insn or a lost slot
  // tag each bubble at EX entry with the cause, pipeline to WB

  typedef enum logic [2:0] {
    LOSS_NONE, LOSS_FETCH_EMPTY, LOSS_LOAD_USE, LOSS_FLUSH, LOSS_DIV
  } loss_e;

  // flush kills IF and ID, so the cycle after flush also produces a bubble
  logic flush_recovery;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      flush_recovery <= 1'b0;
    else if (flush)
      flush_recovery <= 1'b1;
    else
      flush_recovery <= 1'b0;
  end

  // classify bubble cause at EX entry
  loss_e ex_loss;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      ex_loss <= LOSS_NONE;
    else if (div_stall)
      ex_loss <= LOSS_NONE;
    else if (stall)
      ex_loss <= LOSS_LOAD_USE;
    else if (flush || flush_recovery)
      ex_loss <= LOSS_FLUSH;
    else if (!issue_valid)
      ex_loss <= LOSS_FETCH_EMPTY;
    else
      ex_loss <= LOSS_NONE;
  end

  // pipeline loss tag through MEM and WB
  // integrated with main pipeline so div_stall bubbling stays in sync
  loss_e mem_loss, wb_loss;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mem_loss <= LOSS_NONE;
      wb_loss <= LOSS_NONE;
    end

    else begin
      mem_loss <= div_stall ? LOSS_DIV : ex_loss;
      wb_loss <= mem_loss;
    end
  end

  // lane 1 slot loss: why didn't lane 1 issue this cycle?
  // piped alongside lane 0 loss tag
  logic ex1_pair_hazard, mem1_pair_hazard, wb1_pair_hazard;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      ex1_pair_hazard <= 1'b0;

    else if (div_stall || stall || flush || flush_recovery || !issue_valid)
      ex1_pair_hazard <= 1'b0;  // lane 0 didn't issue, so lane 1 loss is same cause

    else
      ex1_pair_hazard <= !issue_valid_1;  // lane 0 issued but lane 1 couldn't
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mem1_pair_hazard <= 1'b0;
      wb1_pair_hazard <= 1'b0;
    end

    else begin
      mem1_pair_hazard <= div_done ? 1'b1 : div_stall ? 1'b0 : ex1_pair_hazard;
      wb1_pair_hazard <= mem1_pair_hazard;
    end
  end

  // count at WB
  // lane 0 slot: exactly one of {instret, load_use, flush, fetch_empty}
  // lane 1 slot: either retired (wb1_valid) or lost to pair/structural hazard
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cnt_cycle <= 32'd0;
      cnt_instret <= 32'd0;
      cnt_load_use <= 32'd0;
      cnt_flush <= 32'd0;
      cnt_fetch_empty <= 32'd0;
      cnt_dual <= 32'd0;
      cnt_pair_hazard <= 32'd0;
      cnt_div_stall <= 32'd0;
    end

    else if (!halt) begin
      cnt_cycle <= cnt_cycle + 32'd1;

      if (wb_valid) begin
        cnt_instret <= cnt_instret + 32'd1 + {31'd0, wb1_valid};
        if (wb1_valid)
          cnt_dual <= cnt_dual + 32'd1;
      end

      else begin
        case (wb_loss)
          LOSS_LOAD_USE: cnt_load_use <= cnt_load_use + 32'd1;
          LOSS_FLUSH: cnt_flush <= cnt_flush + 32'd1;
          LOSS_DIV: cnt_div_stall <= cnt_div_stall + 32'd1;
          default: cnt_fetch_empty <= cnt_fetch_empty + 32'd1;
        endcase
      end

      if (wb_valid && !wb1_valid && wb1_pair_hazard)
        cnt_pair_hazard <= cnt_pair_hazard + 32'd1;
    end
  end

endmodule
