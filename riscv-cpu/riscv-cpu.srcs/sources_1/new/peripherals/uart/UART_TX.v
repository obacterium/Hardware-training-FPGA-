`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// UART_TX —— 8N1 异步串口发送器（115200 波特率 @ 100MHz）
//
//   接口：byte + send 单周期脉冲（busy=0 时方可发送）；TX 空闲为高。
//   波特率：100MHz / 115200 ≈ 868.06，取 868（误差约 0.007%，远小于容忍范围）。
//   帧格式：起始位(0) + 8 数据位(LSB 先发) + 停止位(1)。
//////////////////////////////////////////////////////////////////////////////////

module UART_TX(
    input         CLK,      // 100MHz 系统时钟
    input         RST,
    input  [7:0]  data_byte,
    input         send,     // 单周期发送脉冲（busy=0 时）
    output        busy,
    output reg    TX        // 串行输出（空闲高）
    );

    localparam BAUD_TICKS = 868;   // 100MHz / 115200

    reg [9:0] baud_cnt = 10'd0;
    reg [9:0] bit_cnt  = 10'd0;
    reg [7:0] shift    = 8'd0;
    reg       sending  = 1'b0;

    assign busy = sending | send;

    always @(posedge CLK) begin
        if (RST) begin
            TX       <= 1'b1;
            sending  <= 1'b0;
            baud_cnt <= 10'd0;
            bit_cnt  <= 10'd0;
            shift    <= 8'd0;
        end else begin
            if (!sending) begin
                if (send) begin
                    sending <= 1'b1;
                    shift   <= data_byte;
                    bit_cnt <= 10'd0;
                    baud_cnt <= 10'd0;
                    TX      <= 1'b0;      // 起始位
                end else begin
                    TX <= 1'b1;           // 空闲
                end
            end else begin
                if (baud_cnt == BAUD_TICKS - 1) begin
                    baud_cnt <= 10'd0;
                    if (bit_cnt < 10'd8) begin          // 8 数据位
                        TX      <= shift[0];
                        shift   <= {1'b0, shift[7:1]};
                        bit_cnt <= bit_cnt + 1'b1;
                    end else if (bit_cnt == 10'd8) begin // 停止位
                        TX      <= 1'b1;
                        bit_cnt <= bit_cnt + 1'b1;
                    end else begin                      // 完成
                        sending <= 1'b0;
                    end
                end else begin
                    baud_cnt <= baud_cnt + 1'b1;
                end
            end
        end
    end

endmodule
