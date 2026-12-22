// The Irem M72/M84 .rom loader: see irem72load.h.
#include "irem72load.h"
#include "irem72_regs.h"
#include "irem72dip.h"
#include <ctype.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

void ir_wr32(CoreIo *io, uint32_t reg, uint32_t v)
{
    for (int i = 0; i < 4; i++) {
        io->wr(reg + (uint32_t)i, (uint8_t)(v >> (8 * i)));
    }
}

uint32_t ir_rd32(CoreIo *io, uint32_t reg)
{
    uint32_t v = 0;
    for (int i = 0; i < 4; i++) {
        v |= (uint32_t)io->rd(reg + (uint32_t)i) << (8 * i);
    }
    return v;
}

static const char *const region_names[IR_NREGIONS] = { "program", "sprite", "tile A", "tile B", "MCU", "sample", "sample offset", "protection", "sound" };
static const uint32_t region_max[IR_NREGIONS] = { IR_CPU_MAX, IR_SPR_MAX, IR_BG_MAX, IR_BG_MAX, 0, IR_SMP_MAX, 0, 0, IR_SND_MAX };

int ir_plan(CoreFile *f, IrPlan *out, char *msg, int msglen)
{
    memset(out, 0, sizeof(*out));
    const uint64_t size = f->size();
    bool seen[IR_NREGIONS] = { };
    uint8_t b[4];
    if (size < 8 || !f->read(0, &out->board_cfg, 1)) {
        snprintf(msg, msglen, "Not an M72 .rom: too small or unreadable");
        return 1;
    }
    if ((out->board_cfg & 0xE0) || (out->board_cfg & 7) > 4) {
        snprintf(msg, msglen, "Not an M72 .rom: board byte %02X (the file has to come from the game's MRA with the mra tool)", (unsigned)out->board_cfg);
        return 1;
    }
    uint64_t pos = 1;
    int region = -1;
    while (pos < size) {
        if (pos + 4 > size || !f->read(pos, b, 4)) {
            snprintf(msg, msglen, "Not an M72 .rom: it ends inside a region header");
            return 1;
        }
        region = b[0] == 0xFF ? region + 1 : b[0];
        if (region >= IR_NREGIONS || seen[region]) {
            snprintf(msg, msglen, "Not an M72 .rom: region %d is %s", region, region >= IR_NREGIONS ? "unknown" : "there twice");
            return 1;
        }
        seen[region] = true;
        const uint32_t len = (uint32_t)b[1] << 16 | (uint32_t)b[2] << 8 | b[3];
        pos += 4;
        if (len > size - pos) {
            snprintf(msg, msglen, "This .rom is cut off: the %s region needs %u KB, the file has less", region_names[region], (unsigned)(len >> 10));
            return 1;
        }
        out->r[region].off = (uint32_t)pos;
        out->r[region].len = len;
        pos += len;
    }
    if (out->r[4].len || out->r[6].len || out->r[7].len) {
        snprintf(msg, msglen, "This game needs the Irem 8751 MCU, which this core does not have (R-Type, R-Type II, Hammerin' Harry and Daiku no Gensan M84 do not)");
        return 1;
    }
    for (int i = 0; i < IR_NREGIONS; i++) {
        if (out->r[i].len > region_max[i]) {
            snprintf(msg, msglen, "This .rom's %s region is %u KB, the core holds %u KB", region_names[i], (unsigned)(out->r[i].len >> 10), (unsigned)(region_max[i] >> 10));
            return 1;
        }
    }
    if (!out->r[0].len || !out->r[1].len || !out->r[2].len) {
        snprintf(msg, msglen, "Not an M72 .rom: the program, sprite or tile region is missing");
        return 1;
    }
    if ((out->board_cfg & IR_CFG_M84) && !out->r[8].len) {
        snprintf(msg, msglen, "Not a complete M84 .rom: the sound ROM region is missing");
        return 1;
    }
    return 0;
}

#define IR_CHUNK 65536u                 // a multiple of 128: the sprite permutation stays inside a chunk
alignas(4) static uint8_t g_chunk[IR_CHUNK];
alignas(4) static uint8_t g_perm[IR_CHUNK];

// upstream rom.sv reorder_64: byte o of the region goes to {o[24:7], o[5:2], o[6], o[1:0]}
static void reorder_64(const uint8_t *src, uint8_t *dst, uint32_t n)
{
    for (uint32_t o = 0; o < n; o++) {
        dst[(o & ~127u) | ((o & 0x3Cu) << 1) | ((o & 0x40u) >> 4) | (o & 3u)] = src[o];
    }
}

// What is read back of a chunk written to the DDR2: four pieces of 32 bytes (first, a third, two thirds, last)
static bool verify_chunk(CoreIo *io, uint32_t off, const uint8_t *data, uint32_t n, char *msg, int msglen)
{
    uint8_t back[32];
    const uint32_t pos[4] = { 0, (n / 3) & ~15u, (2 * (n / 3)) & ~15u, n >= 32 ? n - 32 : 0 };
    for (int k = 0; k < 4; k++) {
        const uint32_t m = n - pos[k] < 32 ? n - pos[k] : 32;
        if (!m) {
            continue;
        }
        io->ddr_read(off + pos[k], back, m);
        if (memcmp(back, data + pos[k], m)) {
            uint32_t i = 0;
            while (back[i] == data[pos[k] + i]) {
                i++;
            }
            snprintf(msg, msglen, "M72 FATAL: the DDR2 does not hold what was written at 0x%08X (wrote %02X, read %02X)",
                     (unsigned)(IR_DDR_BASE + off + pos[k] + i), (unsigned)data[pos[k] + i], (unsigned)back[i]);
            return false;
        }
    }
    return true;
}

// one region into its DDR2 window; the rest of the window is zeroed, so nothing of the game before is left
static int load_ddr(CoreCtx *c, CoreFile *f, const IrRegion &r, uint32_t w, uint32_t wsize, bool permute, char *msg, int msglen)
{
    CoreIo *io = c->io;
    for (uint32_t off = 0; off < r.len; off += IR_CHUNK) {
        const uint32_t n = r.len - off > IR_CHUNK ? IR_CHUNK : r.len - off;
        if (!f->read((uint64_t)r.off + off, g_chunk, n)) {
            snprintf(msg, msglen, "Cannot read the .rom (the medium is gone?)");
            return 1;
        }
        const uint32_t np = (n + 127u) & ~127u;
        memset(g_chunk + n, 0, np - n);
        const uint8_t *src = g_chunk;
        if (permute) {
            reorder_64(g_chunk, g_perm, np);
            src = g_perm;
        }
        io->ddr_write(w + off, src, np);
        if (!verify_chunk(io, w + off, src, np, msg, msglen)) {
            return 1;
        }
    }
    uint32_t done = (r.len + 127u) & ~127u;
    if (done < wsize) {
        memset(g_chunk, 0, IR_CHUNK);
        while (done < wsize) {
            const uint32_t n = wsize - done > IR_CHUNK ? IR_CHUNK : wsize - done;
            io->ddr_write(w + done, g_chunk, n);
            done += n;
        }
    }
    return 0;
}

static void ldr_setup(CoreIo *io, uint8_t cs)
{
    io->wr(IR_LDR_ADDR, 0);
    io->wr(IR_LDR_ADDR + 1, 0);
    io->wr(IR_LDR_ADDR_HI, 0);
    io->wr(IR_LDR_CS, cs);
}

// every byte of the sound ROM into the core's block RAM; the address register counts the writes, so its end value shows that all of them arrived
static int load_sound(CoreCtx *c, CoreFile *f, const IrRegion &r, char *msg, int msglen)
{
    CoreIo *io = c->io;
    ldr_setup(io, IR_CS_SOUND);
    for (uint32_t off = 0; off < r.len; off += IR_CHUNK) {
        const uint32_t n = r.len - off > IR_CHUNK ? IR_CHUNK : r.len - off;
        if (!f->read((uint64_t)r.off + off, g_chunk, n)) {
            snprintf(msg, msglen, "Cannot read the .rom (the medium is gone?)");
            return 1;
        }
        for (uint32_t i = 0; i < n; i++) {
            io->wr(IR_LDR_DATA, g_chunk[i]);
            io->delay_us(1);             // irem_ldr's contract: at least 1 us between data writes
        }
    }
    const uint32_t at = (uint32_t)io->rd(IR_LDR_ADDR) | (uint32_t)io->rd(IR_LDR_ADDR + 1) << 8 | (uint32_t)io->rd(IR_LDR_ADDR_HI) << 16;
    if (at != r.len || !(io->rd(IR_STATUS) & IR_STATUS_LDR_IDLE)) {
        snprintf(msg, msglen, "M72 FATAL: the sound ROM load stopped at %u of %u bytes (status %02X)", (unsigned)at, (unsigned)r.len, (unsigned)io->rd(IR_STATUS));
        return 1;
    }
    return 0;
}

int ir_load(CoreCtx *c, const char *path, IrPlan *plan, char *msg, int msglen, uint32_t *ms)
{
    CoreIo *io = c->io;
    const uint32_t t0 = io->now_ms();
    CoreFile *f = c->fs->open(path, false);
    if (!f) {
        snprintf(msg, msglen, "Cannot open %s", path);
        return 1;
    }
    int rc = ir_plan(f, plan, msg, msglen);
    static const struct { int region; uint32_t w, size; bool permute; } ddr[5] = {
        { 0, IR_W_CPU, IR_CPU_MAX, false }, { 1, IR_W_SPR, IR_SPR_MAX, true }, { 2, IR_W_BGA, IR_BG_MAX, false },
        { 3, IR_W_BGB, IR_BG_MAX, false },  { 5, IR_W_SMP, IR_SMP_MAX, false },
    };
    for (int i = 0; !rc && i < 5; i++) {
        rc = load_ddr(c, f, plan->r[ddr[i].region], ddr[i].w, ddr[i].size, ddr[i].permute, msg, msglen);
    }
    if (!rc && plan->r[8].len) {
        rc = load_sound(c, f, plan->r[8], msg, msglen);
    }
    if (!rc && plan->r[5].len) {
        // m72 keeps the sample DAC silent until it has seen one write to its sample region (samples_present, m72.v); the samples themselves are in the DDR2
        ldr_setup(io, IR_CS_SAMPLES);
        io->wr(IR_LDR_DATA, 0);
        io->delay_us(1);
    }
    c->fs->close(f);
    if (ms) {
        *ms = io->now_ms() - t0;
    }
    return rc;
}

int ir_write_plan(CoreIo *io, const IrPlan &plan, char *msg, int msglen)
{
    const uint32_t reg[5] = { IR_CPU_BASE, IR_SPR_BASE, IR_BGA_BASE, IR_BGB_BASE, IR_SMP_BASE };
    const uint32_t val[5] = { IR_DDR_BASE + IR_W_CPU, IR_DDR_BASE + IR_W_SPR, IR_DDR_BASE + IR_W_BGA, IR_DDR_BASE + IR_W_BGB, IR_DDR_BASE + IR_W_SMP };
    io->wr(IR_BOARD_CFG, plan.board_cfg);
    for (int i = 0; i < 5; i++) {
        ir_wr32(io, reg[i], val[i]);
    }
    bool ok = io->rd(IR_BOARD_CFG) == plan.board_cfg;
    for (int i = 0; i < 5; i++) {
        ok = ok && ir_rd32(io, reg[i]) == val[i];
    }
    if (!ok) {
        snprintf(msg, msglen, "M72 FATAL: the board byte or the region registers did not take their values");
        return 1;
    }
    return 0;
}

// letters and digits only, lower case: a name compared the way a person reads it
static void norm(const char *s, char *out, int n)
{
    int k = 0;
    for (; *s && k < n - 1; s++) {
        if (isalnum((unsigned char)*s)) {
            out[k++] = (char)tolower((unsigned char)*s);
        }
    }
    out[k] = 0;
}

bool ir_dip_lookup(const char *name, uint8_t out[2])
{
    char stem[96], set[96], title[96], raw[96];
    snprintf(raw, sizeof(raw), "%s", name);
    char *dot = strrchr(raw, '.');
    if (dot && !strcasecmp(dot, ".rom")) {
        *dot = 0;
    }
    norm(raw, stem, sizeof(stem));
    out[0] = out[1] = 0;
    for (int pass = 0; pass < 2; pass++) {                       // the set name first, then the MRA's full name
        for (int i = 0; i < IR_NDIPS; i++) {
            const IrDip &d = ir_dips[i];
            norm(d.set, set, sizeof(set));
            norm(d.title, title, sizeof(title));
            if (pass == 0 ? !strcmp(stem, set) : !strcmp(stem, title)) {
                out[0] = d.a; out[1] = d.b;
                return true;
            }
        }
    }
    return false;
}
