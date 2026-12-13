`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// BoardLogger —— 板级运行日志器（UART 115200 8N1 回传，纯旁路监听，不改游戏软件）
//
//   记录格式（ASCII 行，供 PC 串口工具保存为文本后分析）：
//     B <ts16>             上电横幅（复位释放后立即发送一次，验证串口链路）
//     K <ts16> <code8>     每收到一个 PS/2 帧（ts = 上电毫秒数，十六进制）
//     R <ts16> <byte8>     游戏每弹出（读 KEY_DATA）一个键码
//     T <ts32>             每秒心跳（含 32 位毫秒计数）
//
//   实现：事件行一次性入 64 字节小队列（空间不足则暂缓，防止死锁），
//   TX 忙时逐个字节发送。所有事件在 CLK 域，与 UART_TX 同域无跨时钟问题。
//////////////////////////////////////////////////////////////////////////////////

module BoardLogger(
    input         CLK,        // 100MHz
    input         RST,
    input         PS2_VALID,  // PS2Receiver.valid（单周期脉冲）
    input  [7:0]  PS2_CODE,   // PS2Receiver.scancode
    input         KEY_POP_VALID,  // MMIO 弹出键码有效（单周期脉冲）
    input  [7:0]  KEY_POP,        // 弹出的键码（与弹出沿同拍）
    output        TX          // UART 串行输出（接板载 USB-UART 的 TXD 引脚）
    );

    // ---------- 毫秒计数（16 位事件时间戳 + 32 位心跳值 + 1Hz 心跳节拍） ----------
    // 心跳用 10 位毫秒子计数器产生，避免 ms32%1000 综合成 32 位除法器（100MHz 时序无法收敛）
    reg [16:0] prescale = 17'd0;
    reg [15:0] ms16     = 16'd0;
    reg [31:0] ms32     = 32'd0;
    reg [9:0]  hb_cnt   = 10'd0;
    always @(posedge CLK) begin
        if (RST) begin
            prescale <= 17'd0;
            ms16     <= 16'd0;
            ms32     <= 32'd0;
            hb_cnt   <= 10'd0;
        end else if (prescale == 17'd99_999) begin
            prescale <= 17'd0;
            ms16     <= ms16 + 16'd1;
            ms32     <= ms32 + 32'd1;
            hb_cnt   <= (hb_cnt == 10'd999) ? 10'd0 : hb_cnt + 10'd1;
        end else begin
            prescale <= prescale + 17'd1;
        end
    end

    // ---------- 事件行构建（一次性入队） ----------
    // ev_kind: 0=无, 1=K 行(11B), 2=R 行(11B), 3=T 行(12B), 4=B 行(8B)
    reg [2:0]  ev_kind = 3'd0;
    reg [15:0] ev_ts   = 16'd0;
    reg [7:0]  ev_byte = 8'd0;

    wire heartbeat = (prescale == 17'd99_999) && (hb_cnt == 10'd999);   // 每 1000ms 一次
    // 事件标志（置位/清除统一在下方的单一 always 块内，保证综合单驱动）
    reg ps2_valid_r = 1'b0, pop_valid_r = 1'b0, hb_r = 1'b0;
    reg boot_r = 1'b0;   // 上电横幅（复位释放后置位一次）
    reg [7:0] ps2_code_r = 8'd0, pop_byte_r = 8'd0;
    reg [15:0] ps2_ts_r = 16'd0, pop_ts_r = 16'd0;

    reg [3:0] ev_len;
    always @(*) begin
        case (ev_kind)
            3'd1:    ev_len = 4'd11;
            3'd2:    ev_len = 4'd11;
            3'd3:    ev_len = 4'd12;
            3'd4:    ev_len = 4'd8;    // B 行：'B' + 空格 + ts4hex + CR LF
            default: ev_len = 4'd0;
        endcase
    end

    // 行字节生成：按 (ev_kind, k) 组合生成第 k 个字节
    function [7:0] log_byte(input [2:0] kind, input [3:0] k);
        reg [3:0] nib;
        reg [7:0] b;
        begin
            b = 8'h20;   // 默认空格
            case (kind)
                3'd1, 3'd2: begin   // K/R 行：'K'/'R' + 空格 + ts4hex + 空格 + byte2hex + CR LF
                    case (k)
                        4'd0:    b = (kind == 3'd1) ? "K" : "R";
                        4'd1:    b = 8'h20;
                        4'd2:    begin nib = ev_ts[15:12]; b = nib_hex(nib); end
                        4'd3:    begin nib = ev_ts[11:8];  b = nib_hex(nib); end
                        4'd4:    begin nib = ev_ts[7:4];   b = nib_hex(nib); end
                        4'd5:    begin nib = ev_ts[3:0];   b = nib_hex(nib); end
                        4'd6:    b = 8'h20;
                        4'd7:    begin nib = ev_byte[7:4]; b = nib_hex(nib); end
                        4'd8:    begin nib = ev_byte[3:0]; b = nib_hex(nib); end
                        4'd9:    b = 8'h0D;   // CR
                        4'd10:   b = 8'h0A;   // LF
                        default: b = 8'h0A;
                    endcase
                end
                3'd3: begin   // T 行：'T' + 空格 + ms32 8hex + CR LF
                    case (k)
                        4'd0:    b = "T";
                        4'd1:    b = 8'h20;
                        4'd2:    begin nib = ms32[31:28]; b = nib_hex(nib); end
                        4'd3:    begin nib = ms32[27:24]; b = nib_hex(nib); end
                        4'd4:    begin nib = ms32[23:20]; b = nib_hex(nib); end
                        4'd5:    begin nib = ms32[19:16]; b = nib_hex(nib); end
                        4'd6:    begin nib = ms32[15:12]; b = nib_hex(nib); end
                        4'd7:    begin nib = ms32[11:8];  b = nib_hex(nib); end
                        4'd8:    begin nib = ms32[7:4];   b = nib_hex(nib); end
                        4'd9:    begin nib = ms32[3:0];   b = nib_hex(nib); end
                        4'd10:   b = 8'h0D;
                        4'd11:   b = 8'h0A;
                        default: b = 8'h0A;
                    endcase
                end
                3'd4: begin   // B 行：'B' + 空格 + ts4hex + CR LF
                    case (k)
                        4'd0:    b = "B";
                        4'd1:    b = 8'h20;
                        4'd2:    begin nib = ev_ts[15:12]; b = nib_hex(nib); end
                        4'd3:    begin nib = ev_ts[11:8];  b = nib_hex(nib); end
                        4'd4:    begin nib = ev_ts[7:4];   b = nib_hex(nib); end
                        4'd5:    begin nib = ev_ts[3:0];   b = nib_hex(nib); end
                        4'd6:    b = 8'h0D;
                        4'd7:    b = 8'h0A;
                        default: b = 8'h0A;
                    endcase
                end
                default: b = 8'h0A;
            endcase
            log_byte = b;
        end
    endfunction

    function [7:0] nib_hex(input [3:0] n);
        begin
            nib_hex = (n < 4'd10) ? (8'h30 + n) : (8'h37 + n);
        end
    endfunction

    // ---------- 64 字节事件队列 ----------
    reg [7:0] q [0:63];
    reg [6:0] q_head = 7'd0, q_tail = 7'd0;
    wire q_empty = (q_head == q_tail);
    wire [6:0] q_count = (q_tail - q_head) & 7'd63;
    wire [7:0] q_out = q[q_head];
    reg [3:0] ev_k = 4'd0;      // 入队字节游标
    reg       ev_active = 1'b0;
    // UART 握手（busy 为 0 的下一拍才产生 send，避免与上一帧完成同拍竞争）
    wire uart_busy;
    wire uart_take = !q_empty && !uart_busy;

    // ---------- 事件标志（置位与清除必须同块：否则综合出多驱动） ----------
    // 单 always 块内：先"启动行"（消费标志），再"锁存新脉冲"。
    // 若同拍有新脉冲与旧事件消费冲突，非阻塞后写（锁存）胜出，新事件不丢。
    always @(posedge CLK) begin
        if (RST) begin
            ps2_valid_r <= 1'b0; pop_valid_r <= 1'b0; hb_r <= 1'b0;
            boot_r <= 1'b1;   // 复位释放后先发开机横幅
            ev_kind <= 3'd0; ev_active <= 1'b0; ev_k <= 4'd0;
            q_head <= 7'd0; q_tail <= 7'd0;
        end else begin
            // 1) 事件启动（ev_kind==0 时消费一个待发事件，横幅优先）
            if (ev_kind == 3'd0 && !ev_active) begin
                if (boot_r) begin
                    boot_r <= 1'b0;
                    ev_kind <= 3'd4; ev_ts <= ms16;
                    ev_active <= 1'b1; ev_k <= 4'd0;
                end else if (ps2_valid_r) begin
                    ps2_valid_r <= 1'b0;
                    ev_kind <= 3'd1; ev_ts <= ps2_ts_r; ev_byte <= ps2_code_r;
                    ev_active <= 1'b1; ev_k <= 4'd0;
                end else if (pop_valid_r) begin
                    pop_valid_r <= 1'b0;
                    ev_kind <= 3'd2; ev_ts <= pop_ts_r; ev_byte <= pop_byte_r;
                    ev_active <= 1'b1; ev_k <= 4'd0;
                end else if (hb_r) begin
                    hb_r <= 1'b0;
                    ev_kind <= 3'd3;
                    ev_active <= 1'b1; ev_k <= 4'd0;
                end
            end
            // 2) 锁存新脉冲（无条件：入队期间的事件也保留；与启动同拍时后写胜出）
            if (PS2_VALID) begin
                ps2_valid_r <= 1'b1; ps2_code_r <= PS2_CODE; ps2_ts_r <= ms16;
            end
            if (KEY_POP_VALID) begin
                pop_valid_r <= 1'b1; pop_byte_r <= KEY_POP; pop_ts_r <= ms16;
            end
            if (heartbeat) hb_r <= 1'b1;
            // 3) 事件入队：逐字节（空间不足则等待，TX 空闲自动腾出）
            if (ev_active && ev_k != ev_len) begin
                if (q_count < 7'd63) begin
                    q[q_tail] <= log_byte(ev_kind, ev_k);
                    q_tail <= q_tail + 7'd1;
                    if (ev_k == ev_len - 4'd1) begin
                        ev_kind <= 3'd0;
                        ev_active <= 1'b0;
                    end else begin
                        ev_k <= ev_k + 4'd1;
                    end
                end
            end
            // 4) TX 取走
            if (uart_take) q_head <= q_head + 7'd1;
        end
    end

    // ---------- UART 发送 ----------
    reg [7:0] uart_byte = 8'd0;
    always @(posedge CLK) begin
        if (uart_take) uart_byte <= q_out;
    end
    reg uart_send_r = 1'b0;
    always @(posedge CLK) begin
        if (RST) uart_send_r <= 1'b0;
        else     uart_send_r <= uart_take;
    end
    UART_TX uart (
        .CLK(CLK), .RST(RST),
        .data_byte(uart_byte), .send(uart_send_r),
        .busy(uart_busy), .TX(TX)
    );

endmodule
