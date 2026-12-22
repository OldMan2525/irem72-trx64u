// S13: "Save debug dump": the state of the real board in one file on a USB stick (docs/S13-debug.md), read with scripts/s13.sh. Derived from cps1dump.h of the CPS-1 port (same author).
// Pure: CoreFs and CoreIo only, so a bench runs it against a model. Registers and the probe words (rtl/irem_probe.v) over the core window, memory over the application's own DDR2 window.
#ifndef IREM72_DUMP_H
#define IREM72_DUMP_H

#include "ctx.h"
#include "irem72load.h"

#define IR_DUMP_NAME     "irem72dump.bin"
#define IR_DUMP_VERSION  1u
#define IR_DUMP_HDR      512u             // file header with the section table
#define IR_DUMP_ENTRY    32u              // bytes of one section entry, the first at offset 32
#define IR_DUMP_REGS     0x200u           // register window 000-1FF
#define IR_DUMP_PROBE    160u             // 16 bytes (PROBE_CTL, u32 app time of the snapshot at 4) + 36 words
#define IR_DUMP_WORDS    36u
#define IR_DUMP_WIN      0x10000u         // 64 KB of each DDR2 region
#define IR_DUMP_CPU_TOP  0x70000u         // the last 64 KB of the V30's 512 KB ROM window: the reset vector FFFF0 is at 7FFF0
#define IR_DUMP_FB       (384u * 256u * 2u)
#define IR_DUMP_INFO     592u

#define IR_DUMP_F_FB_VALID  0x1u          // FB_LATEST b7 was set
#define IR_DUMP_F_BAD_FB    0x2u          // fb_base / fb_stride pointed outside the window: the application's defaults were read
#define IR_DUMP_F_BAD_BASE  0x4u          // a region base did: the application's default was read

// what the application knows about the game (section "info")
struct IrDumpInfo {
    bool loaded, dip_known;
    uint8_t dip[2], dip_mode;
    const char *name, *path, *release_why;
    const IrPlan *plan;
};

// Writes the file into the root of the first medium that takes it (/usb0 .. /usb3, /sd), replacing an older one. 0 with the path in `path`, or 1 with a reason in msg.
int ir_dump(CoreCtx *c, const IrDumpInfo &info, char *path, int pathlen, uint32_t *bytes, char *msg, int msglen);

#endif
