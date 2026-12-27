// Copyright © 2026 Jaume Puig. Licensed under the GNU General Public License v3.0; see LICENSE.
//
// Tests of formats.c. Runs on any system: scripts/test.sh
#include "formats.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

static int checks, failures;
#define CHECK(ok, ...) do { checks++; if (!(ok)) { failures++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); puts(""); } } while (0)

// The channel order of each format, and the positions of ETSI TS 103 420, written out here independently of formats.c.
static const struct { const char *name; int channels; const char *order; } kFormats[] = {
    {"5.1.2", 8,  "L R C LFE Ls Rs Tsl Tsr"},
    {"7.1.2", 10, "L R C LFE Ls Rs Lb Rb Tsl Tsr"},
    {"9.1",   10, "L R C LFE Ls Rs Lb Rb Lw Rw"},
    {"7.1.4", 12, "L R C LFE Ls Rs Lb Rb Tfl Tfr Tbl Tbr"},
    {"9.1.6", 16, "L R C LFE Ls Rs Lb Rb Lw Rw Tfl Tfr Tsl Tsr Tbl Tbr"},
};
static const struct { const char *name; double x, y, z; } kPositions[] = {
    {"L", -1, 1, 0}, {"R", 1, 1, 0}, {"C", 0, 1, 0}, {"LFE", -1, 1, -1}, {"Ls", -1, 0, 0}, {"Rs", 1, 0, 0},
    {"Lb", -1, -1, 0}, {"Rb", 1, -1, 0}, {"Lw", -1, 0.677419, 0}, {"Rw", 1, 0.677419, 0},
    {"Tfl", -1, 1, 1}, {"Tfr", 1, 1, 1}, {"Tsl", -1, 0, 1}, {"Tsr", 1, 0, 1}, {"Tbl", -1, -1, 1}, {"Tbr", 1, -1, 1},
};
#define COUNT(a) ((int)(sizeof(a) / sizeof((a)[0])))

static void test_formats(void) {
    for (int i = 0; i < COUNT(kFormats); i++) {
        const thb_format *f = thb_format_named(kFormats[i].name);
        CHECK(f && f == thb_format_at(i), "%s not found", kFormats[i].name);
        if (!f) continue;
        CHECK(f->channels == kFormats[i].channels, "%s has %d channels", f->name, f->channels);
        char order[256] = "";
        for (int c = 0; c < f->channels; c++) {
            const thb_speaker *s = thb_format_speaker(f, c);
            if (c) strcat(order, " ");
            strcat(order, s->name);
            int known = 0;
            for (int p = 0; p < COUNT(kPositions); p++) {
                if (strcmp(kPositions[p].name, s->name) != 0) continue;
                known = 1;
                CHECK(fabs(s->x - kPositions[p].x) < 1e-6 && fabs(s->y - kPositions[p].y) < 1e-6 && fabs(s->z - kPositions[p].z) < 1e-6,
                      "%s is at %g %g %g", s->name, s->x, s->y, s->z);
            }
            CHECK(known, "%s: unknown speaker %s", f->name, s->name);
        }
        CHECK(strcmp(order, kFormats[i].order) == 0, "%s is %s", f->name, order);
    }
    CHECK(thb_format_at(COUNT(kFormats)) == NULL && thb_format_at(-1) == NULL, "formats out of range");
    CHECK(thb_format_named("5.1") == NULL && thb_format_named("") == NULL, "unknown names accepted");
}

static const int kIdentity[THB_SOURCE_CHANNELS] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};

// 5.1 content must stay bit-exact in every format, with 16-channel frames as the driver writes them.
static void test_fold_keeps_51(void) {
    enum { N = 1000 };
    static float src[N * THB_SOURCE_CHANNELS], dst[N * THB_FOLD_CHANNELS];
    unsigned seed = 1;
    for (int i = 0; i < N; i++) for (int c = 0; c < 6; c++) {
        seed = seed * 1664525u + 1013904223u;
        src[i * THB_SOURCE_CHANNELS + c] = (float)((int)(seed >> 8) - (1 << 23)) / (1 << 23);  // 24-bit samples
    }
    const thb_format *f;
    for (int k = 0; (f = thb_format_at(k)); k++) {
        thb_format_fold(f, kIdentity, src, THB_SOURCE_CHANNELS, dst, N);
        int wrong = 0;
        for (int i = 0; i < N; i++) for (int c = 0; c < 6; c++) wrong += dst[i * 6 + c] != src[i * THB_SOURCE_CHANNELS + c];
        CHECK(wrong == 0, "%s changed %d samples of 5.1", f->name, wrong);
    }
}

// One channel at a time: every channel is heard, on its own side only, at the documented gain.
static void test_fold_gains(void) {
    const thb_format *f;
    for (int k = 0; (f = thb_format_at(k)); k++) for (int c = 0; c < f->channels; c++) {
        float src[2 * THB_SOURCE_CHANNELS] = {0}, dst[12];
        src[THB_SOURCE_CHANNELS + c] = 1;  // second frame
        thb_format_fold(f, kIdentity, src, THB_SOURCE_CHANNELS, dst, 2);
        const thb_speaker *s = thb_format_speaker(f, c);
        double power = 0, first = 0;
        for (int o = 0; o < 6; o++) { first += fabs(dst[o]); power += dst[6 + o] * dst[6 + o]; }
        CHECK(first == 0, "%s %s leaks into another frame", f->name, s->name);
        double want = c < 6 ? 1 : 0.5;
        CHECK(fabs(power - want) < 1e-6, "%s %s has power %g", f->name, s->name, power);
        if (s->x < 0 && c != 3) CHECK(dst[7] == 0 && dst[11] == 0, "%s %s on the right", f->name, s->name);
        if (s->x > 0) CHECK(dst[6] == 0 && dst[10] == 0, "%s %s on the left", f->name, s->name);
        if (c != 3) CHECK(dst[9] == 0, "%s %s in the LFE", f->name, s->name);
    }
}

static void test_fold_map(void) {
    const thb_format *f = thb_format_named("5.1.2");
    const int map[8] = {7, 6, 5, 4, 3, 2, 1, 0};
    float src[9] = {0, 0, 0.6f, 0.5f, 0.4f, 0.3f, 0.2f, 0.1f, NAN}, dst[6];  // channel 9 is not mapped: never read
    thb_format_fold(f, map, src, 9, dst, 1);
    for (int o = 0; o < 6; o++) CHECK(dst[o] == src[7 - o], "mapped channel %d is %g", o, dst[o]);
}

int main(void) {
    test_formats();
    test_fold_keeps_51();
    test_fold_gains();
    test_fold_map();
    printf("%d checks, %d failures\n", checks, failures);
    return failures != 0;
}
