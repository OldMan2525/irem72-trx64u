// The Irem M72/M84 debug dump: see irem72dump.h and docs/S13-debug.md. The machine is not held and not reset for it.
#include "irem72dump.h"
#include "irem72_regs.h"
#include <stdio.h>
#include <string.h>

#define IR_DUMP_CHUNK  32768u
#define IR_WIN_BYTES   0x01000000u        // the application's DDR2 window (16 MB from IR_DDR_BASE)
#define IR_DUMP_GAP_MS 100

enum { S_REGS, S_PROBE, S_INFO, S_REGS2, S_PROBE2, S_CPU0, S_CPU7, S_BGA, S_BGB, S_SPR, S_SMP, S_FB, S_N };
static const char *const sec_names[S_N] = { "regs", "probe", "info", "regs2", "probe2", "cpu0", "cpu7", "bga", "bgb", "spr", "smp", "fb" };

struct DumpSec {
    uint32_t off;                          // in the file
    uint32_t size;
    uint32_t ddr;                          // absolute DDR2 byte address; 0: not memory
    uint32_t aux;                          // fb: buffer index; regions: byte offset inside the machine's window
    const uint8_t *data;                   // taken from here instead of the DDR2
};

alignas(16) static uint8_t g_dump[IR_DUMP_CHUNK];

static bool in_window(uint64_t addr, uint32_t n)
{
    return addr >= IR_DDR_BASE && addr + n <= (uint64_t)IR_DDR_BASE + IR_WIN_BYTES;
}

static void put32(uint8_t *p, uint32_t v)
{
    for (int i = 0; i < 4; i++) {
        p[i] = (uint8_t)(v >> (8 * i));
    }
}

// registers 000-1FF, then one snapshot of the probe words. A domain whose clock stands never answers: its done bit stays 0 and the words keep what they had.
static void take(CoreIo *io, uint8_t *regs, uint8_t *probe)
{
    for (uint32_t r = 0; r < IR_DUMP_REGS; r++) {
        regs[r] = io->rd(r);
    }
    memset(probe, 0, IR_DUMP_PROBE);
    io->wr(IR_PROBE_CTL, 1);
    const uint32_t t0 = io->now_ms();
    put32(probe + 4, t0);
    while ((io->rd(IR_PROBE_CTL) & 7) != 7 && io->now_ms() - t0 < 5) {
        io->delay_us(10);
    }
    probe[0] = io->rd(IR_PROBE_CTL);
    for (uint32_t i = 0; i < 4 * IR_DUMP_WORDS; i++) {
        probe[16 + i] = io->rd(IR_PROBE + i);
    }
}

static void make_info(const IrDumpInfo &in, uint8_t *p)
{
    memset(p, 0, IR_DUMP_INFO);
    put32(p, (in.loaded ? 1u : 0u) | (in.dip_known ? 2u : 0u));
    p[4] = in.plan ? in.plan->board_cfg : 0;
    p[5] = in.dip[0];
    p[6] = in.dip[1];
    p[7] = in.dip_mode;
    for (int i = 0; in.plan && i < IR_NREGIONS; i++) {
        put32(p + 8 + 8 * i, in.plan->r[i].off);
        put32(p + 12 + 8 * i, in.plan->r[i].len);
    }
    snprintf((char *)p + 80, 96, "%s", in.name ? in.name : "");
    snprintf((char *)p + 176, 256, "%s", in.path ? in.path : "");
    snprintf((char *)p + 432, 160, "%s", in.release_why ? in.release_why : "");
}

// header, then every section at its offset, in order
static bool write_all(CoreIo *io, CoreFile *f, const uint8_t *hdr, const DumpSec *sec)
{
    if (!f->write(0, hdr, IR_DUMP_HDR)) {
        return false;
    }
    for (int i = 0; i < S_N; i++) {
        for (uint32_t o = 0; o < sec[i].size; o += IR_DUMP_CHUNK) {
            const uint32_t n = sec[i].size - o > IR_DUMP_CHUNK ? IR_DUMP_CHUNK : sec[i].size - o;
            if (sec[i].data) {
                memcpy(g_dump, sec[i].data + o, n);
            } else {
                io->ddr_read(sec[i].ddr - IR_DDR_BASE + o, g_dump, n);
            }
            if (!f->write(sec[i].off + o, g_dump, n)) {
                return false;
            }
        }
    }
    return f->sync();
}

int ir_dump(CoreCtx *c, const IrDumpInfo &info, char *path, int pathlen, uint32_t *bytes, char *msg, int msglen)
{
    CoreIo *io = c->io;
    static uint8_t regs[2][IR_DUMP_REGS], probe[2][IR_DUMP_PROBE], inf[IR_DUMP_INFO], hdr[IR_DUMP_HDR];
    take(io, regs[0], probe[0]);                       // the two snapshots first, 100 ms apart: before the memory reads and the file writes take their time
    io->delay_ms(IR_DUMP_GAP_MS);
    take(io, regs[1], probe[1]);
    make_info(info, inf);
    uint32_t flags = 0;

    DumpSec sec[S_N];
    memset(sec, 0, sizeof(sec));
    const struct { int s; uint8_t *d; uint32_t n; } mem_sec[5] = {
        { S_REGS, regs[0], IR_DUMP_REGS }, { S_PROBE, probe[0], IR_DUMP_PROBE }, { S_INFO, inf, IR_DUMP_INFO }, { S_REGS2, regs[1], IR_DUMP_REGS }, { S_PROBE2, probe[1], IR_DUMP_PROBE } };
    for (int i = 0; i < 5; i++) {
        sec[mem_sec[i].s].data = mem_sec[i].d;
        sec[mem_sec[i].s].size = mem_sec[i].n;
    }
    const struct { int s; uint32_t reg, def, off; } rg[6] = {
        { S_CPU0, IR_CPU_BASE, IR_W_CPU, 0 }, { S_CPU7, IR_CPU_BASE, IR_W_CPU, IR_DUMP_CPU_TOP }, { S_BGA, IR_BGA_BASE, IR_W_BGA, 0 },
        { S_BGB, IR_BGB_BASE, IR_W_BGB, 0 }, { S_SPR, IR_SPR_BASE, IR_W_SPR, 0 }, { S_SMP, IR_SMP_BASE, IR_W_SMP, 0 } };
    for (int i = 0; i < 6; i++) {
        uint64_t a = (uint64_t)ir_rd32(io, rg[i].reg) + rg[i].off;
        if (!in_window(a, IR_DUMP_WIN)) {
            flags |= IR_DUMP_F_BAD_BASE;
            a = IR_DDR_BASE + rg[i].def + rg[i].off;
        }
        sec[rg[i].s].size = IR_DUMP_WIN;
        sec[rg[i].s].ddr = (uint32_t)a;
        sec[rg[i].s].aux = rg[i].off;
    }
    const uint8_t latest = io->rd(IR_FB_LATEST);
    if (latest & 0x80) {
        flags |= IR_DUMP_F_FB_VALID;
    }
    uint64_t fb = (uint64_t)ir_rd32(io, IR_FB_BASE) + (uint64_t)(latest & 3) * ir_rd32(io, IR_FB_STRIDE);
    if (!in_window(fb, IR_DUMP_FB)) {
        flags |= IR_DUMP_F_BAD_FB;
        fb = IR_DDR_BASE + IR_W_FB + (latest & 3) * IR_FB_STRIDE_B;
    }
    sec[S_FB].size = IR_DUMP_FB;
    sec[S_FB].ddr = (uint32_t)fb;
    sec[S_FB].aux = latest & 3;

    uint32_t total = IR_DUMP_HDR;
    for (int i = 0; i < S_N; i++) {
        sec[i].off = total;
        total += (sec[i].size + 15u) & ~15u;           // every size is a multiple of 16 already: no gaps
    }
    memset(hdr, 0, sizeof(hdr));
    memcpy(hdr, "IREMDUMP", 8);
    put32(hdr + 8, IR_DUMP_VERSION);
    put32(hdr + 12, IR_DUMP_HDR);
    put32(hdr + 16, total);
    put32(hdr + 20, S_N);
    put32(hdr + 24, flags);
    put32(hdr + 28, io->now_ms());
    for (int i = 0; i < S_N; i++) {
        uint8_t *e = hdr + 32 + i * IR_DUMP_ENTRY;
        snprintf((char *)e, 8, "%s", sec_names[i]);
        put32(e + 8, sec[i].off);
        put32(e + 12, sec[i].size);
        put32(e + 16, sec[i].ddr);
        put32(e + 20, sec[i].aux);
    }

    static const char *const roots[] = { "/usb0", "/usb1", "/usb2", "/usb3", "/sd" };
    for (unsigned r = 0; r < sizeof(roots) / sizeof(roots[0]); r++) {
        snprintf(path, pathlen, "%s/%s", roots[r], IR_DUMP_NAME);
        if (!c->fs->save(path, "", 0)) {               // makes or empties the file: the chunks are appended
            continue;
        }
        CoreFile *f = c->fs->open(path, true);
        const bool ok = f && f->writable() && write_all(io, f, hdr, sec);
        if (f) {
            c->fs->close(f);
        }
        if (!ok) {
            c->fs->remove(path);
            snprintf(msg, msglen, "Debug dump failed: %s could not be written (medium full or gone?)", path);
            return 1;
        }
        *bytes = total;
        return 0;
    }
    snprintf(msg, msglen, "Debug dump failed: no USB stick or SD card takes a file");
    return 1;
}
