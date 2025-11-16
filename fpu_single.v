// -----------------------------------------------------------------------------
// fpu_single.v  ?  very simple "FPU" shell (integer-based add/sub/mul/div)
// NOTE:
//   This is NOT a true IEEE-754 implementation. It treats the 32-bit inputs
//   as integers and performs integer arithmetic.
//   For your RTL milestone, this is fine to prove integration.
//   Later you can replace the internal case with a real FP datapath if needed.
// -----------------------------------------------------------------------------

module fpu_single (
  input  wire        clk,
  input  wire        rst_n,
  input  wire        req,        // pulse to start operation
  input  wire [31:0] a,          // operand A
  input  wire [31:0] b,          // operand B
  input  wire [2:0]  op,         // 000:add 001:sub 010:mul 011:div (optional)
  output reg         ready,      // pulses high when result is valid
  output reg  [31:0] y,          // "result"
  output reg  [4:0]  fflags      // {NV, DZ, OF, UF, NX} - here mostly 0
);

  // Simple 1-cycle "compute" on req
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ready  <= 1'b0;
      y      <= 32'h0;
      fflags <= 5'b0;
    end else begin
      // default: not ready unless we see a request
      ready  <= 1'b0;
      fflags <= 5'b0;

      if (req) begin
        case (op)
          3'b000: begin // "add"
            y <= a + b;
          end
          3'b001: begin // "sub"
            y <= a - b;
          end
          3'b010: begin // "mul"
            y <= a * b;
          end
          3'b011: begin // "div"
            if (b != 32'h0) begin
              y      <= a / b;
              fflags <= 5'b0;       // no flags
            end else begin
              y      <= 32'h0;      // arbitrary
              fflags <= 5'b01000;   // set "divide-by-zero" bit (DZ)
            end
          end
          default: begin
            y      <= 32'h0;
            fflags <= 5'b0;
          end
        endcase

        // result is considered valid this cycle
        ready <= 1'b1;
      end
    end
  end

endmodule

