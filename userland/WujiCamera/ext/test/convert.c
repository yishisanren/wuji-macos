/* SPDX-License-Identifier: BSD-2-Clause-Patent
 * The conversion and the automatic exposure, on any machine. On arm64 this compares the NEON code byte for byte with the plain one.
 * usage: convert [RAW [TURN]]    RAW: 9,987,840 bytes from kern.wuji_cam_frame; writes RAW.ppm */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include "../WujiCameraPpm.h"
#include "../WujiCameraTune.h"

#define RAW ((size_t)WUJI_CAM_STRIDE * WUJI_CAM_HEIGHT)
#define STRIDE 1344u
#define BLACK 65u

static uint8_t *raw, y[2][STRIDE * 720], uv[2][STRIDE * 360];
static struct wuji_convert conv;

static double
now(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

/* Sensor values by cell: rgb(cell x, cell y, colour). */
static void
draw(uint32_t (*rgb)(uint32_t, uint32_t, int))
{
	for (uint32_t row = 0; row < WUJI_CAM_HEIGHT; row++)
		for (uint32_t g = 0; g < WUJI_CAM_WIDTH / 4; g++) {
			uint8_t *p = raw + (size_t)row * WUJI_CAM_STRIDE + 5 * g;
			p[4] = 0;
			for (uint32_t i = 0; i < 4; i++) {
				uint32_t v = rgb(2 * g + i / 2, row / 2, row % 2 ? (i % 2 ? 0 : 1) : (i % 2 ? 1 : 2));
				p[i] = (uint8_t)(v >> 2);
				p[4] |= (v & 3) << 2 * i;
			}
		}
}

static const uint8_t bars[8][3] = {{1, 1, 1}, {1, 1, 0}, {0, 1, 1}, {0, 1, 0}, {1, 0, 1}, {1, 0, 0}, {0, 0, 1}, {0, 0, 0}};
static uint32_t level;
/* Eight bars side by side in the picture: lying, 160 cells each from the first; standing, 122 pixels each of the 976, from row 2. */
static uint32_t of_bars(uint32_t x, uint32_t row, int c) { (void)row; return BLACK + (x < 1280 ? bars[x / 160][c] : 0) * level; }
static uint32_t of_tall_bars(uint32_t x, uint32_t row, int c) { (void)x; return BLACK + (row >= 2 && row < 1222 ? bars[(row - 2) * 8 / 1220][c] : 0) * level; }
static uint32_t of_level(uint32_t x, uint32_t row, int c) { (void)x, (void)row, (void)c; return level; }
static uint32_t of_noise(uint32_t x, uint32_t row, int c) { (void)x, (void)row, (void)c; return (uint32_t)rand() & 1023; }
/* The first corner of what is seen is bright, to see which way the picture is turned: 160 by 80 pixels lying, 160 (along a sensor row) by 80 standing. */
static uint32_t of_corner(uint32_t x, uint32_t row, int c) { (void)c; return x < 160 && row >= 252 && row < 332 ? 1023 : BLACK; }
static uint32_t of_tall_corner(uint32_t x, uint32_t row, int c) { (void)c; return x >= 246 && x < 446 && row >= 2 && row < 102 ? 1023 : BLACK; }

/* Both paths; they have to agree on every byte, and to leave the bytes beside the picture alone. */
static struct wuji_stats
both(uint32_t black, uint32_t turn)
{
	struct wuji_stats s[2];
	memset(y, 0xa5, sizeof(y));
	memset(uv, 0xa5, sizeof(uv));
	assert(wuji_convert_with(wuji_row_scalar, &conv, raw, black, turn, y[0], STRIDE, uv[0], STRIDE, &s[0]));
	assert(wuji_convert_with(wuji_row, &conv, raw, black, turn, y[1], STRIDE, uv[1], STRIDE, &s[1]));
	assert(!memcmp(y[0], y[1], sizeof(y[0])) && !memcmp(uv[0], uv[1], sizeof(uv[0])));
	assert(s[0].light == s[1].light && s[0].count == s[1].count && s[0].r == s[1].r && s[0].g == s[1].g && s[0].b == s[1].b && s[0].used == s[1].used);
	for (uint32_t row = 0; row < 720; row++)
		for (uint32_t x = 1280; x < STRIDE; x++) assert(y[0][row * STRIDE + x] == 0xa5 && uv[0][row / 2 * STRIDE + x] == 0xa5);
	return s[0];
}

static int worst;
static void
near(int have, double want)
{
	int off = abs(have - (int)floor(want + 0.5));
	if (off > worst) worst = off;
}

static void
test_bars(uint32_t turn)
{
	worst = 0;
	for (level = 60; level <= 900; level += 120) {
		draw(turn % 180 ? of_tall_bars : of_bars);
		both(BLACK, turn);
		for (uint32_t i = 0; i < 8; i++) {
			double e[3], x[3] = {(double)level * conv.white_r / 1024, level, (double)level * conv.white_b / 1024};
			for (int c = 0; c < 3; c++) {
				double v = bars[i][c] * fmin(x[c] / (1023 - BLACK), 1);
				e[c] = v < 0.018 ? 4.5 * v : 1.099 * pow(v, 0.45) - 0.099;
			}
			double l = 0.2126 * e[0] + 0.7152 * e[1] + 0.0722 * e[2];
			const uint32_t wide = turn % 180 ? 122 : 160;
			for (uint32_t row = 0; row < 720; row += 7)
				for (uint32_t at = i * wide + 4; at < (i + 1) * wide - 4; at += 9) {
					uint32_t to = turn == 0 ? at : turn == 180 ? 1279 - at : turn == 90 ? 152 + 975 - at : 152 + at;
					near(y[0][row * STRIDE + to], 16 + 219 * l);
					near(uv[0][row / 2 * STRIDE + to / 2 * 2], 128 + 224 * (e[2] - l) / 1.8556);
					near(uv[0][row / 2 * STRIDE + to / 2 * 2 + 1], 128 + 224 * (e[0] - l) / 1.5748);
				}
		}
	}
	printf("bars, turn %u: largest error %d of 255 against the BT.709 formula\n", turn, worst);
	assert(worst <= 2);
}

static void
all_of(int luma, bool upright)
{
	for (uint32_t row = 0; row < 720; row++)
		for (uint32_t x = 0; x < 1280; x++) {
			const int want = upright && (x < 152 || x >= 1128) ? 16 : luma;
			assert(y[0][row * STRIDE + x] == want && uv[0][row / 2 * STRIDE + x] == 128);
		}
}
static void all(int luma) { all_of(luma, false); }

/* How the picture's light becomes numbers: signal = light * lines * gain, clipped, a frame's exposure being two or three frames late. */
static void
settle(const char *name, double light, uint32_t *lines, uint32_t *gain, int late, int wrong)
{
	struct wuji_cam_shared m = {.black = BLACK, .line_ns = 13333, .lines_min = 8, .lines_max = 2490, .gain_min = 1024, .gain_max = 16384};
	struct wuji_tune t = {0};
	uint32_t l[8], g[8], turns = 0, changes = 0, last = 0, done = 0;
	double before = 0, final = 0;
	for (int i = 0; i < 8; i++) l[i] = *lines, g[i] = *gain;
	for (uint32_t f = 1; f <= 180; f++) {
		double v = light * l[late] * g[late] / 1024, flicker = 1 + 0.01 * sin(f * 1.7);
		v = fmin(v * flicker, 1) * 64 * (1023 - BLACK);
		struct wuji_stats s = {.light = (uint64_t)(v * 1000), .count = 1000};
		if (fabs(v / (0.18 * 64 * (1023 - BLACK)) - 1) > 0.17) done = f;
		final = v / (64 * (1023 - BLACK));
		for (int i = 7; i > 0; i--) l[i] = l[i - 1], g[i] = g[i - 1];
		/* "wrong": the kernel names the exposure of a neighbouring frame */
		uint32_t tl, tg;
		const uint32_t nl = l[late + 1 + wrong], ng = g[late + 1 + wrong];
		if (wuji_tune_due(&t, nl, ng) && wuji_tune_exposure(&t, &s, &m, nl, ng, &tl, &tg)) {
			t.asked_lines = tl, t.asked_gain = tg;
			double step = (double)tl * tg / ((double)l[0] * g[0]) - 1;
			if (before * step < 0) turns++;
			before = step;
			l[0] = tl, g[0] = tg, changes++, last = f;
			double pulses = tl * 13333 / 10e6;
			assert(tl >= 8 && tl <= 2490 && tg >= 1024 && tg <= 16384);
			assert(pulses < 0.99 ? tg <= 1200 : fabs(pulses - floor(pulses + 0.5)) < 0.01);
		}
	}
	*lines = l[0], *gain = g[0];
	printf("%-28s late %d wrong %+d: right from frame %3u, last change %3u, %2u changes, %u turns, %4u lines gain %5.2f, light %.3f\n",
	    name, late, wrong, done + 1, last, changes, turns, *lines, *gain / 1024.0, final);
	assert(done < 60 && last <= 60 && turns <= 1);
}

static void
test_exposure(void)
{
	for (int late = 1; late <= 3; late++)
		for (int wrong = -1; wrong <= 1; wrong++) {
			uint32_t lines = 1500, gain = 1024;
			settle("start", 0.18 / 1500, &lines, &gain, late, wrong);
			settle("room to dark (1/20)", 0.18 / 1500 / 20, &lines, &gain, late, wrong);
			settle("dark to room", 0.18 / 1500, &lines, &gain, late, wrong);
			settle("room to sun (x120)", 0.18 / 1500 * 120, &lines, &gain, late, wrong);
			settle("sun to dark", 0.18 / 1500 / 20, &lines, &gain, late, wrong);
			settle("dark to sun", 0.18 / 1500 * 120, &lines, &gain, late, wrong);
		}
}

static void
test_white(void)
{
	struct wuji_tune t = {0};
	level = 300;
	int frames = 0, settled = 0;
	for (int lamp = 0; lamp < 2; lamp++) {
		/* a grey card in lamp light, then in daylight */
		const double r = lamp ? 0.55 : 0.95, b = lamp ? 0.7 : 0.35;
		for (frames = 0; frames < 25; frames++) {
			struct wuji_stats s = {.count = 1000, .used = 1000, .r = (uint64_t)(2e7 * r), .g = (uint64_t)2e7, .b = (uint64_t)(2e7 * b)};
			wuji_tune_white(&t, &s, &conv);
			if (fabs(conv.white_r * r / 1024 - 1) > 0.05 || fabs(conv.white_b * b / 1024 - 1) > 0.05) settled = frames + 1;
		}
		printf("white balance %s: r %.2f b %.2f, right after %d steps (%u frames each)\n", lamp ? "lamp to day" : "start in lamp light", conv.white_r / 1024.0,
		    conv.white_b / 1024.0, settled + 1, WUJI_TUNE_EVERY);
		assert(t.white_steady && settled < 20);
	}
	struct wuji_stats dark = {.count = 1000, .used = 10, .r = 1, .g = 5, .b = 1};
	uint32_t r = conv.white_r;
	wuji_tune_white(&t, &dark, &conv);
	assert(conv.white_r == r);
}

static void
speed(const char *name, uint32_t turn, void (*row)(const uint8_t *, const uint8_t *, uint32_t, bool, struct wuji_line *))
{
	double best = 1e9, total = 0;
	for (int i = 0; i < 60; i++) {
		double t = now();
		wuji_convert_with(row, &conv, raw, BLACK, turn, y[0], STRIDE, uv[0], STRIDE, NULL);
		t = now() - t;
		total += t;
		if (t < best) best = t;
	}
	printf("%s, turn %u: %.2f ms a frame, best %.2f\n", name, turn, total / 60, best);
}

int
main(int argc, char **argv)
{
	/* The frame between two pages nobody may touch: a read outside of it ends the test. */
	const size_t page = (size_t)sysconf(_SC_PAGESIZE), size = (RAW + page - 1) / page * page;
	uint8_t *all_of_it = mmap(NULL, size + 2 * page, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
	assert(all_of_it != MAP_FAILED && !mprotect(all_of_it + page, size, PROT_READ | PROT_WRITE));
	raw = all_of_it + page + size - RAW;
	wuji_convert_init(&conv);

	if (argc > 1) {
		const uint32_t turn = argc > 2 ? (uint32_t)atoi(argv[2]) : 180;
		FILE *f = fopen(argv[1], "rb");
		if (!f || fread(raw, 1, RAW, f) != RAW) return fprintf(stderr, "%s: not a whole frame\n", argv[1]), 1;
		fclose(f);
		struct wuji_tune t = {0};
		struct wuji_stats s = both(BLACK, turn);
		wuji_tune_white(&t, &s, &conv);
		both(BLACK, turn);
		char name[1024];
		snprintf(name, sizeof(name), "%s.ppm", argv[1]);
		if (!wuji_write_ppm(name, y[0], STRIDE, uv[0], STRIDE)) return perror(name), 1;
		printf("%s: mean light %.3f, white r %.2f b %.2f\n", name, (double)s.light / s.count / (64 * (1023 - BLACK)), conv.white_r / 1024.0, conv.white_b / 1024.0);
		return 0;
	}

	for (uint32_t turn = 0; turn < 360; turn += 90) test_bars(turn);
	const uint32_t blacks[] = {0, BLACK, 512};
	for (int i = 0; i < 3; i++) {
		level = 0, draw(of_level), both(blacks[i], 0), all(16);
		level = blacks[i], draw(of_level), both(blacks[i], 180), all(16);
		level = 1023, draw(of_level);
		struct wuji_stats s = both(blacks[i], 180);
		all(235);
		assert(s.count == 90 * 160 && s.used == 0 && s.light / s.count == 64 * (1023 - blacks[i]));
		s = both(blacks[i], 270), all_of(235, true);
		assert(s.count == 122 * 90 && s.used == 0 && s.light / s.count == 64 * (1023 - blacks[i]));
		both(blacks[i], 90), all_of(235, true);
	}
	puts("all black is 16/128/128, all white 235/128/128, at black levels 0, 65, 512");

	draw(of_corner);
	both(BLACK, 0);
	assert(y[0][0] == 235 && y[0][79 * STRIDE + 159] == 235 && y[0][82 * STRIDE] == 16 && y[0][162] == 16 && y[0][719 * STRIDE + 1279] == 16);
	both(BLACK, 180);
	assert(y[0][719 * STRIDE + 1279] == 235 && y[0][640 * STRIDE + 1120] == 235 && y[0][0] == 16 && y[0][637 * STRIDE + 1279] == 16);
	/* Standing: the sensor's first corner is at the lower left after 270 degrees and at the upper right after 90, 80 wide and 160 high. */
	draw(of_tall_corner);
	both(BLACK, 270);
	assert(y[0][719 * STRIDE + 152] == 235 && y[0][561 * STRIDE + 230] == 235 && y[0][557 * STRIDE + 152] == 16 && y[0][719 * STRIDE + 235] == 16 &&
	    y[0][152] == 16 && y[0][719 * STRIDE + 1127] == 16);
	both(BLACK, 90);
	assert(y[0][1127] == 235 && y[0][158 * STRIDE + 1049] == 235 && y[0][163 * STRIDE + 1127] == 16 && y[0][1044] == 16 && y[0][152] == 16 &&
	    y[0][719 * STRIDE + 1127] == 16);
	puts("the picture is turned, not mirrored");

	for (int i = 0; i < 4; i++) {
		draw(of_noise);
		conv.white_r = 1024 + (uint32_t)rand() % 3072, conv.white_b = i ? 1024 + (uint32_t)rand() % 3072 : 4095;
		for (uint32_t turn = 0; turn < 360; turn += 90) both(i == 3 ? 512 : BLACK, turn);
	}
	puts("noise: both paths agree on every byte");

	/* Nothing of the cells outside of a view may show. */
	for (int upright = 0; upright < 2; upright++) {
		const uint32_t top = upright ? 2 : 252, rows = upright ? 1220 : 720, left = upright ? 246 : 0, cells = upright ? 900 : 1280;
		memset(raw, 0, RAW);
		for (uint32_t row = 0; row < WUJI_CAM_HEIGHT; row++) {
			uint8_t *p = raw + (size_t)row * WUJI_CAM_STRIDE;
			if (row / 2 < top || row / 2 >= top + rows) memset(p, 0xff, WUJI_CAM_STRIDE);
			else memset(p, 0xff, left / 2 * 5), memset(p + (left + cells) / 2 * 5, 0xff, WUJI_CAM_STRIDE - (left + cells) / 2 * 5);
		}
		both(BLACK, upright ? 270 : 0), all(16);
	}
	puts("the edges stay outside the picture");

	uint8_t *p = y[0], *q = uv[0];
	assert(!wuji_convert_frame(&conv, NULL, BLACK, 0, p, STRIDE, q, STRIDE, NULL) && !wuji_convert_frame(&conv, raw, 513, 0, p, STRIDE, q, STRIDE, NULL));
	assert(!wuji_convert_frame(&conv, raw, BLACK, 45, p, STRIDE, q, STRIDE, NULL) && !wuji_convert_frame(&conv, raw, BLACK, 360, p, STRIDE, q, STRIDE, NULL) && !wuji_convert_frame(&conv, raw, BLACK, 0, p, 1279, q, STRIDE, NULL));
	assert(!wuji_convert_frame(&conv, raw, BLACK, 0, p, STRIDE, q, 1279, NULL));
	assert(wuji_convert_frame(&conv, raw, BLACK, 0, p, 1280, q, 1280, NULL));
	conv.white_r = 1000;
	assert(!wuji_convert_frame(&conv, raw, BLACK, 0, p, STRIDE, q, STRIDE, NULL));
	wuji_convert_init(&conv);
	puts("what it cannot do is refused");

	test_exposure();
	test_white();
	draw(of_noise);
	for (uint32_t turn = 180; turn < 360; turn += 90) {
		speed("plain", turn, wuji_row_scalar);
#if defined(__clang__)
		speed(
#if defined(__aarch64__)
		    "NEON",
#else
		    "vector",
#endif
		    turn, wuji_row_vector);
#endif
	}
	puts("PASS");
	return 0;
}
