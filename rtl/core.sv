// 5-stage RISC-V pipeline (RV32I)
// IF → ID → EX → MEM → WB
// banked instruction memory (even/odd word) for dual-issue fetch
// address captured at posedge, data available one cycle later

module core (
  input logic clk,
  input logic rst_n,

  // instruction memory (banked: even/odd word of aligned pair)
  output logic [31:0] imem_addr,
  input logic [31:0] imem_rdata_lo,
  input logic [31:0] imem_rdata_hi,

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
  output logic [31:0] retire_mem_data,

  // performance counters
  output logic [31:0] cnt_cycle,
  output logic [31:0] cnt_instret,
  output logic [31:0] cnt_load_use,
  output logic [31:0] cnt_flush,
  output logic [31:0] cnt_fetch_empty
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

    else if (!fetch_stall)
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

  // stall fetch when buffer won't have room for 2 entries next cycle
  wire [2:0] fb_next_count = fb_count + {1'b0, push_cnt} - {2'd0, fb_pop};
  assign fetch_stall = (fb_next_count >= 3'd3);

  // issue from buffer head (scalar: 1 per cycle)
  logic issue_valid;
  logic [31:0] issue_pc, issue_insn;

  assign issue_valid = (fb_count > 3'd0);
  assign issue_pc = fb_pc[fb_head];
  assign issue_insn = fb_insn[fb_head];

  logic [1:0] push_cnt;
  assign push_cnt = if_valid ? (if_skip_lo ? 2'd1 : 2'd2) : 2'd0;

  logic fb_pop;
  assign fb_pop = issue_valid && !stall;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n || flush) begin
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

      if (fb_pop)
        fb_head <= fb_head + 2'd1;

      fb_count <= fb_count + {1'b0, push_cnt} - {2'd0, fb_pop};
    end
  end


  /* ID stage: decode + register read */

  logic [31:0] id_insn;
  assign id_insn = issue_insn;

  // instruction fields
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

  logic id_load;
  logic id_store;
  logic id_branch;
  logic id_jal;
  logic id_jalr;

  assign id_use_imm = (id_opcode != OP_ALU_R && id_opcode != OP_BRANCH);
  assign id_use_pc = (id_opcode == OP_AUIPC);
  assign id_load = (id_opcode == OP_LOAD);
  assign id_store = (id_opcode == OP_STORE);
  assign id_branch = (id_opcode == OP_BRANCH);
  assign id_jal = (id_opcode == OP_JAL);
  assign id_jalr = (id_opcode == OP_JALR);
  assign id_rd_we = issue_valid && id_rd_addr != 5'd0 &&
                    (id_opcode == OP_ALU_R || id_opcode == OP_ALU_I ||
                     id_opcode == OP_LUI || id_opcode == OP_AUIPC ||
                     id_opcode == OP_LOAD ||
                     id_opcode == OP_JAL || id_opcode == OP_JALR);

  // register file
  logic [31:0] id_rs1_data, id_rs2_data;

  // LUI has no rs1 field; force x0 so regfile returns 0
  logic [4:0] rf_rs1_addr;
  assign rf_rs1_addr = (id_opcode == OP_LUI) ? 5'd0 : id_rs1_addr;

  regfile u_regfile (
    .clk(clk),
    .rs1a_addr(rf_rs1_addr),
    .rs2a_addr(id_rs2_addr),
    .rs1a_data(id_rs1_data),
    .rs2a_data(id_rs2_data),
    .rs1b_addr(5'd0),
    .rs2b_addr(5'd0),
    .rs1b_data(),
    .rs2b_data(),
    .we_a(wb_rd_we),
    .rd_a_addr(wb_rd_addr),
    .rd_a_data(wb_rd_data),
    .we_b(1'b0),
    .rd_b_addr(5'd0),
    .rd_b_data(32'd0)
  );


  /* load-use stall: if EX has a load whose rd matches an ID source, stall 1 cycle */

  logic stall;
  assign stall = ex_load && ex_rd_addr != 5'd0 &&
                 (ex_rd_addr == rf_rs1_addr || ex_rd_addr == id_rs2_addr);


  /* forwarding: EX and MEM results bypass regfile for RAW hazards */
  // WB→ID is handled by regfile write-through

  logic [31:0] id_rs1_fwd, id_rs2_fwd;

  always_comb begin
    id_rs1_fwd = id_rs1_data;
    id_rs2_fwd = id_rs2_data;

    // MEM→ID (lower priority)
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == rf_rs1_addr)
      id_rs1_fwd = mem_rd_data;
    if (mem_rd_we && mem_rd_addr != 5'd0 && mem_rd_addr == id_rs2_addr)
      id_rs2_fwd = mem_rd_data;

    // EX→ID (higher priority, most recent)
    // JAL/JALR forward PC+4, others forward ALU result
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == rf_rs1_addr)
      id_rs1_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_alu_result;
    if (ex_rd_we && ex_rd_addr != 5'd0 && ex_rd_addr == id_rs2_addr)
      id_rs2_fwd = (ex_jal || ex_jalr) ? ex_link_pc : ex_alu_result;
  end


  /* ID/EX register */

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
  logic ex_load;
  logic ex_store;
  logic ex_branch;
  logic ex_jal;
  logic ex_jalr;
  logic [2:0] ex_funct3;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ex_valid <= 1'b0;
      ex_rd_we <= 1'b0;
      ex_load <= 1'b0;
      ex_store <= 1'b0;
      ex_branch <= 1'b0;
      ex_jal <= 1'b0;
      ex_jalr <= 1'b0;
    end

    else if (stall || flush) begin
      // insert bubble
      ex_valid <= 1'b0;
      ex_rd_we <= 1'b0;
      ex_load <= 1'b0;
      ex_store <= 1'b0;
      ex_branch <= 1'b0;
      ex_jal <= 1'b0;
      ex_jalr <= 1'b0;
    end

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
      ex_load <= id_load;
      ex_store <= id_store;
      ex_branch <= id_branch;
      ex_jal <= id_jal;
      ex_jalr <= id_jalr;
      ex_funct3 <= id_funct3;
    end
  end


  /* EX stage: ALU */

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


  /* EX stage: branch comparator */

  logic ex_branch_taken;

  always_comb begin
    case (ex_funct3)
      3'b000: ex_branch_taken = (ex_rs1_data == ex_rs2_data); // BEQ
      3'b001: ex_branch_taken = (ex_rs1_data != ex_rs2_data); // BNE
      3'b100: ex_branch_taken = ($signed(ex_rs1_data) < $signed(ex_rs2_data)); // BLT
      3'b101: ex_branch_taken = ($signed(ex_rs1_data) >= $signed(ex_rs2_data)); // BGE
      3'b110: ex_branch_taken = (ex_rs1_data < ex_rs2_data); // BLTU
      3'b111: ex_branch_taken = (ex_rs1_data >= ex_rs2_data); // BGEU
      default: ex_branch_taken = 1'b0;
    endcase
  end

  // flush IF and ID when a branch is taken or a jump executes
  logic flush;
  logic [31:0] ex_target;

  assign flush = ex_valid && ((ex_branch && ex_branch_taken) || ex_jal || ex_jalr);

  // branch/JAL target = pc + imm, JALR target = (rs1 + imm) & ~1
  assign ex_target = ex_jalr ? (ex_alu_result & 32'hFFFF_FFFE) :
                     (ex_pc + ex_imm);

  // JAL/JALR write pc+4 to rd
  logic [31:0] ex_link_pc;
  assign ex_link_pc = ex_pc + 32'd4;


  /* EX/MEM register */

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

    else begin
      mem_valid <= ex_valid;
      mem_pc <= ex_pc;
      mem_insn <= ex_insn;
      mem_rd_addr <= ex_rd_addr;
      mem_rd_we <= ex_rd_we;
      mem_alu_result <= (ex_jal || ex_jalr) ? ex_link_pc : ex_alu_result;
      mem_load <= ex_load;
      mem_store <= ex_store;
      mem_funct3 <= ex_funct3;
      mem_addr <= ex_alu_result;
      mem_store_data <= ex_rs2_data;
    end
  end

  // data memory interface (loads and stores share the address)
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
        case (mem_addr[1:0])
          2'd0: mem_load_data = {{24{dmem_rdata[7]}}, dmem_rdata[7:0]};
          2'd1: mem_load_data = {{24{dmem_rdata[15]}}, dmem_rdata[15:8]};
          2'd2: mem_load_data = {{24{dmem_rdata[23]}}, dmem_rdata[23:16]};
          2'd3: mem_load_data = {{24{dmem_rdata[31]}}, dmem_rdata[31:24]};
        endcase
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


  /* MEM/WB register */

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


  /* retire trace */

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


  /* performance counters */
  // every cycle is either a retired insn or a lost slot
  // tag each bubble at EX entry with the cause, pipeline to WB

  typedef enum logic [1:0] {
    LOSS_NONE, LOSS_FETCH_EMPTY, LOSS_LOAD_USE, LOSS_FLUSH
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
  loss_e mem_loss, wb_loss;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mem_loss <= LOSS_NONE;
      wb_loss <= LOSS_NONE;
    end

    else begin
      mem_loss <= ex_loss;
      wb_loss <= mem_loss;
    end
  end

  // count at WB: each cycle is exactly one of {instret, load_use, flush, fetch_empty}
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cnt_cycle <= 32'd0;
      cnt_instret <= 32'd0;
      cnt_load_use <= 32'd0;
      cnt_flush <= 32'd0;
      cnt_fetch_empty <= 32'd0;
    end

    else begin
      cnt_cycle <= cnt_cycle + 32'd1;

      if (wb_valid)
        cnt_instret <= cnt_instret + 32'd1;

      else begin
        case (wb_loss)
          LOSS_LOAD_USE: cnt_load_use <= cnt_load_use + 32'd1;
          LOSS_FLUSH: cnt_flush <= cnt_flush + 32'd1;
          default: cnt_fetch_empty <= cnt_fetch_empty + 32'd1;
        endcase
      end
    end
  end

endmodule
