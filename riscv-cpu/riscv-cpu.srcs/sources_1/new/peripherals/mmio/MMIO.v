`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MMIO：外设寄存器组（对应 INTERFACE.md 第 3 节）
//   寄存器区 0xFFFF_0000 ~ 0xFFFF_0FFF（偏移见表），读为组合多路选择，
//   写在 cpu_clock 上升沿、Go && MemWrite && 地址命中时生效（与数据 RAM 同拍）。
//   已实现：SYS_ID/SW_BTN(只读) LED/SEG7(只写) TICK_MS/CYCLES/RNG(只读)；
//           KEY_DATA/KEY_STATUS 接硬件键 FIFO（KeyController + PS/2 接收器）。
//   弹出语义（INTERFACE.md §5.3）：读 KEY_DATA（MEM 段 load 提交拍）弹出一个键码；
//   读 KEY_STATUS 清除溢出标志。
//////////////////////////////////////////////////////////////////////////////////

module MMIO(
    input         CLK,           // 100MHz 系统时钟
    input         cpu_clock,
    input         RST,           // 内核同步复位（rst_synced）
    input         Go,            // 运行使能（与 MEM 段 store 同拍门控）
    input         MemWrite,
    input         MemRead,       // MEM 段 load（ex_en && exmem_mem_to_reg），用于 KEY_DATA 弹出时序
    input  [31:0] Address,       // MEM 段访存地址（ALU 结果）
    input  [31:0] WriteData,
    input  [15:0] SW,
    input         BTNU,          // RST
    input         BTND,          // IR3
    input         BTNL,          // IR1
    input         BTNR,          // IR2
    input         BTNC,          // Go
    input  [15:0] Cycles,        // 内核周期计数器（total_cycles）
    input         PS2_CLK,       // PS/2 键盘接口（接 KeyController）
    input         PS2_DATA,
    output [31:0] ReadData,
    output [15:0] LED,           // LED 寄存器（交给顶层/内核做显示源选择）
    output [31:0] SEG7Reg,       // 数码管寄存器（内核显示 mux 的 111 档）
    output [7:0]  KEY_POP,       // 调试输出：最近一次弹出的键码（板级日志器用）
    output        KEY_POP_VALID  // 与 KEY_POP 同拍的 1 拍脉冲
    );

    wire        mmio_sel = (Address[31:16] == 16'hFFFF);
    wire [9:0]  offset   = Address[9:0];   // 字节偏移（case 标签用字节地址：0x00/0x04/0x08/...）

    // ---------- 只读寄存器 ----------
    wire [31:0] sys_id = 32'h43505556;                        // "CPU-V"
    wire [31:0] sw_btn = {11'b0, BTNC, BTNU, BTND, BTNL, BTNR, SW[15:0]};
    wire [31:0] cycles = {16'b0, Cycles};

    // ---------- 只写寄存器 ----------
    reg [15:0] led_reg;
    reg [31:0] seg7_reg;

    // ---------- 毫秒节拍计数器（100MHz / 100_000 = 1kHz，32 位可计约 49.7 天） ----------
    reg [16:0] tick_prescale;
    reg [31:0] tick_ms;
    always @(posedge CLK) begin
        if (RST) begin
            tick_prescale <= 17'b0;
            tick_ms       <= 32'b0;
        end else if (tick_prescale == 17'd99_999) begin
            tick_prescale <= 17'b0;
            tick_ms       <= tick_ms + 32'd1;
        end else begin
            tick_prescale <= tick_prescale + 17'd1;
        end
    end

    // ---------- 硬件 LFSR 随机数（x^32+x^22+x^2+x+1，每 CLK 推进，读为快照无副作用） ----------
    reg [31:0] lfsr = 32'hBEEFCAFE;
    always @(posedge CLK) begin
        if (RST) lfsr <= 32'hBEEFCAFE;
        else     lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
    end

    // ---------- 键盘：PS/2 接收器 + 硬件 FIFO（INTERFACE.md §5） ----------
    wire [7:0] key_fifo_data;
    wire [4:0] key_fifo_count;
    wire       key_fifo_empty, key_fifo_full, key_fifo_overflow;
    // 弹出/清溢出事件（cpu_clock 域电平）→ 同步进 CLK 域并在“事件结束沿”产生单 CLK 脉冲。
    // 关键时序（INTERFACE.md §5.3）：LW 在 MEM 段结束沿才锁存读数据，弹出必须晚于该沿，
    // 否则读到的永远是“被弹出项之后的下一个码”（E0 前缀被弹掉、方向码丢失 → 键盘无反应）。
    // 结束沿脉冲保证：读到的队首 == 弹出的条目，且一次 LW 恰好弹一个。
    wire key_pop_ev  = Go && MemRead && mmio_sel && (offset == 10'h018);
    wire key_ovf_ev  = Go && MemRead && mmio_sel && (offset == 10'h01C);
    reg key_ev_s1 = 1'b0, key_ev_s2 = 1'b0;
    reg ovf_ev_s1 = 1'b0, ovf_ev_s2 = 1'b0;
    always @(posedge CLK) begin
        if (RST) begin
            key_ev_s1 <= 1'b0; key_ev_s2 <= 1'b0;
            ovf_ev_s1 <= 1'b0; ovf_ev_s2 <= 1'b0;
        end else begin
            key_ev_s1 <= key_pop_ev;
            key_ev_s2 <= key_ev_s1;
            ovf_ev_s1 <= key_ovf_ev;
            ovf_ev_s2 <= ovf_ev_s1;
        end
    end
    wire key_pop_pulse = key_ev_s2 & ~key_ev_s1;   // 读事件结束沿（LW 已锁存队首之后）
    wire key_ovf_pulse = ovf_ev_s2 & ~ovf_ev_s1;

    // ---------- 弹出监视（板级日志器用）：在弹出沿同拍捕获队首（即被弹出的键码） ----------
    reg [7:0] key_pop_data = 8'd0;
    reg       key_pop_valid_r = 1'b0;
    always @(posedge CLK) begin
        if (RST) begin
            key_pop_data    <= 8'd0;
            key_pop_valid_r <= 1'b0;
        end else begin
            key_pop_valid_r <= 1'b0;
            if (key_pop_pulse) begin
                key_pop_data    <= key_fifo_data;   // 非阻塞：捕获弹出前的队首
                key_pop_valid_r <= 1'b1;
            end
        end
    end
    assign KEY_POP       = key_pop_data;
    assign KEY_POP_VALID = key_pop_valid_r;
    KeyController key_ctrl (
        .CLK(CLK), .RST(RST),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .scancode(), .scancode_valid(),
        .fifo_data(key_fifo_data), .fifo_count(key_fifo_count),
        .fifo_empty(key_fifo_empty), .fifo_full(key_fifo_full),
        .fifo_overflow(key_fifo_overflow),
        .fifo_pop(key_pop_pulse), .overflow_clr(key_ovf_pulse)
    );

    // ---------- 写译码（与 MEM 段 store 同时序） ----------
    always @(posedge cpu_clock) begin
        if (RST) begin
            led_reg  <= 16'b0;
            seg7_reg <= 32'b0;
        end else if (Go && MemWrite && mmio_sel) begin
            case (offset)
                8'h08: led_reg  <= WriteData[15:0];   // LED
                8'h0C: seg7_reg <= WriteData;         // SEG7
                default: ;
            endcase
        end
    end

    // ---------- 读多路选择（LB/LH 等字节访问 MMIO 的行为不定义，软件一律用 LW） ----------
    reg [31:0] read_mux;
    always @(*) begin
        case (offset)
            8'h00: read_mux = sys_id;               // SYS_ID
            8'h04: read_mux = sw_btn;               // SW_BTN
            8'h08: read_mux = 32'b0;                // LED（只写，读回 0）
            8'h0C: read_mux = 32'b0;                // SEG7（只写，读回 0）
            8'h10: read_mux = tick_ms;              // TICK_MS
            8'h14: read_mux = cycles;               // CYCLES
            8'h18: read_mux = key_fifo_empty ? 32'b0 : {24'b0, key_fifo_data};   // KEY_DATA（弹出）
            8'h1C: read_mux = {16'b0, 3'b0, key_fifo_count, 5'b0,
                               key_fifo_overflow, key_fifo_full, key_fifo_empty};  // KEY_STATUS
            8'h20: read_mux = lfsr;                 // RNG
            8'h24: read_mux = 32'b0;                // INT_CTRL（预留）
            default: read_mux = 32'b0;
        endcase
    end

    assign ReadData = read_mux;
    assign LED      = led_reg;
    assign SEG7Reg  = seg7_reg;
endmodule
