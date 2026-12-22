// The MRA-assembled .rom of an Irem M72/M84 game (MiSTer-devel Arcade-IremM72 releases/*.mra + the mra tool): what the file says, where the regions go in the DDR2 and in the core's
// block RAMs, and what the core is told (S10; the layout is docs/S0-analysis.md section d, the parser upstream's rtl/rom.sv). Pure: CoreFs and CoreIo only, so a bench runs it
// against a model of the register block and the DDR2.
//
// File: byte 0 board_cfg {3'b0, m84, main_mculatch, memory_map[2:0]}; then per region: index (0..8, 0xFF = previous + 1), size (3 bytes, big endian; 0 = region absent), data.
// Regions: 0 V30 program, 1 sprites, 2 BG layer A, 3 BG layer B, 4 8751 MCU program, 5 samples, 6 sample offsets, 7 protection data, 8 sound ROM (M84 Z80).
// 0, 1, 2, 3 and 5 go to the DDR2 (the sprites with every 128 byte block permuted as upstream's reorder_64 does), 8 goes byte by byte through the LDR registers into the core's block RAM.
// 4, 6 and 7 belong to the MCU, which this core does not have (HAS_MCU=0): a file that carries one of them is refused.
#ifndef IREM72_LOAD_H
#define IREM72_LOAD_H

#include "ctx.h"

#define IR_NREGIONS 9

// The DDR2 map of the application (offsets from the DDR2 window at 0x01000000)
#define IR_DDR_BASE     0x01000000u
#define IR_W_CPU        0x00100000u
#define IR_W_SPR        0x00200000u
#define IR_W_BGA        0x00400000u
#define IR_W_BGB        0x00600000u
#define IR_W_SMP        0x00800000u
#define IR_W_FB         0x00D00000u     // four frame buffers 256 KB apart (384 x 256 x 2 = 192 KB): 0x01D00000..0x01DFFFFF, below the firmware RAM disk at 0x02000000
#define IR_FB_STRIDE_B  0x00040000u

#define IR_CPU_MAX      0x00080000u     // the machine's windows (irem_mem)
#define IR_SPR_MAX      0x00100000u
#define IR_BG_MAX       0x00200000u
#define IR_SMP_MAX      0x00040000u
#define IR_SND_MAX      0x00010000u

#define IR_CS_SAMPLES   0x02u           // m72's bram_cs, one hot
#define IR_CS_SOUND     0x10u

#define IR_CFG_M84      0x10u

struct IrRegion {
    uint32_t off, len;                  // in the file; len 0 = absent
};

struct IrPlan {
    uint8_t board_cfg;
    IrRegion r[IR_NREGIONS];
};

// Reads the region table of the open file and checks that this core can run it. 0, or a reason in msg.
int ir_plan(CoreFile *f, IrPlan *out, char *msg, int msglen);

// Opens the file, plans it, writes the DDR2 regions (read back in samples; the rest of each window is zeroed) and the block RAM bytes. The machine must be held.
// Does not touch the other registers. 0, or a reason in msg. `ms` (may be null) gets the milliseconds it took.
int ir_load(CoreCtx *c, const char *path, IrPlan *plan, char *msg, int msglen, uint32_t *ms);

// board_cfg and the five region bases into the core, read back. 0, or a reason in msg.
int ir_write_plan(CoreIo *io, const IrPlan &plan, char *msg, int msglen);

void ir_wr32(CoreIo *io, uint32_t reg, uint32_t v);
uint32_t ir_rd32(CoreIo *io, uint32_t reg);

// The DIP bytes of a game: the table of irem72dip.h by the .rom file's name without extension. True when the name is in it; out[0..1] = A, B (0 when it is not).
bool ir_dip_lookup(const char *name, uint8_t out[2]);

#endif
