# =============================================================================
# io.inc —— MMIO 外设寄存器偏移与游戏常量（对应 INTERFACE.md §3 / §4）
#   基址：MMIO 0xFFFF_0000，帧缓冲 0xFFFF_1000（字地址 = 字节地址[12:2]）
# =============================================================================

# ---- MMIO 寄存器偏移（相对 0xFFFF_0000） ----
.eqv REG_SYS_ID      0x00     # 只读，恒为 0x43505556（自检用）
.eqv REG_SW_BTN      0x04     # 只读，[20]=BTNC [19]=BTNU [18]=BTND [17]=BTNL [16]=BTNR [15:0]=SW
.eqv REG_LED         0x08     # 只写，[15:0]=LED
.eqv REG_SEG7        0x0C     # 只写，32 位值由数码管硬件按 8 位十六进制显示（SW[2:0]=111 时）
.eqv REG_TICK_MS     0x10     # 只读，毫秒自由计数（1kHz，32 位）
.eqv REG_KEY_DATA    0x18     # 只读，读一次弹出 1 字节键码（FIFO 空时读回 0）
.eqv REG_KEY_STATUS  0x1C     # 只读，[0]=空 [1]=满 [2]=溢出(读后自动清) [10:6]=FIFO 计数
.eqv REG_RNG         0x20     # 只读，32 位硬件 LFSR 随机数

.eqv KEY_STAT_EMPTY  1
.eqv KEY_STAT_FULL   2
.eqv KEY_STAT_OVF    4

.eqv FB_BASE         0xFFFF1000   # 字符帧缓冲基址：80 列 x 30 行 x 2B/格 = 4800B

# ---- 棋盘与屏幕布局（80x30 字符） ----
.eqv BOARD_COLS      10
.eqv BOARD_ROWS      20
.eqv BOARD_BYTES     200
.eqv SCREEN_ROW0     3        # 棋盘第 0 行对应的屏幕字符行（上方留 3 行：标题/分数/边框顶）
.eqv SCREEN_COL0     2        # 棋盘第 0 列对应的屏幕字符列（左侧留 1 列边框）
.eqv CELL_CHARS      2        # 每格占 2 个字符宽（8x16 字模 → 16x16 近似正方形）

# ---- 游戏参数 ----
.eqv DROP_MS         500      # 下落节拍：500ms 一格（初版固定速度）
.eqv SCORE_PER_LINE  10       # 每消一行 +10 分

# ---- 数据 RAM 布局（基址 0x0000_0000，共 8K 字 = 32KB） ----
.eqv G_BOARD     0x000   # 棋盘 200 字节：0=空，1..7=已固定的方块色号
.eqv PT_BASE     0x100   # 方块旋转表 7块 x 4旋转 x 4格 x 2字节 = 224B（启动时由立即数生成）
.eqv CT_BASE     0x0E0   # 色表 7 字节：I 青 O 黄 T 紫 S 绿 Z 红 J 蓝 L 橙
.eqv G_MODE      0x200   # 游戏模式：0=运行 1=暂停 2=结束
.eqv G_PIECE     0x204   # 当前方块编号 0..6（I O T S Z J L）
.eqv G_ROT       0x208   # 当前旋转 0..3
.eqv G_PX        0x20C   # 当前方块左上角列坐标 0..9
.eqv G_PY        0x210   # 当前方块左上角行坐标 0..19
.eqv G_SCORE     0x214   # 分数
.eqv G_LINES     0x218   # 消行数
.eqv G_LASTMS    0x21C   # 上次下落节拍时间戳（TICK_MS 快照）
.eqv G_PEND      0x220   # 本帧待处理动作（0=无 1=左 2=右 3=旋转 4=软降 5=硬降）
.eqv K_PREFIX    0x224   # PS/2 前缀状态：bit0=E0 已见，bit1=F0(松开)已见
.eqv G_TMP       0x228   # 4 字节临时缓冲（分数十进制转换用）

# ---- 模式与动作编号 ----
.eqv MODE_PLAY    0
.eqv MODE_PAUSED  1
.eqv MODE_OVER    2
.eqv ACT_NONE     0
.eqv ACT_LEFT     1
.eqv ACT_RIGHT    2
.eqv ACT_ROTATE   3
.eqv ACT_SOFT     4
.eqv ACT_HARD     5

# ---- 调色板索引（Palette.v 固定：0 黑 1 白 2 红 3 橙 4 黄 5 绿 6 青 7 蓝 8 紫 9 灰） ----
.eqv CLR_BLACK   0
.eqv CLR_WHITE   1
.eqv CLR_RED     2
.eqv CLR_ORANGE  3
.eqv CLR_YELLOW  4
.eqv CLR_GREEN   5
.eqv CLR_CYAN    6
.eqv CLR_BLUE    7
.eqv CLR_PURPLE  8
.eqv CLR_GRAY    9

# ---- 字符码（CP437 字库） ----
.eqv CH_SPACE    0x20
.eqv CH_BLOCK    0xDB    # 实心方块 █（画方块用）
.eqv CH_HASH     0x23    # '#'（画边框用）
.eqv CH_0        0x30

# =============================================================================
# 宏：MMIO 基址加载。
#   说明：lui 的值经 WB 旁路才可用，紧随其后的 lw/sw 若在 EX 段取基址，
#   取到的是"写回前"的旧值；插入两条 nop 保证 lui 已写回、旁路稳定。
# =============================================================================
.macro mmio_base(%r)
    lui %r, 0xFFFF0
    nop
    nop
.end_macro

# =============================================================================
# 注意：本工程禁用"li 大立即数"与含 %hi/%lo 的宏——
#   实测 RARS 1.6 在 %hi/%lo 展开时会丢弃宏体内的 nop，导致 lui+addi 背靠背，
#   而该 CPU 的 lui→use 紧邻旁路不可靠。大立即数一律按以下硬编码方式写：
#       lui  rd, HI
#       nop
#       nop
#       addi rd, rd, LO      （本工程所有大立即数低 12 位 bit11 = 0，LO 无符号安全）
# =============================================================================
