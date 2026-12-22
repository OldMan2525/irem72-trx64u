// S13: the debug dump writer (app/lib/irem72dump.cc) against a model of the registers, the probe block, the DDR2 and the file system: layout round trip, two snapshots, a dead clock,
// bases outside the window, a medium that fails. With two arguments it also writes the dump and a .rom whose regions are what the DDR2 holds (synthetic bytes, no game) for scripts/s13.sh.
#include <vector>
#include <stdio.h>
#include "check.h"
#include "fakes.h"
#include "irem72_regs.h"
#include "irem72load.h"
#include "irem72dump.h"

// the probe words of a healthy board, moving from snapshot to snapshot
struct DumpIo : FakeIo {
    int snaps = 0;
    uint8_t done_mask = 7;
    uint32_t w[IR_DUMP_WORDS] = { };
    uint32_t snd_n = 0, snd_sum = 0, reads[6] = { };                 // words 20-22 and 9-14: what agrees with the .rom
    DumpIo() { ddr.assign(0x01000000, 0); }
    void on_wr(uint32_t reg, uint8_t v) override
    {
        if (reg != IR_PROBE_CTL) return;
        snaps++;
        const uint32_t k = (uint32_t)snaps;
        w[0] = 1u << 28 | 0x62u << 16 | ((100 + 3125 * k) & 4095);
        w[1] = 0x1A13FFFFu;
        w[2] = (5u * k) << 24 | 1000000u * k;
        w[3] = (200u * k) << 16 | 100;
        w[4] = 0x10000000u | 0x00412;
        w[6] = 0x00400012u + k;
        w[7] = 0x400; w[8] = 0x2FFF0;
        w[15] = 500000u * k; w[16] = 0x0038;
        w[17] = (6u * k) << 16 | 6u * k;
        w[18] = (1536u * k & 4095) << 16 | ((900u * k) & 4095);
        w[19] = (3u * k) << 16 | 3u * k;
        w[20] = 0x10; w[21] = snd_n; w[22] = snd_sum;
        w[9] = reads[0]; w[10] = reads[1]; w[11] = reads[2]; w[12] = reads[3]; w[13] = reads[4]; w[14] = reads[5];
        w[24] = 400000; w[23] = 200000; w[25] = 1000u << 16 | 3000; w[26] = 0x10170A11;
        for (int i = 27; i <= 28; i++) w[i] = (77u * k) << 16 | (77u * k);
        w[29] = ((900u * k) & 4095) << 16 | ((9375 * k) & 4095);
        w[30] = 0x7FFF0;
        w[31] = (900u * k) << 16 | (900u * k);
        w[32] = (80u * k) << 16 | (80u * k);
        w[33] = (48u * k) << 16 | ((14648 * k) & 4095);
        w[34] = 1; w[35] = 0x31425250;
        for (uint32_t i = 0; i < 4 * IR_DUMP_WORDS; i++) regs[IR_PROBE + i] = (uint8_t)(w[i / 4] >> (8 * (i % 4)));
        regs[IR_PROBE_CTL] = done_mask;
    }
};
struct Rig {
    DumpIo io; FakeFs fs; CoreCtx c;
    Rig() { memset((void *)&c, 0, sizeof(c)); c.io = &io; c.fs = &fs; }
};

static uint32_t get32(const std::vector<uint8_t> &f, size_t o) { return f[o] | f[o + 1] << 8 | f[o + 2] << 16 | (uint32_t)f[o + 3] << 24; }
static void fill(uint8_t *v, size_t n, uint32_t seed)
{
    uint32_t x = seed * 2654435761u + 1;
    for (size_t i = 0; i < n; i++) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; v[i] = (uint8_t)x; }
}
static void put_file(const char *p, const uint8_t *d, size_t n)
{
    FILE *f = fopen(p, "wb");
    if (!f || fwrite(d, 1, n, f) != n) { printf("FAIL cannot write %s\n", p); g_fails++; }
    if (f) fclose(f);
}

int main(int argc, char **argv)
{
    // a .rom: program 512 KB, sprites, tiles A, samples, sound; then the DDR2 as the loader leaves it
    const uint32_t lens[9] = { 0x80000, 0x40000, 0x40000, 0, 0, 0x8000, 0, 0, 0x10000 };
    std::vector<uint8_t> rom(1, 0x13);
    IrPlan plan = { };
    plan.board_cfg = 0x13;
    for (int i = 0; i < 9; i++) {
        if (!lens[i]) continue;
        rom.push_back((uint8_t)i); rom.push_back(lens[i] >> 16); rom.push_back(lens[i] >> 8); rom.push_back(lens[i]);
        plan.r[i] = { (uint32_t)rom.size(), lens[i] };
        std::vector<uint8_t> d(lens[i]);
        fill(d.data(), d.size(), 20 + i);
        rom.insert(rom.end(), d.begin(), d.end());
    }
    Rig r;
    FakeFs lf; lf.put("/g.rom", rom);
    CoreCtx lc; memset((void *)&lc, 0, sizeof(lc)); lc.io = &r.io; lc.fs = &lf;
    r.io.regs[IR_STATUS] = IR_STATUS_LDR_IDLE;
    char msg[200] = "";
    IrPlan got;
    // ir_load writes the DDR2 exactly as on the board (the LDR registers of this model keep no address count: the sound check of ir_load is fed below)
    std::vector<uint8_t> nosound(rom.begin(), rom.end() - (0x10000 + 4));
    nosound[0] = 0x03;                      // an M72 board byte: the sound region is not asked for (this model has no LDR address count)
    lf.put("/g.rom", nosound);
    CHECK_EQ(ir_load(&lc, "/g.rom", &got, msg, sizeof(msg), 0), 0);
    CHECK_EQ(ir_write_plan(&r.io, plan, msg, sizeof(msg)), 0);
    fill(&r.io.ddr[IR_W_FB + 2 * IR_FB_STRIDE_B], IR_DUMP_FB, 7);
    ir_wr32(&r.io, IR_FB_BASE, IR_DDR_BASE + IR_W_FB);
    ir_wr32(&r.io, IR_FB_STRIDE, IR_FB_STRIDE_B);
    r.io.regs[IR_FB_LATEST] = 0x82;
    r.io.regs[IR_STATUS] = 0x3C;
    r.fs.put("/usb0/irem72dump.bin", std::vector<uint8_t>(2000000, 0x55));          // an older, longer dump: replaced

    r.io.snd_n = lens[8];
    for (uint32_t i = 0; i < lens[8]; i++) r.io.snd_sum = (r.io.snd_sum + rom[rom.size() - lens[8] + i]) & 0xFFFF;
    {   // the V30's first reads: the reset vector, FFFF0.. = 7FFF0 of the program region
        const uint8_t *v = &rom[plan.r[0].off + 0x7FFF0];
        auto word = [&](int i) { return (uint32_t)(v[2 * i] | v[2 * i + 1] << 8); };
        r.io.reads[0] = word(0) << 16 | word(1); r.io.reads[1] = word(2) << 16 | word(3);
        for (int i = 0; i < 4; i++) r.io.reads[2 + i] = 0xFFFF0 + 2 * i;
    }

    const IrDumpInfo info = { true, true, { 0, 0 }, 0, "rtype2", "/usb0/rtype2.rom", "", &plan };
    char path[64];
    uint32_t bytes = 0;
    const uint32_t t0 = r.io.now_ms();
    int rc = ir_dump(&r.c, info, path, sizeof(path), &bytes, msg, sizeof(msg));
    CHECK_EQ(rc, 0);
    if (rc) { printf("  %s\n", msg); return 1; }
    CHECK(!strcmp(path, "/usb0/irem72dump.bin"));
    CHECK_EQ(r.fs.open_files, 0);
    CHECK_EQ(r.io.snaps, 2);
    CHECK(r.io.now_ms() - t0 >= 100);
    std::vector<uint8_t> f = r.fs.files["/usb0/irem72dump.bin"];
    CHECK_EQ(f.size(), bytes);
    CHECK_EQ(bytes, IR_DUMP_HDR + 2 * (IR_DUMP_REGS + IR_DUMP_PROBE) + IR_DUMP_INFO + 6 * IR_DUMP_WIN + IR_DUMP_FB);
    CHECK(!memcmp(f.data(), "IREMDUMP", 8));
    CHECK_EQ(get32(f, 16), bytes);
    CHECK_EQ(get32(f, 20), 12u);
    CHECK_EQ(get32(f, 24), IR_DUMP_F_FB_VALID);
    const char *names[12] = { "regs", "probe", "info", "regs2", "probe2", "cpu0", "cpu7", "bga", "bgb", "spr", "smp", "fb" };
    uint32_t off[12], size[12];
    for (int i = 0; i < 12; i++) {
        const size_t e = 32 + i * IR_DUMP_ENTRY;
        CHECK(!strncmp((const char *)&f[e], names[i], 8));
        off[i] = get32(f, e + 8); size[i] = get32(f, e + 12);
        CHECK(off[i] + (uint64_t)size[i] <= f.size());
    }
    CHECK(!memcmp(&f[off[0]], r.io.regs, 0x100));
    CHECK_EQ(f[off[1]], 7);
    CHECK_EQ(get32(f, off[1] + 16 + 4 * 35), 0x31425250u);
    CHECK(get32(f, off[1] + 16 + 4 * 2) != get32(f, off[4] + 16 + 4 * 2));             // two snapshots
    CHECK_EQ(f[off[2] + 4], 0x13);
    CHECK_EQ(get32(f, off[2] + 12), lens[0]);
    CHECK(!strcmp((const char *)&f[off[2] + 80], "rtype2"));
    CHECK(!memcmp(&f[off[5]], &r.io.ddr[IR_W_CPU], IR_DUMP_WIN));
    CHECK(!memcmp(&f[off[6]], &r.io.ddr[IR_W_CPU + IR_DUMP_CPU_TOP], IR_DUMP_WIN));
    CHECK(!memcmp(&f[off[7]], &r.io.ddr[IR_W_BGA], IR_DUMP_WIN));
    CHECK(!memcmp(&f[off[9]], &r.io.ddr[IR_W_SPR], IR_DUMP_WIN));
    CHECK(!memcmp(&f[off[10]], &r.io.ddr[IR_W_SMP], IR_DUMP_WIN));
    CHECK(!memcmp(&f[off[11]], &r.io.ddr[IR_W_FB + 2 * IR_FB_STRIDE_B], IR_DUMP_FB));
    if (argc > 2) {
        put_file(argv[1], f.data(), f.size());
        put_file(argv[2], rom.data(), rom.size());
    }

    // a dead clk96, garbage bases: the dump is still written
    {
        Rig z;
        z.io.done_mask = 5;
        ir_wr32(&z.io, IR_CPU_BASE, 0xFFFFF000u);
        const IrDumpInfo none = { false, false, { 0, 0 }, 0, "", "", "M72: no game loaded", 0 };
        CHECK_EQ(ir_dump(&z.c, none, path, sizeof(path), &bytes, msg, sizeof(msg)), 0);
        std::vector<uint8_t> g = z.fs.files["/usb0/irem72dump.bin"];
        CHECK(get32(g, 24) & IR_DUMP_F_BAD_BASE);
        CHECK(get32(g, 24) & IR_DUMP_F_BAD_FB);
        CHECK_EQ(g[get32(g, 32 + IR_DUMP_ENTRY + 8)], 5);
        CHECK_EQ(g.size(), bytes);
    }
    // the first medium that takes a file
    {
        Rig z;
        z.fs.deny_prefix = "/usb0";
        CHECK_EQ(ir_dump(&z.c, info, path, sizeof(path), &bytes, msg, sizeof(msg)), 0);
        CHECK(!strcmp(path, "/usb1/irem72dump.bin"));
    }
    {
        Rig z;
        z.fs.read_only = true;
        CHECK_EQ(ir_dump(&z.c, info, path, sizeof(path), &bytes, msg, sizeof(msg)), 1);
        CHECK(strstr(msg, "no USB stick"));
    }
    // the stick fails in the middle: a reason, and no half file left
    {
        Rig z;
        z.fs.write_fail_at = 3;
        CHECK_EQ(ir_dump(&z.c, info, path, sizeof(path), &bytes, msg, sizeof(msg)), 1);
        CHECK(strstr(msg, "could not be written"));
        CHECK_EQ(z.fs.open_files, 0);
        CHECK_EQ(z.fs.files.count("/usb0/irem72dump.bin"), 0u);
    }
    DONE("test_irem72dump");
}
