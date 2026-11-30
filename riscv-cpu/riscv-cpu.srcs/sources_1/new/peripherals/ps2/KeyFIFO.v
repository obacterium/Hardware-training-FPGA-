`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// KeyFIFO —— 键盘扫描码硬件 FIFO（INTERFACE.md §5.2 / §3 KEY_DATA/KEY_STATUS）
//
//   深度 16×8bit（纯扫描码）；valid 时入队；满则丢弃新码并置溢出标志（不阻塞接收器）。
//   前缀码（0xE0 扩展、0xF0 松开）与普通码一视同仁照常入队，硬件不做合并/标记。
//   溢出标志为 sticky，由 overflow_clr（软件读 KEY_STATUS 时）清除。
//////////////////////////////////////////////////////////////////////////////////

module KeyFIFO(
    input            CLK,
    input            RST,
    input  [7:0]     din,
    input            wr_en,          // 入队（接 PS2Receiver.valid）
    input            rd_en,          // 弹出（软件读 KEY_DATA 时）
    input            overflow_clr,   // 清除溢出标志（软件读 KEY_STATUS 时）
    output [7:0]     dout,           // 队首扫描码
    output reg [4:0] count,          // FIFO 中事件数 0~16（含前缀码）
    output           empty,
    output           full,
    output reg       overflow        // sticky：曾满丢弃；overflow_clr 时清零
    );

    reg [7:0] mem [0:15];
    reg [3:0] head = 4'd0;   // 读指针（队首）
    reg [3:0] tail = 4'd0;   // 写指针（队尾）

    assign empty = (count == 5'd0);
    assign full  = (count == 5'd16);
    assign dout  = mem[head];

    always @(posedge CLK) begin
        if (RST) begin
            head     <= 4'd0;
            tail     <= 4'd0;
            count    <= 5'd0;
            overflow <= 1'b0;
        end else begin
            if (overflow_clr)
                overflow <= 1'b0;

            if (wr_en) begin
                if (full) begin
                    overflow <= 1'b1;          // 满则丢弃新码并置溢出
                end else begin
                    mem[tail] <= din;
                    tail      <= tail + 1'b1;
                    count     <= count + 1'b1;
                end
            end

            if (rd_en && !empty) begin
                head  <= head + 1'b1;
                count <= count - 1'b1;
            end
        end
    end

endmodule
