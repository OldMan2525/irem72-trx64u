// Default DIP switch bytes of the Irem M72/M84 sets, keyed by the MAME set name (the .rom file's name without the extension) or by the MRA's game name.
// Source: the <switches default="A,B"> attribute of the MRA files of MiSTer-devel/Arcade-IremM72_MiSTer (releases/*.mra, commit e54dee5): only that attribute and the set / game names, no ROM data.
// MRA convention: A = the first byte (dipsw[7:0]), B = the second; a 1 is a switch that is on (irem_regs gives the machine ~{B, A}). A name that is not here gets 00 00.
#ifndef IREM72_DIP_H
#define IREM72_DIP_H
#include <stdint.h>

struct IrDip {
    const char *set;                 // MAME set name
    const char *title;               // the MRA's name (what a .rom is named after when it is not the set name)
    uint8_t a, b;
};

static const IrDip ir_dips[] = {
    { "airduelm72", "Air Duel (World, M72 hardware)", 0x00, 0x00 },
    { "airdueljm72", "Air Duel (Japan, M72 hardware)", 0x00, 0x00 },
    { "dbreedjm72", "Dragon Breed (Japan, M72 hardware)", 0x00, 0x02 },
    { "dkgensanm72", "Daiku no Gensan (Japan, M72 hardware)", 0x00, 0x06 },
    { "dkgensan", "Daiku no Gensan (Japan, M84 hardware)", 0x00, 0x06 },
    { "gallopm72", "Gallop - Armed Police Unit (Japan, M72 hardware)", 0x00, 0x06 },
    { "hharryu", "Hammerin' Harry (US, M84 hardware)", 0x00, 0x06 },
    { "imgfight", "Image Fight (World)", 0x00, 0x02 },
    { "imgfightj", "Image Fight (Japan)", 0x00, 0x02 },
    { "lohtj", "Legend of Hero Tonma (Japan)", 0x00, 0x02 },
    { "mrheli", "Mr. HELI no Daibouken (Japan)", 0x00, 0x02 },
    { "nspiritj", "Ninja Spirit (Japan)", 0x00, 0x02 },
    { "rtype", "R-Type (World)", 0x0C, 0x0A },
    { "rtypejp", "R-Type (Japan prototype)", 0x0C, 0x0A },
    { "rtypej", "R-Type (Japan)", 0x0C, 0x0A },
    { "rtypeu", "R-Type (US)", 0x0C, 0x0A },
    { "rtypeb", "R-Type (World bootleg)", 0x0C, 0x0A },
    { "rtype2", "R-Type II (World)", 0x00, 0x00 },
    { "rtype2j", "R-Type II (Japan)", 0x00, 0x00 },
    { "rtype2jc", "R-Type II (Japan, revision C)", 0x00, 0x00 },
    { "rtype2inv", "R-Type II (Inv) (World)", 0x00, 0x00 },
    { "xmultiplm72", "X Multiply (Japan, M72 hardware)", 0x00, 0x02 },
    { "xmultiplm72inv", "X Multiply (Inv) (Japan, M72 hardware)", 0x00, 0x02 },
};
#define IR_NDIPS ((int)(sizeof(ir_dips) / sizeof(ir_dips[0])))

#endif
