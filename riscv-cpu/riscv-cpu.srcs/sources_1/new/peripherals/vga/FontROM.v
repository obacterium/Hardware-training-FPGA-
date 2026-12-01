`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// FontROM —— CP437 / IBM VGA 8×16 字库 ROM（INTERFACE.md §4.4）
//
//   256 字符 × 16 字节 = 4KB。地址 = 字符码×16 + 行号（行号 0~15 自上而下）。
//   每字节一行点阵，bit7 对应该行最左像素，bit=1 表示点亮（前景色）。
//   字库 ROM 仅由 VGA 控制器读取，不映射进 CPU 地址空间。
//
//   数据源：Linux 内核公开的 font_8x16.c（VGA 8x16 字体），已转为 font8x16.mem。
//////////////////////////////////////////////////////////////////////////////////

module FontROM #(
    parameter FONT_FILE = "font8x16.mem"
    )(
    input            pclk,      // 像素时钟
    input  [11:0]    addr,      // 字符码×16 + 行号（0..4095）
    output reg [7:0] data       // 该行 8 位点阵（bit7=最左像素）
    );

    (* rom_style = "block" *) reg [7:0] mem [0:4095];
    initial $readmemh(FONT_FILE, mem);

    always @(posedge pclk)
        data <= mem[addr];

endmodule
