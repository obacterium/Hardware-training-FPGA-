`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// CharFB —— 字符帧缓冲双口 BRAM（INTERFACE.md §4）
//
//   容量 1200 字 = 4800 字节（80 列 × 30 行 × 2B）；每字覆盖同行相邻两格：
//     word[15:0]  = 格 (row, col)   （col 偶）
//     word[31:16] = 格 (row, col+1)
//   格（16bit）：[15:12]=前景色 fg，[11:8]=背景色 bg，[7:0]=字符码（CP437）。
//
//   A 口：CPU 写（cpu_clock 域，带字节使能，支持 sw/sh/sb）；
//   B 口：VGA 控制器读（pclk 域）。两端口时钟独立，无冲突。
//////////////////////////////////////////////////////////////////////////////////

module CharFB #(
    parameter integer DEPTH = 1200
    )(
    input            clk_a,    // CPU 写时钟
    input            we_a,     // 写使能
    input  [3:0]     be_a,     // 字节使能（sw=4'b1111, sh=按半字地址 0011/1100, sb=单字节）
    input  [10:0]    addr_a,   // 字地址 0..1199（= 字节地址 [12:2]）
    input  [31:0]    din_a,
    input            clk_b,    // VGA 读时钟（pclk）
    input  [10:0]    addr_b,   // 字地址 0..1199
    output reg [31:0] dout_b
    );

    (* ram_style = "block" *) reg [31:0] mem [0:DEPTH - 1];
    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1)
            mem[i] = 32'b0;
    end

    // A 口：字节使能写
    always @(posedge clk_a) begin
        if (we_a) begin
            if (be_a[0]) mem[addr_a][7:0]   <= din_a[7:0];
            if (be_a[1]) mem[addr_a][15:8]  <= din_a[15:8];
            if (be_a[2]) mem[addr_a][23:16] <= din_a[23:16];
            if (be_a[3]) mem[addr_a][31:24] <= din_a[31:24];
        end
    end

    // B 口：同步读
    always @(posedge clk_b)
        dout_b <= mem[addr_b];

endmodule
