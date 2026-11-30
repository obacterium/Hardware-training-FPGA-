`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// VGAPSDemo —— 外设板级验证 demo（成员 B 独立烧录验证用，不含 CPU 内核）
//
//   功能：
//     1. PixelClock：100MHz → 25.175MHz 像素时钟（MMCM）；
//     2. VGA：上电填充彩色方块（遍历 16 色调色板，方块字符 0xDB）；
//     3. PS/2：接收键盘扫描码，把最新扫描码的 2 位十六进制显示在屏幕左上角。
//
//   板载资源：CLK100、VGA_R/G/B、VGA_HS/VGA_VS、PS2_CLK/PS2_DATA。
//   （本模块仅用于外设单独验收；正式游戏由组长在 Nexys4DDRTop 中集成。）
//////////////////////////////////////////////////////////////////////////////////

module VGAPSDemo(
    input        CLK100,     // 100MHz 板级时钟
    input        PS2_CLK,
    input        PS2_DATA,
    output [3:0] VGA_R,
    output [3:0] VGA_G,
    output [3:0] VGA_B,
    output       VGA_HS,
    output       VGA_VS
    );

    // ---------------- 上电复位（约 100ms） ----------------
    reg [23:0] por_cnt = 24'd0;
    wire por_active = (por_cnt < 24'd10_000_000);
    always @(posedge CLK100) begin
        if (por_active) por_cnt <= por_cnt + 1'b1;
    end
    wire rst = por_active;

    // ---------------- 像素时钟 ----------------
    wire pclk;
    wire locked;
    PixelClock pixel_clk (
        .CLK100(CLK100), .RST(1'b0),
        .PCLK(pclk), .LOCKED(locked)
    );

    // ---------------- PS/2 键盘 ----------------
    wire [7:0] scancode;
    wire       scancode_valid;
    KeyController keyboard (
        .CLK(CLK100), .RST(rst),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .scancode(scancode), .scancode_valid(scancode_valid),
        .fifo_data(), .fifo_count(), .fifo_empty(), .fifo_full(), .fifo_overflow(),
        .fifo_pop(1'b0), .overflow_clr(1'b0)
    );

    // ---------------- 扫描码同步到 pclk 域（两拍同步 + 变化检测） ----------------
    reg [7:0] code_s1 = 8'd0, code_s2 = 8'd0;
    reg [7:0] code_prev = 8'd0;
    always @(posedge pclk) begin
        code_s1   <= scancode;
        code_s2   <= code_s1;
        code_prev <= code_s2;
    end
    wire key_changed = (code_s2 !== code_prev) && !rst;

    // ---------------- 帧缓冲写（pclk 域）：先填彩块，后回显扫描码 ----------------
    reg [10:0] fill_addr = 11'd0;
    reg        fill_done = 1'b0;
    always @(posedge pclk) begin
        if (rst) begin
            fill_addr <= 11'd0;
            fill_done <= 1'b0;
        end else if (!fill_done) begin
            if (fill_addr == 11'd1199) fill_done <= 1'b1;
            else fill_addr <= fill_addr + 1'b1;
        end
    end

    // 十六进制数字 → 字符码
    function [7:0] hexchar(input [3:0] d);
    begin
        hexchar = (d < 4'd10) ? (8'h30 + d) : (8'h41 + d - 4'd10);
    end
    endfunction

    // 填充图案：方块 0xDB，前景色按地址低 4 位遍历 16 色调色板
    wire [3:0]  fill_fg = fill_addr[3:0];
    wire [15:0] fill_cell = {fill_fg, 4'b0, 8'hDB};
    wire [31:0] pattern_word = {fill_cell, fill_cell};

    // 回显：白字显示 code_s2 的高/低半字节
    wire [15:0] key_cell_hi = {4'h1, 4'h0, hexchar(code_s2[7:4])};
    wire [15:0] key_cell_lo = {4'h1, 4'h0, hexchar(code_s2[3:0])};
    wire [31:0] key_word = {key_cell_hi, key_cell_lo};

    wire        fill_we = !fill_done && !rst;
    wire        key_we  = fill_done && key_changed;
    wire        fb_we   = fill_we | key_we;
    wire [10:0] fb_addr = fill_we ? fill_addr : 11'd0;
    wire [31:0] fb_din  = fill_we ? pattern_word : key_word;

    // ---------------- VGA 控制器 ----------------
    VGA vga (
        .pclk(pclk), .RST(rst),
        .clk_a(pclk), .we_a(fb_we), .be_a(4'b1111),
        .addr_a(fb_addr), .din_a(fb_din),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );

endmodule
