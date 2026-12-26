/* SPDX-License-Identifier: BSD-2-Clause-Patent
 *
 * Automatic exposure and white balance: from what wuji_convert_frame measured to the next exposure and the next white. Plain C.
 */
#ifndef WUJI_CAMERA_TUNE_H
#define WUJI_CAMERA_TUNE_H

#include "WujiCameraConvert.h"

#define WUJI_TUNE_EVERY 3u       /* frames */

struct wuji_tune {
	bool steady, white_steady, white_known;
	uint32_t frames;                          /* since the last measurement */
	uint32_t asked_lines, asked_gain;         /* what the kernel took last, 0: nothing yet */
	uint32_t last_lines, last_gain;           /* of the frame before */
};

/*
 * For every frame, with the exposure the kernel names for it: true if it is time to measure. That name may be one frame off, so a frame
 * counts only once the exposure asked for has arrived and the frame before had it too; else the two chase each other. After 15 frames
 * without it, take what there is.
 */
static inline bool
wuji_tune_due(struct wuji_tune *t, uint32_t lines, uint32_t gain)
{
	const bool settled = lines == t->last_lines && gain == t->last_gain &&
	    (!t->asked_lines || (lines == t->asked_lines && gain == t->asked_gain));
	t->last_lines = lines;
	t->last_gain = gain;
	if (++t->frames < WUJI_TUNE_EVERY || (!settled && t->frames < 15)) return false;
	t->frames = 0;
	return true;
}

/* True: ask for *to_lines and *to_gain. lines and gain: what the measured frame was taken with. */
static inline bool
wuji_tune_exposure(struct wuji_tune *t, const struct wuji_stats *s, const struct wuji_cam_shared *m, uint32_t lines, uint32_t gain,
    uint32_t *to_lines, uint32_t *to_gain)
{
	if (!s->count || !lines || !gain || !m->line_ns || !m->lines_min || !m->gain_min || m->lines_max < m->lines_min || m->gain_max < m->gain_min)
		return false;
	const double target = 0.18 * 64 * (1023 - m->black), mean = (double)s->light / s->count;
	double step = mean < target / 8 ? 8 : target / mean;
	const double off = step > 1 ? step : 1 / step;
	if (off < (t->steady ? 1.15 : 1.04)) {
		t->steady = true;
		return false;
	}
	t->steady = false;
	if (off < 2) step = sqrt(step);     /* far off: at once; near: gently */

	/* 50 Hz light pulses every 10 ms: whole pulses, longest first, then gain. Shorter only where one pulse at least gain is too bright. */
	const double pulse = 10e6 / m->line_ns, least = m->gain_min / 1024.0, want = lines * (gain / 1024.0) * step;
	double pulses = floor(want / least / pulse), most = floor(m->lines_max / pulse);
	if (pulses > most) pulses = most;
	double l = floor((pulses >= 1 ? pulses * pulse : want / least) + 0.5);
	l = l < m->lines_min ? m->lines_min : l > m->lines_max ? m->lines_max : l;
	double g = floor(want / l * 1024 + 0.5);
	g = g < m->gain_min ? m->gain_min : g > m->gain_max ? m->gain_max : g;
	*to_lines = (uint32_t)l;
	*to_gain = (uint32_t)g;
	return *to_lines != lines || *to_gain != gain;
}

/* shortcut: grey world, a scene of one colour comes out greyish; use the module's calibration once somebody reads it from the EEPROM. */
static inline void
wuji_tune_white(struct wuji_tune *t, const struct wuji_stats *s, struct wuji_convert *c)
{
	if (s->used < s->count / 20 || !s->r || !s->b) return;
	double r = 1024.0 * s->g / s->r, b = 1024.0 * s->g / s->b;
	r = r < 1024 ? 1024 : r > 3072 ? 3072 : r;
	b = b < 1024 ? 1024 : b > 3584 ? 3584 : b;
	const double off = fmax(fabs(r / c->white_r - 1), fabs(b / c->white_b - 1));
	if (off < (t->white_steady ? 0.05 : 0.01)) {
		t->white_steady = true;
		return;
	}
	t->white_steady = false;
	const double part = t->white_known ? 0.25 : 1;
	t->white_known = true;
	c->white_r = (uint32_t)(c->white_r + (r - c->white_r) * part + 0.5);
	c->white_b = (uint32_t)(c->white_b + (b - c->white_b) * part + 0.5);
}

#endif
