// Copyright © 2026 Jaume Puig. Licensed under the GNU General Public License v3.0; see LICENSE.
//
// The render formats the bridge takes, with the fixed position of every speaker. Portable C: no Apple headers.
#ifndef THB_FORMATS_H
#define THB_FORMATS_H

#define THB_SOURCE_CHANNELS 16  // the virtual device's channels: enough for the widest format, 9.1.6
#define THB_FOLD_CHANNELS 6     // FL FR FC LFE SL SR

// Clang imports the pointers as non-optional unless annotated (the block below), and the lookups as optional. Other
// compilers ignore the annotations.
#if defined(__clang__)
#define THB_NULLABLE _Nullable
#define THB_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define THB_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#else
#define THB_NULLABLE
#define THB_ASSUME_NONNULL_BEGIN
#define THB_ASSUME_NONNULL_END
#endif

THB_ASSUME_NONNULL_BEGIN

typedef struct {
    const char *name;
    // Position in the room, as in ETSI TS 103 420: x -1 left ... 1 right, y -1 back ... 1 front, z -1 floor ... 1 ceiling.
    float x, y, z;
    float fold[THB_FOLD_CHANNELS];  // gain into each channel of the 5.1 fold-down
} thb_speaker;

typedef struct {
    const char *name;  // "7.1.4"
    int channels;
    int speakers[THB_SOURCE_CHANNELS];  // see thb_format_speaker
} thb_format;

// The formats in a fixed order; NULL past the last one.
const thb_format *THB_NULLABLE thb_format_at(int index);
// NULL if `name` is not one of them.
const thb_format *THB_NULLABLE thb_format_named(const char *name);
// The speaker that channel `channel` (0-based, below f->channels) of the format feeds.
const thb_speaker *thb_format_speaker(const thb_format *f, int channel);

// Folds `frames` interleaved frames of `stride` channels down to interleaved 5.1. `map[c]` is the source channel that
// holds channel c of the format. L R C LFE Ls Rs go through unchanged, bit for bit, when the other channels are silent.
// The sum can exceed full scale; the caller clamps. Real-time safe.
void thb_format_fold(const thb_format *f, const int *map, const float *src, int stride, float *dst, int frames);
// The 5.1 fold (THB_FOLD_CHANNELS interleaved, as thb_format_fold writes it) down to interleaved stereo:
// L + C * M3 + Ls * M3 and R + C * M3 + Rs * M3, M3 = -3 dB, each clamped to [-1, 1]. Real-time safe.
void thb_fold_stereo(const float *fold, float *dst, int frames);

THB_ASSUME_NONNULL_END

#endif
