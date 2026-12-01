`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// KeyController —— PS/2 键盘控制器顶层（接收器 + 硬件 FIFO）
//
//   对外提供两部分：
//     1. 调试接口：最新一帧 scancode + valid 脉冲（ILA/板级调试用）；
//     2. FIFO 接口：供 MMIO 的 KEY_DATA / KEY_STATUS 寄存器读取（见 INTERFACE.md §3/§5）。
//   弹出动作（fifo_pop）与溢出清除（overflow_clr）由上层在“读 KEY_DATA / 读 KEY_STATUS”
//   的 MEM 段提交拍驱动（见 INTERFACE.md §5.3）。
//////////////////////////////////////////////////////////////////////////////////

module KeyController(
    input        CLK,
    input        RST,
    input        PS2_CLK,
    input        PS2_DATA,
    // ---- 调试输出（原始最新扫描码） ----
    output [7:0] scancode,
    output       scancode_valid,
    // ---- FIFO 接口（接 MMIO KEY_DATA / KEY_STATUS） ----
    output [7:0] fifo_data,
    output [4:0] fifo_count,
    output       fifo_empty,
    output       fifo_full,
    output       fifo_overflow,
    input        fifo_pop,        // 弹出一个事件（读 KEY_DATA）
    input        overflow_clr     // 清除溢出标志（读 KEY_STATUS）
    );

    wire [7:0] code;
    wire       valid;

    PS2Receiver receiver (
        .CLK(CLK), .RST(RST),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .scancode(code), .valid(valid)
    );

    KeyFIFO fifo (
        .CLK(CLK), .RST(RST),
        .din(code), .wr_en(valid),
        .rd_en(fifo_pop), .overflow_clr(overflow_clr),
        .dout(fifo_data), .count(fifo_count),
        .empty(fifo_empty), .full(fifo_full), .overflow(fifo_overflow)
    );

    assign scancode       = code;
    assign scancode_valid = valid;

endmodule
