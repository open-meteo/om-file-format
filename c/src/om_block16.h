// Private helpers for a complete block of 128 16-bit integers. All other
// sizes use the existing encoder. These routines do not change the format.
#ifndef OM_BLOCK16_H
#define OM_BLOCK16_H

#include <stdint.h>
#include "conf.h"

// Compile a separate function for supported hosts. The package CPU target stays unchanged.
#if defined(__linux__) && defined(__x86_64__) && defined(__clang__) && __clang_major__ >= 12 && !defined(OM_DISABLE_AVX512)
#define OM_BLOCK16_SIMD 1
#include <immintrin.h>

#define OM_BLOCK16_TARGET __attribute__((target("avx512f,avx512bw,avx512vl,popcnt")))
static inline int om_block16_vector(void) {
    return __builtin_cpu_supports("avx512f") && __builtin_cpu_supports("avx512bw")
        && __builtin_cpu_supports("avx512vl") && __builtin_cpu_supports("popcnt");
}
#else
#define OM_BLOCK16_SIMD 0
#endif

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

#if OM_BLOCK16_SIMD
OM_BLOCK16_TARGET
static inline unsigned om_width128_vector(const uint16_t *src, unsigned *extra) {
    const __m512i a = _mm512_loadu_si512(src);
    const __m512i b = _mm512_loadu_si512(src + 32);
    const __m512i c = _mm512_loadu_si512(src + 64);
    const __m512i d = _mm512_loadu_si512(src + 96);
    const __m512i first = _mm512_set1_epi16((short)src[0]);
    __m512i different = _mm512_or_si512(_mm512_xor_si512(a, b), _mm512_xor_si512(c, d));
    different = _mm512_or_si512(different, _mm512_xor_si512(a, c));
    different = _mm512_or_si512(different, _mm512_xor_si512(a, first));
    if (!_mm512_test_epi16_mask(different, different)) {
        *extra = src[0] ? 18 : 0;
        return bsr16(src[0]);
    }
    unsigned above[32] = {0};
    unsigned i = 0;
    for (; i < 16; ++i) {
        const __m512i cutoff = _mm512_set1_epi16((short)((1u << i) - 1));
        const unsigned n = __builtin_popcount(_mm512_cmpgt_epu16_mask(a, cutoff))
                         + __builtin_popcount(_mm512_cmpgt_epu16_mask(b, cutoff))
                         + __builtin_popcount(_mm512_cmpgt_epu16_mask(c, cutoff))
                         + __builtin_popcount(_mm512_cmpgt_epu16_mask(d, cutoff));
        if (n == 0) break;
        above[i] = n;
    }
    return om_select_width128(above, i, extra);
}

OM_BLOCK16_TARGET
static inline uint16_t om_zig128_vector(const uint16_t *src, uint16_t *out, uint16_t previous) {
    // All but the first vector can load the previous word from src.
    const __m512i index = _mm512_set_epi16(30,29,28,27,26,25,24,23,22,21,20,19,18,17,16,15,
                                         14,13,12,11,10,9,8,7,6,5,4,3,2,1,0,0);
    __m512i any = _mm512_setzero_si512();
    for (unsigned i = 0; i < 128; i += 32) {
        const __m512i value = _mm512_loadu_si512(src + i);
        const __m512i prev = i ? _mm512_loadu_si512(src + i - 1)
            : _mm512_mask_set1_epi16(_mm512_permutexvar_epi16(index, value), 1, (short)previous);
        const __m512i delta = _mm512_sub_epi16(value, prev);
        const __m512i zig = _mm512_xor_si512(_mm512_add_epi16(delta, delta), _mm512_srai_epi16(delta, 15));
        _mm512_storeu_si512(out + i, zig);
        any = _mm512_or_si512(any, zig);
    }
    const unsigned fold = (unsigned)_mm512_reduce_or_epi32(any);
    return (uint16_t)(fold | (fold >> 16));
}

#endif

static inline unsigned om_width128(const uint16_t *src, unsigned *extra) {
#if OM_BLOCK16_SIMD
    if (om_block16_vector()) return om_width128_vector(src, extra);
#endif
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
#if OM_BLOCK16_SIMD
    if (om_block16_vector()) return om_zig128_vector(src, out, previous);
#endif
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
