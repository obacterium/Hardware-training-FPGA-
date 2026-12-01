`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// VGACtrl —— VGA 行场时序发生器（640×480 @ 60Hz，INTERFACE.md §4.6）
//
//   行：HSYNC 96，前肩 16，显示 640，后肩 48，合计 800
//   场：VSYNC 2，  前肩 10，显示 480，后肩 33，合计 525
//   HSYNC / VSYNC 为低有效（同步脉冲期间为低）。
//   active=1 时 x∈[0,639]、y∈[0,479] 为显示区像素坐标；否则 x/y 钳为 0。
//////////////////////////////////////////////////////////////////////////////////

module VGACtrl #(
    parameter H_ACTIVE = 640, H_FRONT = 16, H_SYNC = 96, H_BACK = 48,
    parameter V_ACTIVE = 480, V_FRONT = 10, V_SYNC  = 2,  V_BACK = 33
    )(
    input            pclk,     // 像素时钟（25.175MHz）
    input            RST,
    output reg       hsync,
    output reg       vsync,
    output reg [9:0] x,        // 显示区列坐标（0..639）
    output reg [9:0] y,        // 显示区行坐标（0..479）
    output reg       active    // 显示区使能（含边框在内的有效像素区域）
    );

    localparam H_TOTAL = H_ACTIVE + H_FRONT + H_SYNC + H_BACK;   // 800
    localparam V_TOTAL = V_ACTIVE + V_FRONT + V_SYNC + V_BACK;   // 525

    reg [9:0] hcount = 10'd0;
    reg [9:0] vcount = 10'd0;

    always @(posedge pclk) begin
        if (RST) begin
            hcount <= 10'd0;
            vcount <= 10'd0;
        end else if (hcount == H_TOTAL - 1) begin
            hcount <= 10'd0;
            vcount <= (vcount == V_TOTAL - 1) ? 10'd0 : vcount + 1'b1;
        end else begin
            hcount <= hcount + 1'b1;
        end
    end

    always @(*) begin
        hsync = (hcount < H_SYNC) ? 1'b0 : 1'b1;
        vsync = (vcount < V_SYNC)  ? 1'b0 : 1'b1;

        if ((hcount >= H_SYNC + H_BACK) && (hcount < H_SYNC + H_BACK + H_ACTIVE) &&
            (vcount >= V_SYNC + V_BACK) && (vcount < V_SYNC + V_BACK + V_ACTIVE)) begin
            active = 1'b1;
            x = hcount - (H_SYNC + H_BACK);
            y = vcount - (V_SYNC + V_BACK);
        end else begin
            active = 1'b0;
            x = 10'd0;
            y = 10'd0;
        end
    end

endmodule
