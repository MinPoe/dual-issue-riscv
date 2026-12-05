// UART transmitter, 8N1
// active when wr_en pulsed with data on wr_data[7:0]
// ready high when idle, low while shifting out

module uart_tx #(
  parameter CLKS_PER_BIT = 434  // 50 MHz / 115200
)(
  input logic clk,
  input logic rst_n,

  // bus interface
  input logic wr_en,
  input logic [7:0] wr_data,
  output logic ready,

  // serial output
  output logic tx
);

  typedef enum logic [1:0] {
    S_IDLE,
    S_START,
    S_DATA,
    S_STOP
  } st_e;

  st_e state;
  localparam CNT_W = $clog2(CLKS_PER_BIT) > 0 ? $clog2(CLKS_PER_BIT) : 1;
  localparam [CNT_W-1:0] BAUD_MAX = CNT_W'(CLKS_PER_BIT - 1);
  logic [CNT_W-1:0] baud_cnt;
  logic [2:0] bit_idx;
  logic [7:0] shift;

  assign ready = (state == S_IDLE);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state <= S_IDLE;
      baud_cnt <= '0;
      bit_idx <= 3'd0;
      shift <= 8'd0;
      tx <= 1'b1;  // idle high
    end

    else begin
      case (state)
        S_IDLE: begin
          tx <= 1'b1;
          if (wr_en) begin
            shift <= wr_data;
            state <= S_START;
            baud_cnt <= '0;
          end
        end

        S_START: begin
          tx <= 1'b0;  // start bit
          if (baud_cnt == BAUD_MAX) begin
            baud_cnt <= '0;
            bit_idx <= 3'd0;
            state <= S_DATA;
          end

          else begin
            baud_cnt <= baud_cnt + 1;
          end
        end

        S_DATA: begin
          tx <= shift[bit_idx];
          if (baud_cnt == BAUD_MAX) begin
            baud_cnt <= '0;
            if (bit_idx == 3'd7)
              state <= S_STOP;

            else
              bit_idx <= bit_idx + 3'd1;
          end

          else begin
            baud_cnt <= baud_cnt + 1;
          end
        end

        S_STOP: begin
          tx <= 1'b1;  // stop bit
          if (baud_cnt == BAUD_MAX) begin
            baud_cnt <= '0;
            state <= S_IDLE;
          end

          else begin
            baud_cnt <= baud_cnt + 1;
          end
        end
      endcase
    end
  end

endmodule
