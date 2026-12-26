/* SPDX-License-Identifier: BSD-2-Clause-Patent
 * A 1280x720 420v picture as a PPM file, for the tests. */
#ifndef WUJI_CAMERA_PPM_H
#define WUJI_CAMERA_PPM_H

#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

static inline bool
wuji_write_ppm(const char *path, const uint8_t *y, size_t y_stride, const uint8_t *uv, size_t uv_stride)
{
	FILE *f = fopen(path, "wb");
	if (!f) return false;
	fprintf(f, "P6 1280 720 255\n");
	for (uint32_t row = 0; row < 720; row++)
		for (uint32_t x = 0; x < 1280; x++) {
			const uint8_t *c = uv + row / 2 * uv_stride + x / 2 * 2;
			const double l = (y[row * y_stride + x] - 16) / 219.0, cb = (c[0] - 128) / 224.0, cr = (c[1] - 128) / 224.0;
			const double v[3] = {l + 1.5748 * cr, l - 0.1873 * cb - 0.4681 * cr, l + 1.8556 * cb};
			for (int i = 0; i < 3; i++) fputc((int)(255 * fmin(fmax(v[i], 0), 1) + 0.5), f);
		}
	const bool good = !ferror(f);
	return !fclose(f) && good;
}

#endif
