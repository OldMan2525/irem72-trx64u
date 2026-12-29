// SPDX-License-Identifier: GPL-3.0-or-later
// The Irem M72/M84 descriptor and app code (S10), derived from the CPS-1 app of the same author (form of cores/neogeo/app/lib/neogeo.cc of MultiCore v0.3.6): the game is one MRA-assembled
// .rom chosen in the Library; its regions go into the DDR2 (read by irem_mem) and the sound ROM into the core's block RAM (irem72load.cc), then the reset is released.
// Video system is the 60 Hz menu recipe of OldMan2525/rix-multicore-management notes/large-core-60hz-menu-recipe.md. The register block is rtl/irem_regs.v (docs/regs.md).
// No ROM, no MRA data and no game is part of this application or of the repository.
#include "hk_defaults.h"
#include "ctx.h"
#include "memops.h"
#include "boot.h"
#include "corefolder.h"
#include "irem72_regs.h"
#include "irem72load.h"
#include "irem72dump.h"
#include "engines.h"
#include "mediamounts.h"
#include "picture.h"
#include "pad.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct IrState {
    char name[FS_NAME_MAX + 1];         // the game now loaded: the .rom file's name without the extension
    char path[FS_PATH_MAX];             // its file
    bool loaded;
    bool starting;                      // the start of a game releases the machine now: a failed release is its answer, not a notice
    char release_why[160];              // why the last release left the machine held, "" when it did not
    IrPlan plan;
    bool dip_known;                     // the name is in the table of default DIP bytes (irem72dip.h)
    uint8_t dip_game[2];                // A, B of the game
    int dip_mode;                       // 0 the game's defaults (00 00 where the name is not known), 1 the nibbles below
    uint8_t nib[4];                     // A high, A low, B high, B low
};

static IrState *ir_state(CoreCtx *c)
{
    if (!c->state) {
        c->state = new IrState();
        memset(c->state, 0, sizeof(IrState));
    }
    return (IrState *)c->state;
}

// ---- settings --------------------------------------------------------------------------------------------------------------
static const char *const vsys_names[]   = { "PAL", "NTSC", "PAL-60" };
static const char *const timing_names[] = { "55 Hz (as the board)", "50 Hz" };
static const char *const dipsrc_names[] = { "Game defaults", "Manual" };
static const char *const nib_names[16]  = { "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "A", "B", "C", "D", "E", "F" };
static const char *const vol_names[]    = { "50 %", "75 %", "100 %", "150 %", "200 %" };
static const uint8_t vol_bytes[] = { 0x08, 0x0C, 0x10, 0x18, 0x20 };      // 4.4 gain, 0x10 = 1.0
static const char *const off_on[]       = { "Off", "On" };
static const char *const swap_names[]   = { "Normal", "Swapped" };
static const char *const padmap_names[] = { "Default", "Custom" };

static const RegBind b_timing = { IR_VIDEO_TIMING, 0, 3, 0 };
static const RegBind b_vol    = { IR_AUD_GAIN, 0, 0xFF, vol_bytes };
static const RegBind b_filt   = { IR_GFX_EN, 5, 1, 0 };
static const RegBind b_lay_a  = { IR_GFX_EN, 0, 1, 0 };
static const RegBind b_lay_b  = { IR_GFX_EN, 1, 1, 0 };
static const RegBind b_spr    = { IR_GFX_EN, 2, 1, 0 };
static const RegBind b_swap   = { IR_PADCFG, 0, 1, 0 };

static const Setting settings[] = {
    { "Video system",     vsys_names,   3, 1, WHEN_LIVE,  "irem.set_vsys" },                       // the 60 Hz menu recipe: picture_set_system + VMODE
    { "Game timing",      timing_names, 2, 0, WHEN_RESET, 0, &b_timing },
    { "DIP source",       dipsrc_names, 2, 0, WHEN_RESET, "irem.set_dipsrc" },
    { "DIP A high",       nib_names,   16, 0, WHEN_RESET, "irem.dip_a_hi" },
    { "DIP A low",        nib_names,   16, 0, WHEN_RESET, "irem.dip_a_lo" },
    { "DIP B high",       nib_names,   16, 0, WHEN_RESET, "irem.dip_b_hi" },
    { "DIP B low",        nib_names,   16, 0, WHEN_RESET, "irem.dip_b_lo" },
    { "Game volume",      vol_names,    5, 2, WHEN_LIVE,  0, &b_vol, 0, "audio" },
    { "Audio filters",    off_on,       2, 1, WHEN_LIVE,  0, &b_filt, 0, "audio" },
    { "Layer A",          off_on,       2, 1, WHEN_LIVE,  0, &b_lay_a },
    { "Layer B",          off_on,       2, 1, WHEN_LIVE,  0, &b_lay_b },
    { "Sprites",          off_on,       2, 1, WHEN_LIVE,  0, &b_spr },
    { "Joystick ports",   swap_names,   2, 0, WHEN_LIVE,  0, &b_swap, 0, "input" },
    { "Pad map",          padmap_names, 2, 0, WHEN_LIVE,  "pad.set_map", 0, 0, "input" },
};

// The USB pads: PAD1 / PAD2 are the machine's words (irem_pad.v): b0 right, 1 left, 2 down, 3 up, 4-7 buttons 1-4 (Fire 1, Fire 2, two that no M72 game uses), 8 Start, 9 Coin, 10 Service.
// Default by position (pad.h roles): A = Fire 1, B = Fire 2, X / Y = buttons 3 / 4, Start = Start, Back = Coin, the D-pad and the left stick = the directions, Service none.
static const char *const padbtn_names[11] = { "Right", "Left", "Down", "Up", "Fire 1", "Fire 2", "Button 3", "Button 4", "Start", "Coin", "Service" };
static const uint8_t padbtn_def[11] = { PAD_SRC_RIGHT, PAD_SRC_LEFT, PAD_SRC_DOWN, PAD_SRC_UP,
                                        PAD_ROLE_BOTTOM, PAD_ROLE_RIGHT, PAD_ROLE_LEFT, PAD_ROLE_TOP,
                                        PAD_ROLE_START, PAD_ROLE_SELECT, PAD_SRC_NONE };
static const PadSpec pad_spec = { { IR_PAD1, IR_PAD2 }, 11, padbtn_names, padbtn_def };

// ---- video system: picture_set_system ONLY (no C64_VIDEOFORMAT write: sys_clk stays PAL, HDMI 60 Hz is a true 59.8 Hz) and VMODE b0 = the idle raster's 60 Hz / av_v60 (its own register:
// a reg_bind register would be rewritten at the next settings commit). 0 PAL 50, 1 NTSC 60, 2 PAL-60.
static const ArgSpec vsys_arg[] = { ARG_INT("value", 0, 2) };
static int op_set_vsys(CoreCtx *c, const OpArgs &a, OpOut &)
{
    const int v = a.i(0);
    picture_set_system(c, v == 1 ? VID_SYS_NTSC60 : v == 2 ? VID_SYS_PAL60 : VID_SYS_PAL50);
    c->io->wr(IR_VMODE, v != 0 ? 1 : 0);
    return OPE_OK;
}

// ---- DIP switches: the settings keep a source and four nibbles; the two bytes are written into the core at every release (the machine is held then)
static const ArgSpec dipsrc_arg[] = { ARG_INT("value", 0, 1) };
static const ArgSpec nib_arg[] = { ARG_INT("value", 0, 15) };
static int op_set_dipsrc(CoreCtx *c, const OpArgs &a, OpOut &)
{
    ir_state(c)->dip_mode = a.i(0);
    return OPE_OK;
}
static int set_nib(CoreCtx *c, int k, const OpArgs &a)
{
    ir_state(c)->nib[k] = (uint8_t)a.i(0);
    return OPE_OK;
}
static int op_dip_a_hi(CoreCtx *c, const OpArgs &a, OpOut &) { return set_nib(c, 0, a); }
static int op_dip_a_lo(CoreCtx *c, const OpArgs &a, OpOut &) { return set_nib(c, 1, a); }
static int op_dip_b_hi(CoreCtx *c, const OpArgs &a, OpOut &) { return set_nib(c, 2, a); }
static int op_dip_b_lo(CoreCtx *c, const OpArgs &a, OpOut &) { return set_nib(c, 3, a); }

static void dip_bytes(IrState *st, uint8_t out[2])
{
    for (int i = 0; i < 2; i++) {
        out[i] = st->dip_mode ? (uint8_t)(st->nib[2 * i] << 4 | st->nib[2 * i + 1]) : st->dip_game[i];
    }
}

// ---- control ---------------------------------------------------------------------------------------------------------------
static int ir_init(CoreCtx *c, char *, int)
{
    c->io->wr(IR_CTRL, IR_CTRL_RESET_HOLD);
    c->io->mode_reset(true);
    return 0;
}

// the machine stays held. release_core (boot.cc) does not pass the answer on: the start of a game takes it from release_why, every other release puts it up as the notice.
static int release_failed(CoreCtx *c, char *msg, int msglen, const char *why)
{
    IrState *st = ir_state(c);
    if (why) {
        snprintf(msg, msglen, "%s", why);
    }
    snprintf(st->release_why, sizeof(st->release_why), "%s. The machine stays held.", msg);
    printf("[irem72] release: %s\n", st->release_why);
    c->io->wr(IR_CTRL, IR_CTRL_RESET_HOLD);
    if (!st->starting) {
        snprintf(c->notice, sizeof(c->notice), "%s", st->release_why);
        c->notice_pending = true;
    }
    return 1;
}

static bool wait_status(CoreCtx *c, uint8_t mask, uint32_t ms)
{
    const uint32_t t0 = c->io->now_ms();
    while (!(c->io->rd(IR_STATUS) & mask)) {
        if (c->io->now_ms() - t0 > ms) {
            return false;
        }
        c->io->delay_ms(1);
    }
    return true;
}

// The last things before the machine runs: the PLL is up, the DIP bytes in, the hold off; the DDR2 bridge then sweeps its caches and the machine starts.
static int ir_release(CoreCtx *c, char *msg, int msglen)
{
    IrState *st = ir_state(c);
    CoreIo *io = c->io;
    st->release_why[0] = 0;
    if (!st->loaded) {
        return release_failed(c, msg, msglen, "M72: no game loaded");
    }
    if (!wait_status(c, IR_STATUS_PLL_LOCKED, 200)) {
        return release_failed(c, msg, msglen, "M72 FATAL: the 32 / 96 MHz clocks of the core are not locked");
    }
    // The bridge's mem_ready comes up only after the reset is released (irem_core: rst = host reset | CTRL b0): release first, then wait (the CPS-1 port's first board run deadlocked the other way round).
    uint8_t dip[2];
    dip_bytes(st, dip);
    io->wr(IR_DIP_A, dip[0]);
    io->wr(IR_DIP_B, dip[1]);
    io->wr(IR_CTRL, 0);
    io->mode_reset(false);
    if (!wait_status(c, IR_STATUS_MEM_READY, 500)) {
        char buf[96];
        snprintf(buf, sizeof(buf), "M72 FATAL: the DDR2 bridge of the core is not ready (status %02X)", (unsigned)io->rd(IR_STATUS));
        return release_failed(c, msg, msglen, buf);
    }
    if (!wait_status(c, IR_STATUS_RUNNING, 500)) {
        char buf[96];
        snprintf(buf, sizeof(buf), "M72 FATAL: the machine did not leave reset (status %02X)", (unsigned)io->rd(IR_STATUS));
        return release_failed(c, msg, msglen, buf);
    }
    printf("[irem72] released: DIP %02X %02X (%s)\n", dip[0], dip[1], st->dip_mode ? "manual" : st->dip_known ? "the game's defaults" : "all off, the game is not in the table");
    return 0;
}

// ---- games -------------------------------------------------------------------------------------------------------------------
static const char *base_name(const char *path, char *buf, int buflen, bool strip_ext)
{
    const char *s = strrchr(path, '/');
    s = s ? s + 1 : path;
    snprintf(buf, buflen, "%s", s);
    if (strip_ext) {
        char *dot = strrchr(buf, '.');
        if (dot) {
            *dot = 0;
        }
    }
    return buf;
}

// One .rom: hold, load (regions into the DDR2 and the block RAM, read back), plan into the core, then the shared tail (settings, reset wait, release). 0 or the reason in msg.
static int run_file(CoreCtx *c, const char *path, char *msg, int msglen)
{
    MediaLoading loading(c);
    IrState *st = ir_state(c);
    IrPlan plan;
    uint32_t ms = 0;
    ir_init(c, msg, msglen);                                         // from here on the old game is gone
    c->program_loaded = false;
    st->loaded = false;
    st->path[0] = 0;
    c->io->delay_ms(2);
    if (ir_load(c, path, &plan, msg, msglen, &ms) || ir_write_plan(c->io, plan, msg, msglen)) {
        mount_notify(c, 0);                                          // the slot is empty
        return 1;
    }
    base_name(path, st->name, sizeof(st->name), true);
    snprintf(st->path, sizeof(st->path), "%s", path);
    st->plan = plan;
    st->dip_known = ir_dip_lookup(st->name, st->dip_game);
    st->loaded = true;
    c->program_loaded = true;
    printf("[irem72] %s: board %02X (%s) in %u ms; DIP defaults %s (%02X %02X)\n", st->name, (unsigned)plan.board_cfg, (plan.board_cfg & IR_CFG_M84) ? "M84" : "M72", (unsigned)ms,
           st->dip_known ? "from the table" : "unknown: all off", st->dip_game[0], st->dip_game[1]);
    st->starting = true;
    st->release_why[0] = 0;
    int rc = boot_finish(c, msg, msglen);
    st->starting = false;
    if (!rc && st->release_why[0]) {
        snprintf(msg, msglen, "%s", st->release_why);
        return 1;
    }
    if (!rc && !st->dip_known && !st->dip_mode) {
        snprintf(msg, msglen, "%s: not in the table of DIP defaults, all switches are off (set DIP source = Manual)", st->name);
    }
    return rc;
}

static int op_run(CoreCtx *c, const OpArgs &a, OpOut &o) { return run_file(c, a.s(0), o.msg, o.msglen) ? OPE_FAILED : OPE_OK; }
static const ArgSpec run_args[] = { ARG_PATH("path") };

static int op_reload(CoreCtx *c, const OpArgs &, OpOut &o)
{
    IrState *st = ir_state(c);
    if (!st->path[0]) {
        snprintf(o.msg, o.msglen, "No game loaded: choose a .rom file in Library (F3)");
        return OPE_FAILED;
    }
    char path[FS_PATH_MAX];
    snprintf(path, sizeof(path), "%s", st->path);
    return run_file(c, path, o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}

// S13: registers, the probe words, the DDR2 regions and the newest frame into one file on the stick (irem72dump.cc; the machine is not touched)
static int op_debug_dump(CoreCtx *c, const OpArgs &, OpOut &o)
{
    IrState *st = ir_state(c);
    IrDumpInfo in = { st->loaded, st->dip_known, { 0, 0 }, (uint8_t)st->dip_mode, st->name, st->path, st->release_why, &st->plan };
    dip_bytes(st, in.dip);
    char path[64];
    uint32_t bytes = 0;
    if (ir_dump(c, in, path, sizeof(path), &bytes, o.msg, o.msglen)) {
        return OPE_FAILED;
    }
    snprintf(o.msg, o.msglen, "Debug dump written: %s (%u KB)", path, (unsigned)(bytes >> 10));
    return OPE_OK;
}

static const char *game_name(CoreCtx *c)
{
    IrState *st = ir_state(c);
    return st->loaded ? st->name : 0;
}

// the game slot for the stored mounts: the .rom file's path; emptying it holds the machine and leaves it with no program
static const char *const slot_names[] = { "Game" };
static const char *slot_spec(CoreCtx *c, int)
{
    IrState *st = ir_state(c);
    return st->loaded && st->path[0] ? st->path : 0;
}
static int slot_mount(CoreCtx *c, int, const char *spec, char *msg, int msglen)
{
    return run_file(c, spec, msg, msglen);
}
static int slot_eject(CoreCtx *c, int, char *msg, int msglen)
{
    IrState *st = ir_state(c);
    ir_init(c, msg, msglen);
    c->program_loaded = false;
    st->loaded = false;
    st->path[0] = 0;
    mount_notify(c, 0);
    return 0;
}
static const MountSlots mount_slots = { 1, slot_names, slot_spec, slot_mount, slot_eject };

// ---- menu --------------------------------------------------------------------------------------------------------------------
static const OpBind run_bind[] = { B_FILE("path") };

static const Task tasks[] = {      // Reset and Restart Core are the base's (SDK 0.9.0, T366); their number stands in irem72_desc below
    { "Reload the game",   "irem.reload",        0, 0, true },
    { "Save debug dump",   "irem.debug_dump",    0, 0, false },
    { "Map buttons, pad 1", "menu.pad_map_1",    0, 0, false, 0, 0, false, 0, "input" },
    { "Map buttons, pad 2", "menu.pad_map_2",    0, 0, false, 0, 0, false, 0, "input" },
};
static const FileAction rom_actions[] = { { "Run", "irem.run", run_bind, 1, true } };
static const FileType filetypes[] = { { ".rom", rom_actions, 1 } };
static const MediaSlot media[] = { { "Game", "irem.game.image", 0, 0, 0, 0, ".rom", "Run", 0, "Reload the game" } };

static const MemMap ir_mem = { 0, 0, false, "The M72's RAMs are block RAMs inside the core; no window of the application reaches them" };

static void ir_register(OpRegistry &r)
{
    r.contributor("irem");
    MEM_OPS(r, ir_mem, 0xFFFFFF);
    r.add_op("irem.set_vsys", vsys_arg, 1, op_set_vsys);
    r.add_op("irem.set_dipsrc", dipsrc_arg, 1, op_set_dipsrc);
    r.add_op("irem.dip_a_hi", nib_arg, 1, op_dip_a_hi);
    r.add_op("irem.dip_a_lo", nib_arg, 1, op_dip_a_lo);
    r.add_op("irem.dip_b_hi", nib_arg, 1, op_dip_b_hi);
    r.add_op("irem.dip_b_lo", nib_arg, 1, op_dip_b_lo);
    r.add_op("irem.run", run_args, 1, op_run);
    r.add_op("irem.reload", 0, 0, op_reload);
    r.add_op("irem.debug_dump", 0, 0, op_debug_dump);
    r.add_state("irem.game.image", game_name);
}

static const char *const caps[] = { "cartridge", "pad" };

extern const CoreDesc irem72_desc;
const CoreDesc irem72_desc = {
    { 'I', 'R', '7', '2' },
    "Irem M72/M84",
    "Irem M72/M84",
    "M72",
    "irem72",
    "M72 Settings",
    1,
    0, 0,
    settings, 14,
    tasks, 4,
    filetypes, 1,
    media, 1,
    // 384 x 256 at scale 3 is 1152 x 768, centred on 1920 x 1080; four frame buffers 1 MB apart at the DDR2 window's 13 MB
    { 384, 256, 3, 384, 156, IR_DDR_BASE + IR_W_FB, IR_FB_STRIDE_B, 4, IR_FB_LATEST, IR_FRAME_SEQ, IR_FB_BASE, IR_FB_STRIDE },
    { IR_STATUS, IR_STATUS_HELD, 200 },
    ir_init, ir_release, 0, 20,
    "pad.poll", 16, false,
    "Choose a .rom file in Library (F3)", ".rom",
    ir_register,
    caps, 2,
    false,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,     // id_shared ... own_volume
    &pad_spec,
    0, false,                                  // live_ms, menu_first
    0, 0,                                      // media_flush, media_pending: the game has no save
    &mount_slots,
    &hk_console,
    0, true, 0,                                // alt_video, no_tone, rom_key
    "Video system,DIP source",                 // machine_info
};
