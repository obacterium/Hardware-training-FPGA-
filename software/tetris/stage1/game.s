# =============================================================================
# 俄罗斯方块 v1 —— RISC-V 汇编（为 RiscVCPU 定制，全新实现）
#
#   玩法：
#     A / D      左 / 右移动
#     W          顺时针旋转（带简单踢墙：先试原列，再试 左1/右1/左2/右2）
#     S          软降（立即下落一格）
#     SPACE      硬降（直接落到底并锁定）
#     P          暂停 / 继续
#     R          重新开始
#   规则：500ms 下落一格；满行消除，每行 +10 分；新块无法生成时游戏结束。
#
#   硬件接口（见 ../stage2/io.inc 与 INTERFACE.md）：
#     * 键盘：MMIO KEY_DATA 弹原始 PS/2 字节流（E0/F0 前缀 + 扫描码），软件自行解析；
#     * 显示：0xFFFF_1000 起 80x30 字符帧缓冲，每格 16bit = {fg[3:0],bg[3:0],char[7:0]}，
#             一个 32bit 字覆盖同行相邻两格（sw 一次写两格）；
#     * 分数同时写 MMIO SEG7（SW[2:0]=111 时数码管显示，十六进制）与 LED。
#
#   存储设计（哈佛结构：指令 ROM 与数据 RAM 分离，load 只能读数据 RAM）：
#     * 方块基态/旋转表/色表/字符串一律在启动时由立即数写入数据 RAM；
#     * 旋转 1..3 由基态按旋转公式 (x,y)->(3-y,x) 在 RAM 中生成。
# =============================================================================

.include "../stage2/io.inc"

.text
.globl main

# 写两个白色字符到 (row, col)、(row, col+1)：%c1 在左格
# 注意：lui 必须与使用点间隔 >=2 条指令（该 CPU 的 lui→use 紧邻旁路不可靠）
.macro txt2(%row, %col, %c1, %c2)
    li  a0, %row
    li  a1, %col
    li  t0, %c2
    li  a2, %c1
    lui t1, 1
    slli t0, t0, 16
    or  t0, t0, t1
    or  a2, a2, t1
    or  a2, a2, t0
    jal ra, fb_pair
.end_macro

# ---------------------------------------------------------------------------
# 入口：设栈、关板载中断（游戏用轮询键 FIFO）、初始化、主循环
# ---------------------------------------------------------------------------
main:
    lui  sp, 0x8                    # sp = 0x8000（数据 RAM 顶，栈向下生长）
    csrrci zero, fflags, 1          # 本 CPU 的 CSRRCI = 关中断（IE←0）
    jal ra, game_init
main_loop:
    jal ra, input_poll                 # 排空键 FIFO：控制键立即生效，移动键取本帧最后一个
    jal ra, apply_action               # 应用本帧动作（移动/旋转/软降/硬降）
    jal ra, gravity_tick               # 节拍下落（500ms 一格）
    jal ra, render_frame               # 全屏重绘（棋盘 + 当前块 + 分数 + 状态）
    j    main_loop

# =============================================================================
# game_init —— 全量初始化：清帧缓冲、清棋盘、建表、清状态、画静态 UI、生成首块
# =============================================================================
game_init:
    addi sp, sp, -4
    sw   ra, 0(sp)
    # 清帧缓冲：1200 字 = 80x30x2B，填"空格 + 白字"两格
    lui  t0, 0xFFFF1
    li   t1, 1200
    lui  t2, 0x10201
    nop
    nop
    addi t2, t2, 0x020
gi_clr_fb:
    sw   t2, 0(t0)
    addi t0, t0, 4
    addi t1, t1, -1
    bnez t1, gi_clr_fb
    # 清棋盘 200 字节
    li   t0, G_BOARD
    li   t1, BOARD_BYTES
gi_clr_board:
    sb   zero, 0(t0)
    addi t0, t0, 1
    addi t1, t1, -1
    bnez t1, gi_clr_board
    # 状态清零
    li t0, G_MODE
    sw zero, 0(t0)
    li t0, G_SCORE
    sw zero, 0(t0)
    li t0, G_LINES
    sw zero, 0(t0)
    li t0, G_LASTMS
    sw zero, 0(t0)
    li t0, G_PEND
    sw zero, 0(t0)
    li t0, K_PREFIX
    sw zero, 0(t0)
    jal ra, build_tables
    jal ra, draw_static
    jal ra, spawn_piece
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# build_tables —— 由立即数把方块基态/色表写入数据 RAM，并生成旋转 1..3
#   方块基态字节 = (dx<<4)|dy，每块 4 格；表布局：PT_BASE + piece*32 + rot*8
#   旋转公式（顺时针，4x4 包围盒）：新 (x,y) = (3-y, x)
# =============================================================================
build_tables:
    addi sp, sp, -8
    sw   ra, 4(sp)
    sw   s0, 0(sp)
    li   t0, PT_BASE
    lui  t1, 0x31211
    nop
    nop
    addi t1, t1, 0x101           # I (0,1)(1,1)(2,1)(3,1)
    sw   t1, 0(t0)
    lui  t1, 0x21112
    nop
    nop
    addi t1, t1, 0x010           # O (1,0)(2,0)(1,1)(2,1)
    sw   t1, 32(t0)
    lui  t1, 0x21110
    nop
    nop
    addi t1, t1, 0x110           # T (1,0)(0,1)(1,1)(2,1)
    sw   t1, 64(t0)
    lui  t1, 0x11012
    nop
    nop
    addi t1, t1, 0x010           # S (1,0)(2,0)(0,1)(1,1)
    sw   t1, 96(t0)
    lui  t1, 0x21111
    nop
    nop
    addi t1, t1, 0x000           # Z (0,0)(1,0)(1,1)(2,1)
    sw   t1, 128(t0)
    lui  t1, 0x21110
    nop
    nop
    addi t1, t1, 0x100           # J (0,0)(0,1)(1,1)(2,1)
    sw   t1, 160(t0)
    lui  t1, 0x21110
    nop
    nop
    addi t1, t1, 0x120           # L (2,0)(0,1)(1,1)(2,1)
    sw   t1, 192(t0)
    # 色表（调色板索引）：I 青6 O 黄4 T 紫8 S 绿5 Z 红2 J 蓝7 L 橙3
    li   t0, CT_BASE
    lui  t1, 0x05080
    nop
    nop
    addi t1, t1, 0x406
    sw   t1, 0(t0)
    lui  t1, 0x00030
    nop
    nop
    addi t1, t1, 0x702
    sw   t1, 4(t0)
    # 生成旋转 1..3
    li   s0, 0                    # p = 0..6
bt_p:
    li   s1, 1                    # r = 1..3
bt_r:
    slli t0, s0, 5                # p*32
    li   t1, PT_BASE
    add  t2, t0, t1               # 块基址
    slli t3, s1, 3                # r*8
    add  t3, t3, t2               # 目标偏移
    addi t4, t3, -8               # 源偏移（r-1）
    li   t5, 4
bt_c:
    lbu  t6, 0(t4)
    srli a3, t6, 4                # dx
    andi a4, t6, 15               # dy
    li   a5, 3
    sub  a6, a5, a4               # 3-dy → 新 dx
    slli a6, a6, 4
    or   a6, a6, a3               # | 旧 dx → 新 dy
    sb   a6, 0(t3)
    addi t4, t4, 1
    addi t3, t3, 1
    addi t5, t5, -1
    bnez t5, bt_c
    addi s1, s1, 1
    li   t5, 4
    blt  s1, t5, bt_r
    addi s0, s0, 1
    li   t5, 7
    blt  s0, t5, bt_p
    lw   s0, 0(sp)
    lw   ra, 4(sp)
    addi sp, sp, 8
    jalr x0, ra, 0
# =============================================================================
# draw_static —— 静态 UI：标题、SCORE 标签、操作提示、棋盘边框
# =============================================================================
draw_static:
    addi sp, sp, -4
    sw   ra, 0(sp)
    txt2 0, 2, 84, 69             # "TE"
    txt2 0, 4, 84, 82             # "TR"
    txt2 0, 6, 73, 83             # "IS"
    txt2 1, 2, 83, 67             # "SC"
    txt2 1, 4, 79, 82             # "OR"
    txt2 1, 6, 69, 32             # "E "
    # 提示行（36 字符，列 2..37）
    txt2 24, 2,  65, 47           # "A/"
    txt2 24, 4,  68, 58           # "D:"
    txt2 24, 6,  77, 86           # "MV"
    txt2 24, 8,  32, 87           # " W"
    txt2 24, 10, 58, 82           # ":R"
    txt2 24, 12, 79, 84           # "OT"
    txt2 24, 14, 32, 83           # " S"
    txt2 24, 16, 58, 68           # ":D"
    txt2 24, 18, 78, 32           # "N "
    txt2 24, 20, 83, 80           # "SP"
    txt2 24, 22, 58, 68           # ":D"
    txt2 24, 24, 82, 80           # "RP"
    txt2 24, 26, 32, 80           # " P"
    txt2 24, 28, 58, 80           # ":P"
    txt2 24, 30, 65, 85           # "AU"
    txt2 24, 32, 32, 82           # " R"
    txt2 24, 34, 58, 82           # ":R"
    txt2 24, 36, 83, 84           # "ST"
    # 边框：顶(行2) 底(行23) 左(列1) 右(列22)
    li   a0, 2
    li   a1, 1
    li   a2, 22
    jal ra, hline
    li   a0, 23
    li   a1, 1
    li   a2, 22
    jal ra, hline
    li   a0, 2
    li   a1, 1
    li   a2, 22
    jal ra, vline
    li   a0, 2
    li   a1, 22
    li   a2, 22
    jal ra, vline
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# 图形辅助
#   fb_cell(a0=行, a1=列, a2=半字 {fg,bg,ch})：写一格
#   fb_pair(a0=行, a1=偶列, a2=字(左格在低半字, 右格在高半字))：写相邻两格
#   hline(a0=行, a1=起始列, a2=结束列)：灰色 '#' 横线
#   vline(a0=起始行, a1=列, a2=结束行)：灰色 '#' 竖线
# =============================================================================
fb_cell:                            # 字节地址 = FB_BASE + row*160 + col*2
    lui  t1, 0xFFFF1               # 基址先算（与使用点间隔 5 条，避开 lui→use 旁路问题）
    slli t0, a0, 7
    slli t2, a0, 5
    add  t0, t0, t2
    slli t2, a1, 1
    add  t0, t0, t2
    add  t0, t0, t1
    sh   a2, 0(t0)
    jalr x0, ra, 0
fb_pair:
    lui  t1, 0xFFFF1               # 同上：基址先算
    slli t0, a0, 7
    slli t2, a0, 5
    add  t0, t0, t2
    slli t2, a1, 1
    add  t0, t0, t2
    add  t0, t0, t1
    sw   a2, 0(t0)
    jalr x0, ra, 0
hline:
    addi sp, sp, -4
    sw   ra, 0(sp)
    mv   t4, a2                    # 结束列
    li   t3, CLR_GRAY
    slli t3, t3, 12
    ori  t3, t3, CH_HASH
hl_loop:
    mv   a2, t3
    jal ra, fb_cell
    addi a1, a1, 1
    ble  a1, t4, hl_loop
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
vline:
    addi sp, sp, -4
    sw   ra, 0(sp)
    mv   t4, a2                    # 结束行
    li   t3, CLR_GRAY
    slli t3, t3, 12
    ori  t3, t3, CH_HASH
vl_loop:
    mv   a2, t3
    jal ra, fb_cell
    addi a0, a0, 1
    ble  a0, t4, vl_loop
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# spawn_piece —— 随机新块（RNG % 7），放在列 3、行 0；无法放下则游戏结束
# =============================================================================
spawn_piece:
    addi sp, sp, -4
    sw   ra, 0(sp)
    mmio_base t0
    lw   t1, REG_RNG(t0)
    nop
    nop
    andi t1, t1, 7                # 0..7（避开 REMU，v1 简化）
    li   t2, 7
    bne  t1, t2, sp_pick
    li   t1, 0                    # 抽到 7 时改为 I 块
sp_pick:
    li   t0, G_PIECE
    sw   t1, 0(t0)
    li   t0, G_ROT
    sw   zero, 0(t0)
    li   t0, G_PX
    li   t1, 3
    sw   t1, 0(t0)
    li   t0, G_PY
    sw   zero, 0(t0)
    li   a0, 3
    li   a1, 0
    li   a2, 0
    jal ra, can_place
    bnez a0, sp_done
    li   t0, G_MODE
    li   t1, MODE_OVER
    sw   t1, 0(t0)
sp_done:
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# can_place(a0=px, a1=py, a2=rot) → a0：当前块放 (px,py,rot) 是否合法
#   边界：bx∈[0,9]；by<0 允许（出生区上方）；by≥20 非法；与已固定格重叠非法
# =============================================================================
can_place:
    li   t0, G_PIECE
    lw   t1, 0(t0)                 # t1 = piece
    li   t2, PT_BASE
    slli t3, t1, 5
    add  t2, t2, t3                # + piece*32
    slli t3, a2, 3
    add  t2, t2, t3                # + rot*8
    li   t4, 4
cp_cell:
    lbu  t5, 0(t2)
    srli t6, t5, 4                 # dx
    andi t5, t5, 15                # dy
    add  t5, t5, a0                # bx
    add  t6, t6, a1                # by
    bltz t5, cp_no
    li   t3, BOARD_COLS
    bge  t5, t3, cp_no
    bltz t6, cp_next               # by<0：出生区，视为可放
    li   t3, BOARD_ROWS
    bge  t6, t3, cp_no
    slli t3, t6, 3                 # by*8
    slli t0, t6, 1                 # by*2
    add  t3, t3, t0                # by*10
    add  t3, t3, t5                # +bx
    li   t0, G_BOARD
    add  t3, t3, t0
    lbu  t0, 0(t3)
    bnez t0, cp_no
cp_next:
    addi t2, t2, 1
    addi t4, t4, -1
    bnez t4, cp_cell
    li   a0, 1
    jalr x0, ra, 0
cp_no:
    li   a0, 0
    jalr x0, ra, 0
# =============================================================================
# try_move(a2=dx)：水平移动一格（-1 左 / +1 右），撞则不动
# =============================================================================
try_move:
    addi sp, sp, -4
    sw   ra, 0(sp)
    li   t0, G_PX
    lw   t1, 0(t0)
    li   t0, G_PY
    lw   t2, 0(t0)
    li   t0, G_ROT
    lw   t3, 0(t0)
    add  t1, t1, a2                # 新 px
    mv   a0, t1
    mv   a1, t2
    mv   a2, t3
    jal ra, can_place
    beqz a0, tm_ret
    li   t0, G_PX
    sw   t1, 0(t0)
tm_ret:
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# try_rotate —— 顺时针旋转 + 简单踢墙：先试原列，再试 左1/右1/左2/右2
# =============================================================================
try_rotate:
    addi sp, sp, -4
    sw   ra, 0(sp)
    li   t0, G_PX
    lw   t1, 0(t0)
    li   t0, G_PY
    lw   t2, 0(t0)
    li   t0, G_ROT
    lw   t3, 0(t0)
    addi t3, t3, 1
    andi t3, t3, 3                 # 新 rot
    li   t4, 0                     # 踢墙位移
tr_kick:
    add  t5, t1, t4                # 新 px
    mv   a0, t5
    mv   a1, t2
    mv   a2, t3
    jal ra, can_place
    bnez a0, tr_apply
    li   t6, 0
    beq  t4, t6, tr_k0             # 0 → -1
    li   t6, -1
    beq  t4, t6, tr_k1             # -1 → +1
    li   t6, 1
    beq  t4, t6, tr_k2             # +1 → -2
    li   t6, -2
    beq  t4, t6, tr_k3             # -2 → +2
    j    tr_ret                    # 全部失败：放弃旋转
tr_k0:
    li   t4, -1
    j    tr_kick
tr_k1:
    li   t4, 1
    j    tr_kick
tr_k2:
    li   t4, -2
    j    tr_kick
tr_k3:
    li   t4, 2
    j    tr_kick
tr_apply:
    li   t0, G_PX
    sw   t5, 0(t0)
    li   t0, G_ROT
    sw   t3, 0(t0)
tr_ret:
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# try_down → a0：0=下落一格成功，1=撞底已锁定
# =============================================================================
try_down:
    addi sp, sp, -4
    sw   ra, 0(sp)
    li   t0, G_PX
    lw   t1, 0(t0)
    li   t0, G_PY
    lw   t2, 0(t0)
    li   t0, G_ROT
    lw   t3, 0(t0)
    addi t4, t2, 1                 # 新 py
    mv   a0, t1
    mv   a1, t4
    mv   a2, t3
    jal ra, can_place
    beqz a0, td_lock
    li   t0, G_PY
    sw   t4, 0(t0)
    li   a0, 0
    j    td_ret
td_lock:
    jal ra, lock_now
    li   a0, 1
td_ret:
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# lock_now —— 当前块写入棋盘（值=piece+1）→ 消行 → 生成新块
# =============================================================================
lock_now:
    addi sp, sp, -4
    sw   ra, 0(sp)
    li   t0, G_PIECE
    lw   t1, 0(t0)
    li   t0, G_ROT
    lw   t2, 0(t0)
    li   t0, G_PX
    lw   t3, 0(t0)
    li   t0, G_PY
    lw   t4, 0(t0)
    li   t5, PT_BASE
    slli t6, t1, 5
    add  t5, t5, t6
    slli t6, t2, 3
    add  t5, t5, t6
    addi t6, t1, 1                 # 值 1..7
    li   a4, 4
lk_cell:
    lbu  a5, 0(t5)
    srli a3, a5, 4                 # dx
    andi a5, a5, 15                # dy
    add  a3, a3, t3                # bx
    add  a5, a5, t4                # by
    slli a6, a5, 3
    slli a7, a5, 1
    add  a6, a6, a7                # by*10
    add  a6, a6, a3                # +bx
    li   a7, G_BOARD
    add  a6, a6, a7
    sb   t6, 0(a6)
    addi t5, t5, 1
    addi a4, a4, -1
    bnez a4, lk_cell
    jal ra, clear_lines
    jal ra, spawn_piece
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# clear_lines —— 自底向上找满行；满行则上方整体下移一行、顶行清空、+10 分，
#               并原地复查同一行（可能连续消多行）
# =============================================================================
clear_lines:
    addi t0, zero, 19              # row = BOARD_ROWS-1
cl_row:
    li   t1, 0                     # 列
cl_chk:
    slli t3, t0, 3
    slli t4, t0, 1
    add  t3, t3, t4                # row*10
    add  t3, t3, t1
    li   t4, G_BOARD
    add  t3, t3, t4
    lbu  t5, 0(t3)
    beqz t5, cl_next_row
    addi t1, t1, 1
    li   t5, BOARD_COLS
    blt  t1, t5, cl_chk
    # ---- 满行：上方行逐行下移 ----
    addi t1, t0, -1                # r = row-1
cl_shift:
    bltz t1, cl_shift_done
    li   t2, 0
cl_copy:
    slli t3, t1, 3
    slli t4, t1, 1
    add  t3, t3, t4                # r*10
    add  t3, t3, t2
    li   t4, G_BOARD
    add  t3, t3, t4
    lbu  t5, 0(t3)
    sb   t5, 10(t3)                # 复制到 r+1 行同列
    addi t2, t2, 1
    li   t5, BOARD_COLS
    blt  t2, t5, cl_copy
    addi t1, t1, -1
    j    cl_shift
cl_shift_done:
    # 顶行清空
    li   t1, G_BOARD
    li   t2, BOARD_COLS
cl_row0:
    sb   zero, 0(t1)
    addi t1, t1, 1
    addi t2, t2, -1
    bnez t2, cl_row0
    # 计分
    li   t1, G_SCORE
    lw   t2, 0(t1)
    addi t2, t2, SCORE_PER_LINE
    sw   t2, 0(t1)
    li   t1, G_LINES
    lw   t2, 0(t1)
    addi t2, t2, 1
    sw   t2, 0(t1)
    j    cl_row                     # 原地复查同一行
cl_next_row:
    addi t0, t0, -1
    bltz t0, cl_done
    j    cl_row
cl_done:
    jalr x0, ra, 0
# =============================================================================
# input_poll —— 排空键 FIFO。控制键（P/R）立即生效；移动键写 G_PEND（后到覆盖）
#   注意：MMIO 基址必须用 s0（被调用者保存）——key_byte 会改写 t 寄存器，
#   若用 t0 保存基址，处理第一个键后状态/数据读取会打到错误地址。
# =============================================================================
input_poll:
    addi sp, sp, -8
    sw   ra, 4(sp)
    sw   s0, 0(sp)
    mmio_base s0
ip_next:
    lw   t1, REG_KEY_STATUS(s0)
    andi t1, t1, KEY_STAT_EMPTY
    bnez t1, ip_done
    lw   a0, REG_KEY_DATA(s0)      # 弹出一个字节
    jal ra, key_byte
    j    ip_next
ip_done:
    lw   s0, 0(sp)
    lw   ra, 4(sp)
    addi sp, sp, 8
    jalr x0, ra, 0
# =============================================================================
# key_byte(a0=字节) —— 解析一个 PS/2 字节：
#   0xE0 → 置扩展前缀；0xF0 → 置松开前缀；松开码忽略；
#   方向键（E0+6B/74/75/72）与 SPACE(29)/P(4D)/R(2D) 生成动作
# =============================================================================
key_byte:
    li   t1, 0xE0
    beq  a0, t1, kb_ext
    li   t1, 0xF0
    beq  a0, t1, kb_brk
    li   t0, K_PREFIX
    lw   t1, 0(t0)
    andi t2, t1, 2
    bnez t2, kb_clear              # 松开码：忽略
    andi t2, t1, 1
    bnez t2, kb_ext_key
    # ---- 非扩展键 ----
    li   t3, 0x1C                  # A 左移
    beq  a0, t3, kb_left
    li   t3, 0x23                  # D 右移
    beq  a0, t3, kb_right
    li   t3, 0x1D                  # W 旋转
    beq  a0, t3, kb_rot
    li   t3, 0x1B                  # S 软降
    beq  a0, t3, kb_soft
    li   t3, 0x29                  # SPACE 硬降
    beq  a0, t3, kb_hard
    li   t3, 0x4D                  # P 暂停
    beq  a0, t3, kb_pause
    li   t3, 0x2D                  # R 重开
    beq  a0, t3, kb_restart
    j    kb_clear
kb_ext_key:
    li   t3, 0x6B                  # 左
    beq  a0, t3, kb_left
    li   t3, 0x74                  # 右
    beq  a0, t3, kb_right
    li   t3, 0x75                  # 上（旋转）
    beq  a0, t3, kb_rot
    li   t3, 0x72                  # 下（软降）
    beq  a0, t3, kb_soft
    j    kb_clear
kb_left:
    li   t3, ACT_LEFT
    j    kb_set
kb_right:
    li   t3, ACT_RIGHT
    j    kb_set
kb_rot:
    li   t3, ACT_ROTATE
    j    kb_set
kb_soft:
    li   t3, ACT_SOFT
    j    kb_set
kb_hard:
    li   t3, ACT_HARD
    j    kb_set
kb_set:
    li   t0, G_PEND
    sw   t3, 0(t0)
    j    kb_clear
kb_pause:
    li   t0, G_MODE
    lw   t1, 0(t0)
    li   t2, MODE_OVER
    beq  t1, t2, kb_clear          # 结束时 P 无效
    xori t1, t1, 1                 # 0<->1
    sw   t1, 0(t0)
    j    kb_clear
kb_restart:
    addi sp, sp, -4
    sw   ra, 0(sp)
    jal ra, game_init
    lw   ra, 0(sp)
    addi sp, sp, 4
    j    kb_clear
kb_clear:
    li   t0, K_PREFIX
    sw   zero, 0(t0)
    jalr x0, ra, 0
kb_ext:
    li   t0, K_PREFIX
    lw   t1, 0(t0)
    ori  t1, t1, 1
    sw   t1, 0(t0)
    jalr x0, ra, 0
kb_brk:
    li   t0, K_PREFIX
    lw   t1, 0(t0)
    ori  t1, t1, 2
    sw   t1, 0(t0)
    jalr x0, ra, 0
# =============================================================================
# apply_action —— 应用本帧动作
# =============================================================================
apply_action:
    addi sp, sp, -4
    sw   ra, 0(sp)
    li   t0, G_MODE
    lw   t1, 0(t0)
    bnez t1, aa_done               # 暂停/结束：忽略移动
    li   t0, G_PEND
    lw   t1, 0(t0)
    beqz t1, aa_done
    sw   zero, 0(t0)
    li   t2, ACT_LEFT
    beq  t1, t2, aa_left
    li   t2, ACT_RIGHT
    beq  t1, t2, aa_right
    li   t2, ACT_ROTATE
    beq  t1, t2, aa_rot
    li   t2, ACT_SOFT
    beq  t1, t2, aa_soft
    j    aa_hard
aa_left:
    li   a2, -1
    jal ra, try_move
    j    aa_done
aa_right:
    li   a2, 1
    jal ra, try_move
    j    aa_done
aa_rot:
    jal ra, try_rotate
    j    aa_done
aa_soft:
    jal ra, try_down
    j    aa_done
aa_hard:
aa_hard_loop:
    jal ra, try_down
    beqz a0, aa_hard_loop
aa_done:
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# gravity_tick —— 每 500ms 下落一格（TICK_MS 差值与节拍比较）
# =============================================================================
gravity_tick:
    addi sp, sp, -4
    sw   ra, 0(sp)
    mmio_base t0
    lw   t1, REG_TICK_MS(t0)
    li   t0, G_LASTMS
    lw   t2, 0(t0)
    sub  t3, t1, t2
    li   t4, DROP_MS
    bltu t3, t4, gt_done
    addi t2, t2, DROP_MS           # 吸收节拍（落后多拍也只会触发一次）
    li   t0, G_LASTMS
    sw   t2, 0(t0)
    li   t0, G_MODE
    lw   t5, 0(t0)
    bnez t5, gt_done               # 暂停/结束不下落
    jal ra, try_down
gt_done:
    lw   ra, 0(sp)
    addi sp, sp, 4
    jalr x0, ra, 0
# =============================================================================
# render_frame —— 全屏重绘：棋盘 → 当前块 → 分数 → 状态文字
# =============================================================================
render_frame:
    addi sp, sp, -12
    sw   ra, 8(sp)
    sw   s0, 4(sp)
    sw   s1, 0(sp)
    # ---- 棋盘 20 行 x 10 列全量重绘 ----
    li   s0, 0                      # y
rf_row:
    li   s1, 0                      # x
rf_cell:
    slli t0, s0, 3
    slli t1, s0, 1
    add  t0, t0, t1                 # y*10
    add  t0, t0, s1
    li   t1, G_BOARD
    add  t0, t0, t1
    lbu  t2, 0(t0)
    beqz t2, rf_empty
    li   t3, CT_BASE
    addi t4, t2, -1
    add  t3, t3, t4
    lbu  t5, 0(t3)                  # fg
    li   t6, CH_BLOCK
    j    rf_write
rf_empty:
    li   t5, CLR_WHITE
    li   t6, CH_SPACE
rf_write:
    slli t3, t5, 12
    or   t3, t3, t6                 # 半字 = fg<<12 | ch
    slli t4, t3, 16
    or   a2, t3, t4                 # 两格相同
    addi a0, s0, SCREEN_ROW0
    slli t0, s1, 1
    addi a1, t0, SCREEN_COL0
    jal ra, fb_pair
    addi s1, s1, 1
    li   t0, BOARD_COLS
    blt  s1, t0, rf_cell
    addi s0, s0, 1
    li   t0, BOARD_ROWS
    blt  s0, t0, rf_row
    # ---- 当前块叠画 ----
    li   t0, G_MODE
    lw   t1, 0(t0)
    li   t2, MODE_OVER
    beq  t1, t2, rf_skip_piece
    li   t0, G_PIECE
    lw   t1, 0(t0)
    li   t0, G_ROT
    lw   t2, 0(t0)
    li   t0, G_PX
    lw   t3, 0(t0)
    li   t0, G_PY
    lw   t4, 0(t0)
    li   t5, PT_BASE
    slli t6, t1, 5
    add  t5, t5, t6
    slli t6, t2, 3
    add  t5, t5, t6
    li   t6, CT_BASE
    add  t6, t6, t1
    lbu  s0, 0(t6)                  # fg
    slli s0, s0, 12
    ori  s0, s0, CH_BLOCK
    slli s1, s0, 16
    or   a2, s0, s1
    li   a4, 4
rf_pc:
    lbu  a5, 0(t5)
    srli a6, a5, 4                  # dx
    andi a5, a5, 15                 # dy
    add  a5, a5, t3                 # bx
    add  a6, a6, t4                 # by
    bltz a5, rf_pc_next
    li   t0, BOARD_COLS
    bge  a5, t0, rf_pc_next
    bltz a6, rf_pc_next
    li   t0, BOARD_ROWS
    bge  a6, t0, rf_pc_next
    addi a0, a6, SCREEN_ROW0
    slli t0, a5, 1
    addi a1, t0, SCREEN_COL0
    jal ra, fb_pair
rf_pc_next:
    addi t5, t5, 1
    addi a4, a4, -1
    bnez a4, rf_pc
rf_skip_piece:
    # ---- 分数（VGA 十进制 4 位 + SEG7 + LED）----
    jal ra, draw_score
    # ---- 状态文字 ----
    li   t0, G_MODE
    lw   t1, 0(t0)
    li   t2, MODE_PAUSED
    bne  t1, t2, rf_not_paused
    txt2 13, 4, 80, 65             # "PA"
    txt2 13, 6, 85, 83             # "US"
    txt2 13, 8, 69, 68             # "ED"
    j    rf_status_done
rf_not_paused:
    li   t2, MODE_OVER
    bne  t1, t2, rf_status_done
    txt2 13, 3,  71, 65            # "GA"
    txt2 13, 5,  77, 69            # "ME"
    txt2 13, 7,  32, 79            # " O"
    txt2 13, 9,  86, 69            # "VE"
    txt2 13, 11, 82, 32            # "R "
    txt2 15, 3,  80, 82            # "PR"
    txt2 15, 5,  69, 83            # "ES"
    txt2 15, 7,  83, 32            # "S "
    txt2 15, 9,  82, 32            # "R "
    txt2 15, 11, 84, 79            # "TO"
    txt2 15, 13, 32, 82            # " R"
    txt2 15, 15, 69, 83            # "ES"
    txt2 15, 17, 84, 65            # "TA"
    txt2 15, 19, 82, 84            # "RT"
rf_status_done:
    lw   s1, 0(sp)
    lw   s0, 4(sp)
    lw   ra, 8(sp)
    addi sp, sp, 12
    jalr x0, ra, 0
# =============================================================================
# draw_score —— VGA 上画 4 位十六进制分数（行 1 列 8..11），并写 SEG7/LED
#   v1 简化：不用 DIVU/REMU，逐半字节转字符
# =============================================================================
draw_score:
    addi sp, sp, -12
    sw   ra, 8(sp)
    sw   s0, 4(sp)
    sw   s1, 0(sp)
    li   t0, G_SCORE
    lw   t1, 0(t0)                 # t1 = score
    nop
    nop
    # 4 个半字节 → G_TMP（高位在前）
    li   s0, G_TMP
    addi s0, s0, 3
    li   s1, 4
ds_digit:
    andi t2, t1, 15
    srli t1, t1, 4
    li   t3, 10
    blt  t2, t3, ds_dec
    addi t2, t2, 7                # 'A'-'0'-10
ds_dec:
    addi t2, t2, CH_0
    sb   t2, 0(s0)
    addi s0, s0, -1
    addi s1, s1, -1
    bnez s1, ds_digit
    # 画 4 位
    li   a0, 1
    li   a1, 8
    li   s0, G_TMP
    li   s1, 4
ds_draw:
    lbu  t2, 0(s0)
    li   t3, CLR_WHITE
    slli t3, t3, 12
    or   a2, t3, t2
    jal ra, fb_cell
    addi s0, s0, 1
    addi a1, a1, 1
    addi s1, s1, -1
    bnez s1, ds_draw
    # SEG7（十六进制显示，SW[2:0]=111 可见）与 LED
    mmio_base t0
    li   t1, G_SCORE
    lw   t2, 0(t1)
    nop
    nop
    sw   t2, REG_SEG7(t0)
    sw   t2, REG_LED(t0)
    lw   s1, 0(sp)
    lw   s0, 4(sp)
    lw   ra, 8(sp)
    addi sp, sp, 12
    jalr x0, ra, 0