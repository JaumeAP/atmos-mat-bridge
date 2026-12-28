// Copyright © 2026 Jaume Puig. Licensed under the GNU General Public License v3.0; see LICENSE.
#include "formats.h"

#include <string.h>

enum { L, R, C, LFE, LS, RS, LB, RB, LW, RW, TFL, TFR, TSL, TSR, TBL, TBR };

#define M3 0.70710678f  // -3 dB

// Positions: ETSI TS 103 420, the speaker positions of the bed channels. Fold gains: a choice of this program.
static const thb_speaker kSpeakers[] = {
    //         name   x   y          z    FL   FR   FC LFE SL   SR
    [L]   = {"L",    -1,  1,         0,  {1,   0,   0, 0,  0,   0}},
    [R]   = {"R",     1,  1,         0,  {0,   1,   0, 0,  0,   0}},
    [C]   = {"C",     0,  1,         0,  {0,   0,   1, 0,  0,   0}},
    [LFE] = {"LFE",  -1,  1,        -1,  {0,   0,   0, 1,  0,   0}},
    [LS]  = {"Ls",   -1,  0,         0,  {0,   0,   0, 0,  1,   0}},
    [RS]  = {"Rs",    1,  0,         0,  {0,   0,   0, 0,  0,   1}},
    [LB]  = {"Lb",   -1, -1,         0,  {0,   0,   0, 0,  M3,  0}},
    [RB]  = {"Rb",    1, -1,         0,  {0,   0,   0, 0,  0,   M3}},
    [LW]  = {"Lw",   -1,  0.677419f, 0,  {M3,  0,   0, 0,  0,   0}},
    [RW]  = {"Rw",    1,  0.677419f, 0,  {0,   M3,  0, 0,  0,   0}},
    [TFL] = {"Tfl",  -1,  1,         1,  {M3,  0,   0, 0,  0,   0}},
    [TFR] = {"Tfr",   1,  1,         1,  {0,   M3,  0, 0,  0,   0}},
    [TSL] = {"Tsl",  -1,  0,         1,  {0.5f, 0,  0, 0,  0.5f, 0}},
    [TSR] = {"Tsr",   1,  0,         1,  {0,  0.5f, 0, 0,  0,  0.5f}},
    [TBL] = {"Tbl",  -1, -1,         1,  {0,   0,   0, 0,  M3,  0}},
    [TBR] = {"Tbr",   1, -1,         1,  {0,   0,   0, 0,  0,   M3}},
};

// Every format starts with L R C LFE Ls Rs, so stereo and 5.1 programs land on the right speakers in all of them.
static const thb_format kFormats[] = {
    {"5.1.2", 8,  {L, R, C, LFE, LS, RS, TSL, TSR}},
    {"7.1.2", 10, {L, R, C, LFE, LS, RS, LB, RB, TSL, TSR}},
    {"9.1",   10, {L, R, C, LFE, LS, RS, LB, RB, LW, RW}},
    {"7.1.4", 12, {L, R, C, LFE, LS, RS, LB, RB, TFL, TFR, TBL, TBR}},
    {"9.1.6", 16, {L, R, C, LFE, LS, RS, LB, RB, LW, RW, TFL, TFR, TSL, TSR, TBL, TBR}},
};

const thb_format *THB_NULLABLE thb_format_at(int index) {
    int count = (int)(sizeof kFormats / sizeof kFormats[0]);
    return index >= 0 && index < count ? &kFormats[index] : NULL;
}

const thb_format *THB_NULLABLE thb_format_named(const char *name) {
    const thb_format *f;
    for (int i = 0; (f = thb_format_at(i)); i++) if (strcmp(f->name, name) == 0) return f;
    return NULL;
}

const thb_speaker *thb_format_speaker(const thb_format *f, int channel) { return &kSpeakers[f->speakers[channel]]; }

void thb_format_fold(const thb_format *f, const int *map, const float *src, int stride, float *dst, int frames) {
    memset(dst, 0, (size_t)frames * THB_FOLD_CHANNELS * sizeof(float));
    for (int c = 0; c < f->channels; c++) {
        const float *gains = thb_format_speaker(f, c)->fold;
        for (int o = 0; o < THB_FOLD_CHANNELS; o++) {
            const float g = gains[o];
            if (g == 0) continue;
            for (int i = 0; i < frames; i++) dst[i * THB_FOLD_CHANNELS + o] += g * src[i * stride + map[c]];
        }
    }
}

// Clamps like the Swift max(-1, min(1, v)) it replaces: NaN comes out as 1.
static float clamp1(float v) { return v < -1 ? -1 : (v < 1 ? v : 1); }

void thb_fold_stereo(const float *fold, float *dst, int frames) {
    for (int i = 0; i < frames; i++) {
        const float *f = fold + i * THB_FOLD_CHANNELS;
        const float c = f[2] * M3;
        dst[2 * i] = clamp1(f[0] + c + f[4] * M3);
        dst[2 * i + 1] = clamp1(f[1] + c + f[5] * M3);
    }
}
