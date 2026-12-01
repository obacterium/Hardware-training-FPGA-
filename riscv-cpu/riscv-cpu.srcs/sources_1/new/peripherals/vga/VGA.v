`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// VGA —— 字符模式 VGA 控制器顶层（INTERFACE.md §4）
//
//   组合 VGACtrl（时序）+ CharFB（帧缓冲）+ FontROM（字库）+ Palette（调色板），
//   输出 640×480@60Hz 的 VGA 信号（RGB 各 4bit + HS + VS）。
//
//   像素流水（3 级，帧缓冲读 1 拍 + 字库读 1 拍 + 末级组合逻辑 1 拍）：
//     S0: (x,y) → 帧缓冲字地址；S1: 帧缓冲字 → 格(字符码+颜色) → 字库地址；
//     S2: 字库字节 → 像素点。行场同步信号同步延迟 3 拍，保证数据与同步对齐。
//
//   CPU 写端口（A 口）供软件/上层写帧缓冲：clk_a=cpu_clock，addr_a=字节地址[12:2]，
//   be_a=字节使能（sw/sh/sb），din_a=写数据，we_a=写使能。详细地址计算见 INTERFACE.md §4.3。
//////////////////////////////////////////////////////////////////////////////////

module VGA #(
    parameter FONT_FILE = "font8x16.mem"
    )(
    input            pclk,     // 像素时钟（25.175MHz，来自 PixelClock/MMCM）
    input            RST,
    // ---- CPU 帧缓冲写端口（A 口） ----
    input            clk_a,    // CPU 写时钟（cpu_clock）
    input            we_a,     // 写使能
    input  [3:0]     be_a,     // 字节使能
    input  [10:0]    addr_a,   // 字地址 0..1199（= 字节地址[12:2]）
    input  [31:0]    din_a,
    // ---- VGA 输出 ----
    output [3:0]     VGA_R,
    output [3:0]     VGA_G,
    output [3:0]     VGA_B,
    output           VGA_HS,
    output           VGA_VS
    );

    wire [9:0] x, y;
    wire       active;
    wire       hsync, vsync;

    VGACtrl timing (
        .pclk(pclk), .RST(RST),
        .hsync(hsync), .vsync(vsync),
        .x(x), .y(y), .active(active)
    );

    // 字符网格：row=y/16(0..29), col=x/8(0..79)
    wire [5:0]  row = y[9:4];
    wire [6:0]  col = x[9:3];
    // 帧缓冲字地址 = row*40 + col/2（每字 2 格）
    wire [10:0] fb_raddr = row * 40 + col[6:1];

    wire [31:0] fb_word;
    CharFB framebuf (
        .clk_a(clk_a), .we_a(we_a), .be_a(be_a), .addr_a(addr_a), .din_a(din_a),
        .clk_b(pclk),  .addr_b(fb_raddr), .dout_b(fb_word)
    );

    // ---------------- 流水第 1 级（捕获格内坐标与同步） ----------------
    reg [2:0] col3_1 = 3'd0;   // x%8
    reg [3:0] row4_1 = 4'd0;   // y%16
    reg       odd_1  = 1'b0;   // 奇数列（col 的最低位）
    reg       active_1 = 1'b0, hsync_1 = 1'b1, vsync_1 = 1'b1;

    always @(posedge pclk) begin
        if (RST) begin
            col3_1   <= 3'd0;
            row4_1   <= 4'd0;
            odd_1    <= 1'b0;
            active_1 <= 1'b0;
            hsync_1  <= 1'b1;
            vsync_1  <= 1'b1;
        end else begin
            col3_1   <= x[2:0];
            row4_1   <= y[3:0];
            odd_1    <= col[0];
            active_1 <= active;
            hsync_1  <= hsync;
            vsync_1  <= vsync;
        end
    end

    // ---------------- 流水第 2 级（选格：字符码 + 颜色） ----------------
    reg [7:0] char_2 = 8'h20;
    reg [3:0] fg_2 = 4'd0, bg_2 = 4'd0;
    reg [2:0] col3_2 = 3'd0;
    reg [3:0] row4_2 = 4'd0;
    reg       active_2 = 1'b0, hsync_2 = 1'b1, vsync_2 = 1'b1;

    always @(posedge pclk) begin
        if (RST) begin
            char_2   <= 8'h20;
            fg_2     <= 4'd0;
            bg_2     <= 4'd0;
            col3_2   <= 3'd0;
            row4_2   <= 4'd0;
            active_2 <= 1'b0;
            hsync_2  <= 1'b1;
            vsync_2  <= 1'b1;
        end else begin
            // 偶列：格=word[15:0]；奇列：格=word[31:16]
            char_2   <= odd_1 ? fb_word[23:16] : fb_word[7:0];
            fg_2     <= odd_1 ? fb_word[31:28] : fb_word[15:12];
            bg_2     <= odd_1 ? fb_word[27:24] : fb_word[11:8];
            col3_2   <= col3_1;
            row4_2   <= row4_1;
            active_2 <= active_1;
            hsync_2  <= hsync_1;
            vsync_2  <= vsync_1;
        end
    end

    // 字库地址 = 字符码×16 + 行号
    wire [11:0] font_addr = {char_2, row4_2};
    wire [7:0]  font_byte;
    FontROM #(.FONT_FILE(FONT_FILE)) fontrom (
        .pclk(pclk), .addr(font_addr), .data(font_byte)
    );

    // ---------------- 流水第 3 级（点阵 → 像素颜色） ----------------
    reg [2:0] col3_3 = 3'd0;
    reg [3:0] fg_3 = 4'd0, bg_3 = 4'd0;
    reg       active_3 = 1'b0, hsync_3 = 1'b1, vsync_3 = 1'b1;

    always @(posedge pclk) begin
        if (RST) begin
            col3_3   <= 3'd0;
            fg_3     <= 4'd0;
            bg_3     <= 4'd0;
            active_3 <= 1'b0;
            hsync_3  <= 1'b1;
            vsync_3  <= 1'b1;
        end else begin
            col3_3   <= col3_2;
            fg_3     <= fg_2;
            bg_3     <= bg_2;
            active_3 <= active_2;
            hsync_3  <= hsync_2;
            vsync_3  <= vsync_2;
        end
    end

    // 像素点：bit7 对应该行最左像素
    wire       pixel_on = font_byte[7 - col3_3];
    wire [11:0] rgb;
    Palette palette (.index(pixel_on ? fg_3 : bg_3), .rgb(rgb));

    assign VGA_R  = active_3 ? rgb[11:8] : 4'b0;
    assign VGA_G  = active_3 ? rgb[7:4]  : 4'b0;
    assign VGA_B  = active_3 ? rgb[3:0]  : 4'b0;
    assign VGA_HS = hsync_3;
    assign VGA_VS = vsync_3;

endmodule
