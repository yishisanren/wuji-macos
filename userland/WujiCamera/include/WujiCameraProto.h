/* SPDX-License-Identifier: BSD-2-Clause-Patent
 *
 * The front camera, between the kernel (WujiCameraService.cpp) and whoever shows it: the service's methods and the memory both see.
 * Plain C, for the kernel, for macOS programs and for the tests on another machine.
 *
 * A reader: open the service "WujiCamera", WujiCamStart, map memory type 0 (read only), then WujiCamWait and read the slot it names.
 * After WujiCamStop, or once WujiCamWait fails for another reason than time, unmap: the next start has other memory.
 */
#ifndef WUJI_CAMERA_PROTO_H
#define WUJI_CAMERA_PROTO_H

#include <stdint.h>

#define WUJI_CAM_SERVICE     "WujiCamera"
#define WUJI_CAM_MAGIC       0x574a4331u      /* "WJC1" */
#define WUJI_CAM_VERSION     1u

/* SC820CS, whole array: MIPI RAW10 (four pixels in five bytes, the fifth has the low bits), blue first (BGGR). */
#define WUJI_CAM_WIDTH       3264u
#define WUJI_CAM_HEIGHT      2448u
#define WUJI_CAM_STRIDE      4080u
#define WUJI_CAM_BLACK       65u              /* of 1023; to be checked against a real frame */
#define WUJI_CAM_SLOTS       4u
#define WUJI_CAM_SLOT_BYTES  0x988000u        /* 9,987,840 used; 16 KB pages */
#define WUJI_CAM_DATA        0x4000u          /* where slot 0 begins */
#define WUJI_CAM_BYTES       (WUJI_CAM_DATA + WUJI_CAM_SLOTS * WUJI_CAM_SLOT_BYTES)

struct wuji_cam_slot {
	/* 0: the hardware has it. Read it before and after the pixels, with barriers (wuji_cam_same); another value: throw the frame away. */
	volatile uint64_t sequence;               /* 1, 2, 3 ...; a gap is frames lost */
	uint64_t time_ns;                         /* mach_absolute_time of the frame's end, in nanoseconds */
	uint32_t lines;                           /* the exposure it was most likely taken with */
	uint32_t gain;                            /* 1024 is 1.0 */
	uint64_t reserved;
};

struct wuji_cam_shared {
	uint32_t magic, version;
	uint32_t width, height, stride, black;
	uint32_t slots, slot_bytes, data_offset;
	uint32_t line_ns;                         /* one line of exposure */
	uint32_t lines_min, lines_max;            /* what WujiCamExpose is held to, at 30 frames a second */
	uint32_t gain_min, gain_max;
	volatile uint32_t streaming;              /* 0: over, whatever the reason; see WujiCamStats */
	uint32_t reserved;
	struct wuji_cam_slot slot[WUJI_CAM_SLOTS];
};

enum wuji_cam_method {
	/* -> version, 1 if somebody streams, the display's rotation in degrees or 0, reserved. Touches no hardware. */
	WujiCamCaps = 0,
	/* -> width, height, stride, bytes to map. kIOReturnBusy: somebody else has it. Takes up to 3 s the first time after a boot. */
	WujiCamStart = 1,
	/* Waits for the hardware to be off, 1 s at most. */
	WujiCamStop = 2,
	/* last sequence seen, milliseconds (1000 at most) -> sequence, slot, time_ns, frames lost since the start.
	 * The newest frame, at once if there is one newer than "last". kIOReturnTimeout: none yet. Any other error: the stream is over. */
	WujiCamWait = 3,
	/* -> frames, lost, completions seen late, why it stopped (enum wuji_cam_end), how the way back went (0 good), exposures refused */
	WujiCamStats = 4,
	/* lines, gain (1024 is 1.0) -> what was taken. Both change between the same two frames. Only for the one who streams. */
	WujiCamExpose = 5,
	WujiCamMethods
};

enum wuji_cam_end {
	WujiCamRunning = 0, WujiCamAsked, WujiCamClosed, WujiCamScreenOff, WujiCamSysctl, WujiCamNoFrames, WujiCamFault, WujiCamNoStart
};

/* The pixels of a slot are the ones of "sequence" if this still says so after they were read. */
static inline int
wuji_cam_same(const struct wuji_cam_slot *slot, uint64_t sequence)
{
	__atomic_thread_fence(__ATOMIC_ACQUIRE);
	return sequence && __atomic_load_n(&slot->sequence, __ATOMIC_ACQUIRE) == sequence;
}

#endif
