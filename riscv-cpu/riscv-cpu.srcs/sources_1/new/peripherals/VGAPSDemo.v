`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// VGAPSDemo —— 外设板级验证 demo（成员 B 独立烧录验证用，不含 CPU 内核）
//
//   功能：
//     1. PixelClock：100MHz → 25.175MHz 像素时钟（MMCM）；
//     2. VGA：上电填充彩色方块（遍历 16 色调色板，方块字符 0xDB）；
//     3. PS/2：屏幕左上角显示诊断区（第 1 行）：
//         列0-1  最新扫描码 2 位十六进制（白字，高位在前）
//         列2-5  校验通过的帧计数（灰字）——PIC24 枚举成功后至少为 0001（BAT=AA）
//         列6-9  PS2_CLK 下降沿计数（灰字）——与帧计数对照可定位链路：
//                边沿≈0 → 上游完全没发数据；边沿≈帧数×11 → 全部解析成功；
//                边沿≫帧数×11 → 线上有帧但解析失败（帧格式问题）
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
    // 接收器复位与显示复位解耦：POR 前 100ms 期间 VGA 显示复位，但接收器只在前 1ms 复位，
    // 避免“枚举快的键盘其 BAT(0xAA) 落在长复位窗口内被丢弃”导致的差异（狼蛛有 AA、K106 没有）。
    reg [16:0] rx_por = 17'd0;
    always @(posedge CLK100) begin
        if (rx_por < 17'd100_000) rx_por <= rx_por + 17'd1;
    end
    wire rx_rst = (rx_por < 17'd100_000);

    wire [7:0] scancode;
    wire       scancode_valid;
    KeyController keyboard (
        .CLK(CLK100), .RST(rx_rst),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .scancode(scancode), .scancode_valid(scancode_valid),
        .fifo_data(), .fifo_count(), .fifo_empty(), .fifo_full(), .fifo_overflow(),
        .fifo_pop(1'b0), .overflow_clr(1'b0)
    );

    // ---------------- 扫描码同步到 pclk 域（两拍同步） ----------------
    reg [7:0] code_s1 = 8'd0, code_s2 = 8'd0;
    always @(posedge pclk) begin
        code_s1   <= scancode;
        code_s2   <= code_s1;
    end

    // ---------------- 帧计数（CLK100 域统计 scancode_valid，两拍同步到 pclk 域） ----------------
    // 诊断语义：若“接上键盘只显示 AA、计数停在 0001”，说明 FPGA 之后再没收到任何校验通过的帧。
    reg [15:0] frame_cnt = 16'd0;
    always @(posedge CLK100) begin
        if (rst) frame_cnt <= 16'd0;
        else if (scancode_valid) frame_cnt <= frame_cnt + 16'd1;
    end
    reg [15:0] cnt_s1 = 16'd0, cnt_s2 = 16'd0;
    always @(posedge pclk) begin
        cnt_s1 <= frame_cnt;
        cnt_s2 <= cnt_s1;
    end

    // ---------------- PS2_CLK 下降沿计数（CLK100 域，两拍同步到 pclk 域） ----------------
    // 诊断语义：与帧计数对照即可定位链路——
    //   边沿数≈0                → PIC24 完全没发东西（上游 USB/固件问题）；
    //   边沿数≈帧数×11          → 帧全部解析成功；
    //   边沿数远大于帧数×11     → 线上有帧但校验/解析不过（帧格式问题）。
    reg        clk_s1 = 1'b1, clk_s2 = 1'b1, clk_s2_d = 1'b1;
    reg [15:0] clk_edge_cnt = 16'd0;
    always @(posedge CLK100) begin
        clk_s1 <= PS2_CLK;
        clk_s2 <= clk_s1;
        clk_s2_d <= clk_s2;
        if (rst) clk_edge_cnt <= 16'd0;
        else if (clk_s2_d & ~clk_s2) clk_edge_cnt <= clk_edge_cnt + 16'd1;
    end
    reg [15:0] clkc_s1 = 16'd0, clkc_s2 = 16'd0;
    always @(posedge pclk) begin
        clkc_s1 <= clk_edge_cnt;
        clkc_s2 <= clkc_s1;
    end

    // ---------------- 帧缓冲写（pclk 域）：先填彩块，后持续刷新左上角诊断区 ----------------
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

    // 回显（白字）：列0=扫描码高半字节、列1=低半字节（CharFB 约定 word[15:0]=列0，字序已修正）
    wire [15:0] key_cell_hi = {4'h1, 4'h0, hexchar(code_s2[7:4])};
    wire [15:0] key_cell_lo = {4'h1, 4'h0, hexchar(code_s2[3:0])};
    wire [31:0] key_word    = {key_cell_lo, key_cell_hi};
    // 帧计数（灰字，4 位十六进制）：列2=[15:12] 列3=[11:8] 列4=[7:4] 列5=[3:0]
    wire [15:0] cnt_h3 = {4'h9, 4'h0, hexchar(cnt_s2[15:12])};
    wire [15:0] cnt_h2 = {4'h9, 4'h0, hexchar(cnt_s2[11:8])};
    wire [15:0] cnt_l2 = {4'h9, 4'h0, hexchar(cnt_s2[7:4])};
    wire [15:0] cnt_l1 = {4'h9, 4'h0, hexchar(cnt_s2[3:0])};
    wire [31:0] cnt_word_hi = {cnt_h2, cnt_h3};   // 列2-3
    wire [31:0] cnt_word_lo = {cnt_l1, cnt_l2};   // 列4-5
    // PS2_CLK 下降沿计数（灰字）：列6=[15:12] 列7=[11:8] 列8=[7:4] 列9=[3:0]
    wire [15:0] cc_h3 = {4'h9, 4'h0, hexchar(clkc_s2[15:12])};
    wire [15:0] cc_h2 = {4'h9, 4'h0, hexchar(clkc_s2[11:8])};
    wire [15:0] cc_l2 = {4'h9, 4'h0, hexchar(clkc_s2[7:4])};
    wire [15:0] cc_l1 = {4'h9, 4'h0, hexchar(clkc_s2[3:0])};
    wire [31:0] clkc_word_hi = {cc_h2, cc_h3};    // 列6-7
    wire [31:0] clkc_word_lo = {cc_l1, cc_l2};    // 列8-9

    // 填充完成后循环刷新诊断区五个字（双口 BRAM 与 VGA 读端口无冲突）
    reg [2:0] echo_phase = 3'd0;
    always @(posedge pclk) begin
        if (rst) echo_phase <= 3'd0;
        else if (fill_done) echo_phase <= (echo_phase == 3'd4) ? 3'd0 : echo_phase + 3'd1;
    end

    wire        fill_we = !fill_done && !rst;
    wire        fb_we   = fill_we | (!rst && fill_done);
    wire [10:0] fb_addr = fill_we ? fill_addr : {8'd0, echo_phase};
    wire [31:0] fb_din  = fill_we ? pattern_word :
                          (echo_phase == 3'd0) ? key_word :
                          (echo_phase == 3'd1) ? cnt_word_hi :
                          (echo_phase == 3'd2) ? cnt_word_lo :
                          (echo_phase == 3'd3) ? clkc_word_hi : clkc_word_lo;

    // ---------------- VGA 控制器 ----------------
    VGA vga (
        .pclk(pclk), .RST(rst),
        .clk_a(pclk), .we_a(fb_we), .be_a(4'b1111),
        .addr_a(fb_addr), .din_a(fb_din),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );

endmodule
