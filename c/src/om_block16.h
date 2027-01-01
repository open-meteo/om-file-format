// Private helpers for a complete block of 128 16-bit integers. All other
// sizes use the existing encoder. These routines do not change the format.
#ifndef OM_BLOCK16_H
#define OM_BLOCK16_H

#include <stdint.h>
#include "conf.h"

// above[i] counts values that need more than i bits. For a block of 128,
// every additional low bit costs 16 bytes. The fixed exception bitmap costs
// 16 bytes. Variable-length exceptions grow after another 7 and 15 bits.
// Keep the original iteration order, strict ties and constant-value marker.
static inline unsigned om_select_width128(const unsigned above[32], unsigned width, unsigned *extra) {
    unsigned best = 16 * width + 1;
    unsigned choice = width;
    unsigned mode = 0;
    for (unsigned b = width; b > 0;) {
        --b;
        const unsigned n = above[b];
        const unsigned fixed = 16 * b + 18 + (n * (width - b) + 7) / 8;
        const unsigned variable = 16 * b + 2 + 2 * n + above[b + 7] + 2 * above[b + 15];
        if (fixed < best) {
            best = fixed;
            choice = b;
            mode = width - b;
        }
        if (variable < best) {
            best = variable;
            choice = b;
            mode = 17; // USIZE + 1 selects variable-byte exceptions.
        }
    }
    *extra = mode;
    return choice;
}


static inline unsigned om_width128(const uint16_t *src, unsigned *extra) {
    // Four independent histograms avoid repeated increments of a single bin.
    unsigned counts[4][17] = {{0}};
    unsigned above[32] = {0};
    uint16_t any = 0, all = UINT16_MAX;
    for (unsigned i = 0; i < 128; i += 4) {
        for (unsigned j = 0; j < 4; ++j) {
            const uint16_t v = src[i + j];
            ++counts[j][bsr16(v)];
            any |= v;
            all &= v;
        }
    }
    const unsigned width = bsr16(any);
    if (any == all) {
        *extra = any ? 18 : 0; // USIZE + 2 denotes a nonzero constant.
        return width;
    }
    unsigned total = 0;
    for (unsigned i = width; i; --i) {
        total += counts[0][i] + counts[1][i] + counts[2][i] + counts[3][i];
        above[i - 1] = total;
    }
    return om_select_width128(above, width, extra);
}

// Caller handles overlapping input and output using the original code.
static inline uint16_t om_zig128(const uint16_t *__restrict src, uint16_t *__restrict out, uint16_t previous) {
    unsigned any = 0;
    for (unsigned i = 0; i < 128; ++i) {
        const uint16_t delta = (uint16_t)(src[i] - (i ? src[i - 1] : previous));
        const uint16_t zig = (uint16_t)((delta << 1) ^ -(delta >> 15));
        out[i] = zig;
        any |= zig;
    }
    return (uint16_t)any;
}

#endif
