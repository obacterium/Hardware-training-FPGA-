`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// TetrisTop —— 俄罗斯方块游戏顶层（可直接综合/烧录上板游玩）
//
//   组成：
//     1. RedirectPipelineRiscV（重定向流水线 CPU：MMIO 寄存器组 + 硬件键盘 FIFO
//        + 帧缓冲写通道，程序装载 mem/game.mem）；
//     2. PixelClock（MMCM：100MHz → 25MHz 像素时钟）；
//     3. VGA 字符控制器（640×480@60Hz，80×30 字符帧缓冲）。
//
//   要点：
//     * CPU 主频 = 100MHz/(2×25) = 2MHz（游戏约 60Hz 逻辑帧，帧预算见 software/tetris/README.md）；
//     * 帧缓冲窗口 0xFFFF_1000~0xFFFF_1FFF 与 MMIO 寄存器区（0xFFFF_0000~0xFFFF_0FFF）互斥译码；
//     * 键盘经板载 PIC24 的 PS/2 仿真接口输入，请使用"保守 Boot 键盘"（如 CHERRY KC100，
//       选型注意见 README §8.1）；
//     * SW[2:0]=111 数码管显示 MMIO SEG7 寄存器（分数/等级）；SW[15]=1 时 LED 归游戏控制；
//     * 键盘活动监视器（硬件层）：屏幕左上角第 1 行显示进入 FPGA 的原始 PS/2 数据，
//       用于区分键盘问题发生在硬件（码没进 FPGA）还是软件（码进了但游戏驱动未处理）：
//         列0-1 最新扫描码（白字，2 位十六进制）
//         列2-5 校验通过的帧计数（灰字，4 位十六进制；BAT 0xAA 为一帧）
//         列6-9 PS2_CLK 下降沿计数（灰字，4 位十六进制；每帧 11 个下降沿）
//         列10-11 游戏最近弹出（读 KEY_DATA）的键码（白字）
//         列12-15 游戏弹出计数（灰字）
//       （游戏自身不使用第 1 行，监视器持续刷新覆盖，不影响游戏画面。）
//     * 板级 UART 日志器：BoardLogger 通过板载 USB-UART（115200 8N1）回传
//       "K <毫秒> <帧字节>" / "R <毫秒> <弹出字节>" / "T <毫秒32>" 行，供 PC 串口工具保存分析。
//////////////////////////////////////////////////////////////////////////////////

module TetrisTop(
    input         CLK100,
    input         RST,
    input         Go,
    input         IR1,
    input         IR2,
    input         IR3,
    input  [15:0] SW,
    input         PS2_CLK,
    input         PS2_DATA,
    output [3:0]  VGA_R,
    output [3:0]  VGA_G,
    output [3:0]  VGA_B,
    output        VGA_HS,
    output        VGA_VS,
    output        UART_TXD,     // 板级日志串口（115200 8N1，接 USB-UART TXD 引脚 C4）
    output [7:0]  SEG,
    output [7:0]  AN,
    output [15:0] LED
    );

    // ---------- 上电复位（VGA 链约 100ms；CPU 侧 POR 由内核自理） ----------
    reg [23:0] por_cnt = 24'd0;
    wire por_active = (por_cnt < 24'd10_000_000);
    always @(posedge CLK100) begin
        if (por_active) por_cnt <= por_cnt + 1'b1;
    end
    wire vga_rst = por_active;

    // ---------- 像素时钟（MMCM：100MHz → 25MHz，800×525 下 59.52Hz 帧率） ----------
    wire pclk;
    wire locked;
    PixelClock pixel_clk (
        .CLK100(CLK100), .RST(1'b0),
        .PCLK(pclk), .LOCKED(locked)
    );

    // ---------- CPU（含 MMIO + 键盘 FIFO + 帧缓冲写通道） ----------
    wire        cpu_clk;
    wire        fb_we;
    wire [10:0] fb_addr;
    wire [3:0]  fb_be;
    wire [31:0] fb_din;
    wire [7:0]  key_pop;
    wire        key_pop_valid;
    wire [7:0]  mon_code;     // 监视器接收器的输出（声明前置，供日志器/显示共用）
    wire        mon_valid;

    RedirectPipelineRiscV #(
        .CPU_CLOCK_INTERVAL(25),       // 2MHz
        .DISPLAY_CLOCK_INTERVAL(50_000),
        .POR_CYCLES(5_000_000),
        .MEM_FILE("../../mem/game.mem")   // 相对 stages/IF.v 所在目录解析
    ) cpu (
        .CLK(CLK100), .RST(RST), .Go(Go),
        .IR1(IR1), .IR2(IR2), .IR3(IR3),
        .DebugSel(SW[2:0]), .SW(SW),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .W1(), .W2(), .W3(), .LED(LED),
        .SEG(SEG), .AN(AN),
        .PC(), .IR(), .RDin(), .MDin(), .LedData(),
        .RegWrite(), .MemWrite(),
        .CPU_CLK(cpu_clk), .FB_WE(fb_we), .FB_ADDR(fb_addr), .FB_BE(fb_be), .FB_DIN(fb_din),
        .KEY_POP(key_pop), .KEY_POP_VALID(key_pop_valid)
    );

    // ---------- 板级 UART 日志器（纯旁路监听，输出格式见 BoardLogger 头注释） ----------
    BoardLogger logger (
        .CLK(CLK100), .RST(vga_rst),
        .PS2_VALID(mon_valid), .PS2_CODE(mon_code),
        .KEY_POP_VALID(key_pop_valid), .KEY_POP(key_pop),
        .TX(UART_TXD)
    );

    // ---------- 键盘活动监视器（硬件层诊断，左上角覆盖显示） ----------
    // 短复位（1ms）：避免"枚举快的键盘 BAT 落在长复位窗内被吞"（同 VGAPSDemo 教训）
    reg [16:0] mon_rx_por = 17'd0;
    always @(posedge CLK100) begin
        if (mon_rx_por < 17'd100_000) mon_rx_por <= mon_rx_por + 17'd1;
    end
    wire mon_rx_rst = (mon_rx_por < 17'd100_000);

    PS2Receiver mon_rx (
        .CLK(CLK100), .RST(mon_rx_rst),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .scancode(mon_code), .valid(mon_valid)
    );

    // 帧计数（校验通过）与 PS2_CLK 下降沿计数（CLK100 域）
    reg [15:0] mon_frames = 16'd0;
    always @(posedge CLK100) begin
        if (mon_rx_rst) mon_frames <= 16'd0;
        else if (mon_valid) mon_frames <= mon_frames + 16'd1;
    end
    reg        mon_clk_s1 = 1'b1, mon_clk_s2 = 1'b1, mon_clk_s2_d = 1'b1;
    reg [15:0] mon_edges = 16'd0;
    always @(posedge CLK100) begin
        mon_clk_s1 <= PS2_CLK;
        mon_clk_s2 <= mon_clk_s1;
        mon_clk_s2_d <= mon_clk_s2;
        if (mon_rx_rst) mon_edges <= 16'd0;
        else if (mon_clk_s2_d & ~mon_clk_s2) mon_edges <= mon_edges + 16'd1;
    end
    // 游戏侧弹出计数（KEY_DATA 读次数，CLK100 域）
    reg [15:0] mon_pop_cnt = 16'd0;
    always @(posedge CLK100) begin
        if (mon_rx_rst) mon_pop_cnt <= 16'd0;
        else if (key_pop_valid) mon_pop_cnt <= mon_pop_cnt + 16'd1;
    end

    // 同步到 pclk 域（显示用）
    reg [7:0]  mon_code_s1 = 8'd0, mon_code_s2 = 8'd0;
    reg [15:0] mon_frm_s1 = 16'd0, mon_frm_s2 = 16'd0;
    reg [15:0] mon_edg_s1 = 16'd0, mon_edg_s2 = 16'd0;
    reg [7:0]  mon_pop_s1 = 8'd0, mon_pop_s2 = 8'd0;
    reg [15:0] mon_popc_s1 = 16'd0, mon_popc_s2 = 16'd0;
    always @(posedge pclk) begin
        mon_code_s1 <= mon_code;
        mon_code_s2 <= mon_code_s1;
        mon_frm_s1  <= mon_frames;
        mon_frm_s2  <= mon_frm_s1;
        mon_edg_s1  <= mon_edges;
        mon_edg_s2  <= mon_edg_s1;
        mon_pop_s1  <= key_pop;
        mon_pop_s2  <= mon_pop_s1;
        mon_popc_s1 <= mon_pop_cnt;
        mon_popc_s2 <= mon_popc_s1;
    end

    function [7:0] mon_hex(input [3:0] d);
    begin
        mon_hex = (d < 4'd10) ? (8'h30 + d) : (8'h41 + d - 4'd10);
    end
    endfunction

    // 列0-1：最新扫描码（白字）；列2-5：帧计数（灰）；列6-9：边沿计数（灰）
    wire [15:0] m_code_hi = {4'h1, 4'h0, mon_hex(mon_code_s2[7:4])};
    wire [15:0] m_code_lo = {4'h1, 4'h0, mon_hex(mon_code_s2[3:0])};
    wire [31:0] m_word0   = {m_code_lo, m_code_hi};
    wire [15:0] m_frm_h3 = {4'h9, 4'h0, mon_hex(mon_frm_s2[15:12])};
    wire [15:0] m_frm_h2 = {4'h9, 4'h0, mon_hex(mon_frm_s2[11:8])};
    wire [15:0] m_frm_l2 = {4'h9, 4'h0, mon_hex(mon_frm_s2[7:4])};
    wire [15:0] m_frm_l1 = {4'h9, 4'h0, mon_hex(mon_frm_s2[3:0])};
    wire [31:0] m_word1  = {m_frm_h2, m_frm_h3};   // 列2-3
    wire [31:0] m_word2  = {m_frm_l1, m_frm_l2};   // 列4-5
    wire [15:0] m_edg_h3 = {4'h9, 4'h0, mon_hex(mon_edg_s2[15:12])};
    wire [15:0] m_edg_h2 = {4'h9, 4'h0, mon_hex(mon_edg_s2[11:8])};
    wire [15:0] m_edg_l2 = {4'h9, 4'h0, mon_hex(mon_edg_s2[7:4])};
    wire [15:0] m_edg_l1 = {4'h9, 4'h0, mon_hex(mon_edg_s2[3:0])};
    wire [31:0] m_word3  = {m_edg_h2, m_edg_h3};   // 列6-7
    wire [31:0] m_word4  = {m_edg_l1, m_edg_l2};   // 列8-9
    // 列10-11：最近一次弹出的键码（白字，游戏侧视角）；列12-15：弹出计数（灰字）
    wire [15:0] m_pop_hi = {4'h1, 4'h0, mon_hex(mon_pop_s2[7:4])};
    wire [15:0] m_pop_lo = {4'h1, 4'h0, mon_hex(mon_pop_s2[3:0])};
    wire [31:0] m_word5  = {m_pop_lo, m_pop_hi};
    wire [15:0] m_pc_h3  = {4'h9, 4'h0, mon_hex(mon_popc_s2[15:12])};
    wire [15:0] m_pc_h2  = {4'h9, 4'h0, mon_hex(mon_popc_s2[11:8])};
    wire [15:0] m_pc_l2  = {4'h9, 4'h0, mon_hex(mon_popc_s2[7:4])};
    wire [15:0] m_pc_l1  = {4'h9, 4'h0, mon_hex(mon_popc_s2[3:0])};
    wire [31:0] m_word6  = {m_pc_h2, m_pc_h3};     // 列12-13
    wire [31:0] m_word7  = {m_pc_l1, m_pc_l2};     // 列14-15

    // 循环刷新第 1 行的 8 个字（字地址 0-7）；CPU 帧缓冲写入时暂停，优先级归 CPU
    reg [2:0] mon_phase = 3'd0;
    always @(posedge pclk) begin
        if (vga_rst) mon_phase <= 3'd0;
        else if (!fb_we) mon_phase <= (mon_phase == 3'd7) ? 3'd0 : mon_phase + 3'd1;
    end
    wire        mon_we   = !vga_rst && !fb_we;
    wire [10:0] mon_addr = {8'd0, mon_phase};
    wire [31:0] mon_din  = (mon_phase == 3'd0) ? m_word0 :
                           (mon_phase == 3'd1) ? m_word1 :
                           (mon_phase == 3'd2) ? m_word2 :
                           (mon_phase == 3'd3) ? m_word3 :
                           (mon_phase == 3'd4) ? m_word4 :
                           (mon_phase == 3'd5) ? m_word5 :
                           (mon_phase == 3'd6) ? m_word6 : m_word7;

    // ---------- VGA 字符控制器（帧缓冲 A 口：CPU 写入优先，监视器持续刷新） ----------
    wire        fb_a_we   = fb_we | mon_we;
    wire [10:0] fb_a_addr = fb_we ? fb_addr : mon_addr;
    wire [3:0]  fb_a_be   = fb_we ? fb_be : 4'b1111;
    wire [31:0] fb_a_din  = fb_we ? fb_din : mon_din;
    VGA vga (
        .pclk(pclk), .RST(vga_rst),
        .clk_a(cpu_clk), .we_a(fb_a_we), .be_a(fb_a_be), .addr_a(fb_a_addr), .din_a(fb_a_din),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );

endmodule
