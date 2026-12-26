/* SPDX-License-Identifier: BSD-2-Clause-Patent
 *
 * One RAW10 BGGR frame of the front camera (WujiCameraProto.h) to 1280x720 420v, BT.709: black level, white balance, transfer curve.
 * Plain C, no dependencies. Outline from OPDRaw10Isp.h (OPPO Pad Mini Native macOS Port contributors), see LICENSE.
 *
 * Every 2x2 cell becomes one RGB pixel (1632x1224). The camera sits in the middle of the tablet's short edge, and the middle of the screen
 * is to the left in the sensor's picture; so is whoever sits in front of it, and both views below lean that way.
 *   Tablet on its long edge: 1280x720 cells, one for a pixel, as far to the left as there are any.
 *   Tablet on its short edge: 900x1220 cells averaged five to four in both directions, turned upright, black on both sides. The whole width
 *   of the sensor: a picture without the black would cut off a face.
 */
#ifndef WUJI_CAMERA_CONVERT_H
#define WUJI_CAMERA_CONVERT_H

#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include "WujiCameraProto.h"

#define WUJI_OUT_W   1280u
#define WUJI_OUT_H   720u
#define WUJI_UPRIGHT_W 976u       /* of the picture that stands; its height is WUJI_OUT_H */
#define WUJI_BAR     ((WUJI_OUT_W - WUJI_UPRIGHT_W) / 2)
/* The first cell of each view; the column is even: two cells are 5 bytes. */
#define WUJI_WIDE_Y  ((WUJI_CAM_HEIGHT / 2 - WUJI_OUT_H) / 2)
#define WUJI_TALL_X  246u         /* 366 is the middle; 120 cells to the left a face held at arm's length is */
#define WUJI_TALL_Y  2u

/* Light, after the black level and before white balance: 64 for one step of the sensor. */
struct wuji_stats {
	uint64_t light;               /* sum of (r + 2g + b) / 4 */
	uint32_t count;
	uint64_t r, g, b;             /* sums of the samples that are neither dark nor near white */
	uint32_t used;
};

struct wuji_convert {
	uint8_t curve[4096];
	uint32_t white_r, white_b;    /* 1024 is 1.0; 1024 to 4095. Green is always 1.0. */
};

struct wuji_line { uint16_t r[WUJI_OUT_W], g[WUJI_OUT_W], b[WUJI_OUT_W]; };   /* four times the sensor's value */

static inline void
wuji_convert_init(struct wuji_convert *c)
{
	for (int i = 0; i < 4096; i++) {
		double x = i / 4095.0;
		c->curve[i] = (uint8_t)(255 * (x < 0.018 ? 4.5 * x : 1.099 * pow(x, 0.45) - 0.099) + 0.5);
	}
	c->white_r = c->white_b = 1536;   /* somewhere between day and lamp light, until the first measurement */
}

/* Two rows of the sensor to n pixels. Whole: a cell each. Else five cells to four pixels, weights 13:3, 10:6, 6:10, 3:13 of 16. The reference. */
static inline void
wuji_row_scalar(const uint8_t *row0, const uint8_t *row1, uint32_t n, bool whole, struct wuji_line *out)
{
	for (uint32_t x = 0; x < n; x++) {
		static const uint8_t weight[4] = {3, 6, 10, 13};
		uint32_t w = whole ? 0 : weight[x % 4], v[4] = {0, 0, 0, 0};
		for (uint32_t i = 0; i < (whole ? 1 : 2); i++) {
			uint32_t cell = whole ? x : x / 4 * 5 + x % 4 + i, at = cell / 2 * 5, k = cell % 2 * 2, part = i ? w : 16 - w;
			for (uint32_t c = 0; c < 2; c++) {
				v[c]     += part * (row0[at + k + c] << 2 | (row0[at + 4] >> 2 * (k + c) & 3));
				v[2 + c] += part * (row1[at + k + c] << 2 | (row1[at + 4] >> 2 * (k + c) & 3));
			}
		}
		out->b[x] = (uint16_t)((v[0] + 2) >> 2);
		out->g[x] = (uint16_t)((v[1] + v[2] + 4) >> 3);
		out->r[x] = (uint16_t)((v[3] + 2) >> 2);
	}
}

#ifdef __clang__
/* The same with clang's vectors: NEON on arm64, and testable on any machine. */
typedef uint8_t wuji_u8x16 __attribute__((vector_size(16)));
typedef uint8_t wuji_u8x8 __attribute__((vector_size(8)));
typedef uint16_t wuji_u16x8 __attribute__((vector_size(16)));

/* Byte n of a block, in the two overlapping loads at 0 and 9. */
#define WUJI_AT(n)       ((n) < 16 ? (n) : (n) + 7)
#define WUJI_HIGH(q, c)  WUJI_AT((q) / 2 * 5 + (q) % 2 * 2 + (c))
#define WUJI_LOW(q)      WUJI_AT((q) / 2 * 5 + 4)
#define WUJI_SHIFT(q, c) (((q) % 2 * 2 + (c)) * 2)
/* Pixel c of cells o ... o+3 and p ... p+3. */
#define WUJI_PICK(lo, hi, o, p, c) ( \
	__builtin_convertvector((wuji_u8x8)__builtin_shufflevector(lo, hi, WUJI_HIGH(o, c), WUJI_HIGH(o + 1, c), WUJI_HIGH(o + 2, c), \
	    WUJI_HIGH(o + 3, c), WUJI_HIGH(p, c), WUJI_HIGH(p + 1, c), WUJI_HIGH(p + 2, c), WUJI_HIGH(p + 3, c)), wuji_u16x8) << 2 | \
	(__builtin_convertvector((wuji_u8x8)__builtin_shufflevector(lo, hi, WUJI_LOW(o), WUJI_LOW(o + 1), WUJI_LOW(o + 2), \
	    WUJI_LOW(o + 3), WUJI_LOW(p), WUJI_LOW(p + 1), WUJI_LOW(p + 2), WUJI_LOW(p + 3)), wuji_u16x8) >> \
	 (wuji_u16x8){WUJI_SHIFT(o, c), WUJI_SHIFT(o + 1, c), WUJI_SHIFT(o + 2, c), WUJI_SHIFT(o + 3, c), WUJI_SHIFT(p, c), \
	    WUJI_SHIFT(p + 1, c), WUJI_SHIFT(p + 2, c), WUJI_SHIFT(p + 3, c)} & 3))
#define WUJI_MIX(lo, hi, c) (WUJI_PICK(lo, hi, 0, 5, c) * left + WUJI_PICK(lo, hi, 1, 6, c) * right)

/* Eight pixels at a time, of 10 cells or, whole, of 8; 25 bytes are read either way. */
static inline void
wuji_row_vector(const uint8_t *row0, const uint8_t *row1, uint32_t n, bool whole, struct wuji_line *out)
{
	const wuji_u16x8 left = {13, 10, 6, 3, 13, 10, 6, 3}, right = {3, 6, 10, 13, 3, 6, 10, 13};
	const uint32_t step = whole ? 20 : 25;
	for (uint32_t x = 0; x < n; x += 8, row0 += step, row1 += step) {
		wuji_u8x16 a, b, c, d;
		memcpy(&a, row0, 16);
		memcpy(&b, row0 + 9, 16);
		memcpy(&c, row1, 16);
		memcpy(&d, row1 + 9, 16);
		wuji_u16x8 blue, red, green;
		if (whole) {
			blue = WUJI_PICK(a, b, 0, 4, 0) << 2;
			red = WUJI_PICK(c, d, 0, 4, 1) << 2;
			green = (WUJI_PICK(a, b, 0, 4, 1) + WUJI_PICK(c, d, 0, 4, 0)) << 1;
		} else {
			blue = (WUJI_MIX(a, b, 0) + 2) >> 2;
			red = (WUJI_MIX(c, d, 1) + 2) >> 2;
			green = (WUJI_MIX(a, b, 1) + WUJI_MIX(c, d, 0) + 4) >> 3;
		}
		memcpy(out->b + x, &blue, 16);
		memcpy(out->g + x, &green, 16);
		memcpy(out->r + x, &red, 16);
	}
}
#define wuji_row wuji_row_vector
#else
#define wuji_row wuji_row_scalar
#endif

/* One colour of one row out: between two lines of cells, minus black, times gain, through the curve; back to front if asked. */
static inline void
wuji_finish(const uint16_t *upper, const uint16_t *lower, uint32_t n, uint32_t w, uint32_t black, uint32_t gain, const uint8_t *curve,
    bool backwards, uint16_t *__restrict light, uint8_t *__restrict out)
{
	uint16_t v[WUJI_OUT_W];
	for (uint32_t x = 0; x < n; x++) {
		uint16_t sum = (uint16_t)(upper[x] * (16 - w) + lower[x] * w);
		light[x] = (uint16_t)(sum > black ? sum - black : 0);
	}
	for (uint32_t x = 0; x < n; x++) {
		uint16_t y = (uint16_t)(light[x] * gain >> 16);
		v[x] = y < 4095 ? y : 4095;
	}
	if (backwards)
		for (uint32_t x = 0; x < n; x++) out[n - 1 - x] = curve[v[x]];
	else
		for (uint32_t x = 0; x < n; x++) out[x] = curve[v[x]];
}

/*
 * raw: WUJI_CAM_STRIDE * WUJI_CAM_HEIGHT bytes. They may change while this runs: the picture is wrong then, nothing else.
 * turn: clockwise, 0, 90, 180 or 270 degrees. False, and nothing written, for anything this cannot do.
 */
static inline bool
wuji_convert_with(void (*row)(const uint8_t *, const uint8_t *, uint32_t, bool, struct wuji_line *), const struct wuji_convert *c, const uint8_t *raw,
    uint32_t black, uint32_t turn, uint8_t *y_plane, size_t y_stride, uint8_t *uv_plane, size_t uv_stride, struct wuji_stats *stats)
{
	if (!raw || !y_plane || !uv_plane || y_stride < WUJI_OUT_W || uv_stride < WUJI_OUT_W || black > 512 || turn > 270 || turn % 90 ||
	    c->white_r - 1024 > 3071 || c->white_b - 1024 > 3071)
		return false;
	/* White of the sensor, less black, is 4095, whatever the balance: a burnt out spot has no colour. */
	const uint32_t full = (1023 - black) * 64, unit = (4095u * 65536 + full - 1) / full;
	const uint32_t gain_r = unit * c->white_r >> 10, gain_b = unit * c->white_b >> 10;
	/* At black = 512 and 4.0 this is more than 16 bits, which only costs speed: the products stay within 32. */
	struct wuji_line line[2];
	uint16_t light[3][WUJI_OUT_W];
	uint8_t rgb[2][3][WUJI_OUT_W];
	uint32_t have = ~0u;          /* line[have % 2] is this row of cells */
	struct wuji_stats s = {0, 0, 0, 0, 0, 0};

	/* n pixels in each of m rows as the sensor sees them. Upright, such a row is a column of the picture, bottom up for 270 degrees. */
	const bool upright = turn % 180;
	const uint32_t n = upright ? WUJI_OUT_H : WUJI_OUT_W, m = upright ? WUJI_UPRIGHT_W : WUJI_OUT_H;
	raw += upright ? (size_t)WUJI_TALL_Y * 2 * WUJI_CAM_STRIDE + WUJI_TALL_X / 2 * 5 : (size_t)WUJI_WIDE_Y * 2 * WUJI_CAM_STRIDE;
	if (upright)
		for (uint32_t y = 0; y < WUJI_OUT_H; y++) {
			memset(y_plane + y * y_stride, 16, WUJI_BAR);
			memset(y_plane + y * y_stride + WUJI_OUT_W - WUJI_BAR, 16, WUJI_BAR);
			memset(uv_plane + y / 2 * uv_stride, 128, WUJI_BAR);
			memset(uv_plane + y / 2 * uv_stride + WUJI_OUT_W - WUJI_BAR, 128, WUJI_BAR);
		}

	for (uint32_t y = 0; y < m; y++) {
		static const uint8_t weight[4] = {3, 6, 10, 13};
		const uint32_t cell = upright ? y / 4 * 5 + y % 4 : y, w = upright ? weight[y % 4] : 0, last = upright ? cell + 1 : cell;
		const uint32_t to = turn == 90 || turn == 180 ? m - 1 - y : y;
		const bool backwards = turn >= 180;
		for (uint32_t i = have == cell ? cell + 1 : cell; i <= last; i++) {
			const uint8_t *p = raw + (size_t)i * 2 * WUJI_CAM_STRIDE;
			row(p, p + WUJI_CAM_STRIDE, n, !upright, &line[i % 2]);
		}
		have = last;
		const struct wuji_line *a = &line[cell % 2], *b = &line[last % 2];
		uint8_t (*p)[WUJI_OUT_W] = rgb[y % 2];
		wuji_finish(a->r, b->r, n, w, black * 64, gain_r, c->curve, backwards, light[0], p[0]);
		wuji_finish(a->g, b->g, n, w, black * 64, unit, c->curve, backwards, light[1], p[1]);
		wuji_finish(a->b, b->b, n, w, black * 64, gain_b, c->curve, backwards, light[2], p[2]);

		uint8_t luma[WUJI_OUT_W];
		for (uint32_t x = 0; x < n; x++)
			luma[x] = (uint8_t)(((uint16_t)(47 * p[0][x] + 157 * p[1][x] + 16 * p[2][x] + 128) >> 8) + 16);
		if (upright)
			for (uint32_t x = 0; x < n; x++) y_plane[x * y_stride + WUJI_BAR + to] = luma[x];
		else
			memcpy(y_plane + to * y_stride, luma, WUJI_OUT_W);

		if (y % 8 == 0)
			for (uint32_t x = 4; x < n; x += 8) {
				uint32_t r = light[0][x], g = light[1][x], blue = light[2][x];
				s.light += (r + 2 * g + blue) / 4;
				s.count++;
				if (r > full / 100 && g > full / 100 && blue > full / 100 && r < full / 10 * 9 && g < full / 10 * 9 && blue < full / 10 * 9) {
					s.r += r;
					s.g += g;
					s.b += blue;
					s.used++;
				}
			}
		if (y % 2 == 0) continue;
		uint8_t uv[WUJI_OUT_W];
		int16_t mean[3][WUJI_OUT_W / 2];
		for (int i = 0; i < 3; i++)
			for (uint32_t x = 0; x < n / 2; x++)
				mean[i][x] = (int16_t)((rgb[0][i][2 * x] + rgb[0][i][2 * x + 1] + rgb[1][i][2 * x] + rgb[1][i][2 * x + 1] + 2) >> 2);
		for (uint32_t x = 0; x < n / 2; x++) {
			int16_t r = mean[0][x], g = mean[1][x], blue = mean[2][x];
			uv[2 * x] = (uint8_t)(((int16_t)(112 * blue - 26 * r - 86 * g + 128) >> 8) + 128);
			uv[2 * x + 1] = (uint8_t)(((int16_t)(112 * r - 102 * g - 10 * blue + 128) >> 8) + 128);
		}
		if (upright)
			for (uint32_t x = 0; x < n / 2; x++) memcpy(uv_plane + x * uv_stride + WUJI_BAR + to / 2 * 2, uv + 2 * x, 2);
		else
			memcpy(uv_plane + to / 2 * uv_stride, uv, WUJI_OUT_W);
	}
	if (stats) *stats = s;
	return true;
}

static inline bool
wuji_convert_frame(const struct wuji_convert *c, const uint8_t *raw, uint32_t black, uint32_t turn, uint8_t *y_plane, size_t y_stride,
    uint8_t *uv_plane, size_t uv_stride, struct wuji_stats *stats)
{
	return wuji_convert_with(wuji_row, c, raw, black, turn, y_plane, y_stride, uv_plane, uv_stride, stats);
}

#endif
