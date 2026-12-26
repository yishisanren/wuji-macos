/* SPDX-License-Identifier: BSD-2-Clause-Patent
 *
 * Takes frames from the front camera's kernel service (WujiCameraProto.h) and says how that went. Only IOKit; runs as anybody.
 *
 * wuji-cam-grab [-n FRAMES] [-o FILE] [-e LINES GAIN] [--hold]
 *   -n      100 unless given
 *   -o      the first good frame, 9,987,840 bytes of packed RAW10 as scripts/ios/cam-frame.py reads
 *   -e      from the middle on with this exposure (2 to 2496 lines, 1024 to 16384); each frame around it gets a line
 *   --hold  then stops reading, with the stream running and the memory mapped, until it is killed or the stream ends
 * Exit status: 0 if all frames came, their numbers held while they were read, and the way back was good.
 *
 * clang -O2 -Wall -Wextra -target arm64-apple-macos26.0 -I../tree/package wuji-cam-grab.c -framework IOKit -o wuji-cam-grab
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include "WujiCameraProto.h"

#define FRAME (WUJI_CAM_STRIDE * WUJI_CAM_HEIGHT)

static io_connect_t camera;

static kern_return_t
call(uint32_t method, const uint64_t *in, uint32_t ins, uint64_t *out, uint32_t outs)
{
	return IOConnectCallScalarMethod(camera, method, in, ins, out, out ? &outs : NULL);
}

/* 0 to 1023, black included: of every 8th pair of lines, as a pair has all colours. */
static double
brightness(const uint8_t *p)
{
	uint64_t sum = 0, n = 0;
	for (uint32_t y = 0; y < WUJI_CAM_HEIGHT; y += y & 1 ? 15 : 1) {
		const uint8_t *line = p + y * WUJI_CAM_STRIDE;
		for (uint32_t x = 0; x < WUJI_CAM_STRIDE; x += 5) {
			sum += line[x] + line[x + 1] + line[x + 2] + line[x + 3];
			n += 4;
		}
	}
	return 4.0 * (double)sum / (double)n;
}

static uint64_t
tell_stats(void)
{
	static const char *const why[] = {"running", "asked to", "closed", "screen off", "kern.wuji_cam=0", "no frames", "fault", "did not start"};
	uint64_t s[6] = {0};
	const kern_return_t err = call(WujiCamStats, NULL, 0, s, 6);
	if (err) {
		printf("stats: error %#x\n", err);
		return 0;
	}
	printf("kernel: %llu frames, %llu lost, %llu seen late, %llu exposures refused; stream %s; way back %llu\n", (unsigned long long)s[0],
	    (unsigned long long)s[1], (unsigned long long)s[2], (unsigned long long)s[5], s[3] < 8 ? why[s[3]] : "?", (unsigned long long)s[4]);
	fflush(stdout);
	return s[3];
}

static int
usage(void)
{
	fprintf(stderr, "usage: wuji-cam-grab [-n FRAMES] [-o FILE] [-e LINES GAIN] [--hold]\n");
	return 2;
}

int
main(int argc, char **argv)
{
	unsigned long want = 100;
	const char *file = NULL;
	uint64_t expose[2] = {0, 0};
	int hold = 0;
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--hold")) {
			hold = 1;
		} else if (!strcmp(argv[i], "-n") && i + 1 < argc) {
			want = strtoul(argv[++i], NULL, 10);
		} else if (!strcmp(argv[i], "-o") && i + 1 < argc) {
			file = argv[++i];
		} else if (!strcmp(argv[i], "-e") && i + 2 < argc) {
			expose[0] = strtoull(argv[++i], NULL, 10);
			expose[1] = strtoull(argv[++i], NULL, 10);
		} else {
			return usage();
		}
	}
	if (!want) {
		return usage();
	}
	uint8_t *copy = malloc(FRAME);
	const io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(WUJI_CAM_SERVICE));
	if (!copy || !service) {
		fprintf(stderr, "no service %s: boot-arg wuji-cam=1?\n", WUJI_CAM_SERVICE);
		return 1;
	}
	uint64_t o[4] = {0};
	kern_return_t err = IOServiceOpen(service, mach_task_self(), 0, &camera);
	if (err) {
		fprintf(stderr, "open: error %#x\n", err);
		return 1;
	}
	const uint64_t asked = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	if ((err = call(WujiCamStart, NULL, 0, o, 4))) {
		fprintf(stderr, "start: error %#x%s\n", err, err == kIOReturnBusy ? ", somebody else has the camera" : "");
		tell_stats();
		return 1;
	}
	mach_vm_address_t at = 0;
	mach_vm_size_t size = 0;
	if ((err = IOConnectMapMemory64(camera, 0, mach_task_self(), &at, &size, kIOMapAnywhere | kIOMapReadOnly)) || size < WUJI_CAM_BYTES) {
		fprintf(stderr, "map: error %#x, %llu bytes\n", err, (unsigned long long)size);
		return 1;
	}
	const struct wuji_cam_shared *shared = (const struct wuji_cam_shared *)(uintptr_t)at;
	if (shared->magic != WUJI_CAM_MAGIC || shared->version != WUJI_CAM_VERSION) {
		fprintf(stderr, "not version %u of the camera's memory\n", WUJI_CAM_VERSION);
		return 1;
	}
	const uint64_t up = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	printf("pid %d, stream up after %llu ms\n", (int)getpid(), (unsigned long long)(up - asked) / 1000000);

	unsigned long good = 0, torn = 0, quiet = 0;
	uint64_t last = 0, first = 0, first_ns = 0, last_ns = 0, wish = 0;
	double sum = 0;
	int saved = !file;
	while (good < want && quiet < 20) {
		uint64_t in[2] = {last, 100};
		err = call(WujiCamWait, in, 2, o, 4);
		if (err == kIOReturnTimeout) {
			quiet++;
			continue;
		}
		if (err || o[0] <= last || o[1] >= WUJI_CAM_SLOTS) {
			printf("the stream is over: error %#x\n", err);
			break;
		}
		quiet = 0;
		last = o[0];
		const struct wuji_cam_slot *slot = &shared->slot[o[1]];
		const uint8_t *pixels = (const uint8_t *)shared + shared->data_offset + o[1] * shared->slot_bytes;
		const uint32_t lines = slot->lines, gain = slot->gain;
		memcpy(copy, pixels, FRAME);
		if (!wuji_cam_same(slot, last)) {
			torn++;
			continue;
		}
		const double mean = brightness(copy);
		sum += mean;
		if (!first) {
			first = last;
			first_ns = o[2];
			printf("first frame: %llu, %llu ms after the start\n", (unsigned long long)last, (unsigned long long)(o[2] - asked) / 1000000);
		}
		last_ns = o[2];
		good++;
		if (!saved) {
			FILE *f = fopen(file, "wb");
			saved = f && fwrite(copy, 1, FRAME, f) == FRAME;
			saved = f && !fclose(f) && saved;
			if (!saved) {
				fprintf(stderr, "%s: %s\n", file, strerror(errno));
				break;
			}
		}
		if (expose[0] && !wish && good >= want / 2) {
			wish = last;
			err = call(WujiCamExpose, expose, 2, o, 2);
			printf("exposure asked for after frame %llu: error %#x, taken as %llu lines, gain %llu\n", (unsigned long long)last, err,
			    (unsigned long long)o[0], (unsigned long long)o[1]);
		}
		if (wish && last <= wish + 8) {
			printf("frame %llu: brightness %.1f, said to be %u lines, gain %u\n", (unsigned long long)last, mean, lines, gain);
		}
	}
	const double s = (double)(last_ns - first_ns) / 1e9;
	printf("%lu of %lu frames, %.2f a second (sensor %.2f), numbers changed while reading %lu, mean brightness %.1f of 1023\n", good, want,
	    s > 0 ? (double)(good - 1) / s : 0, s > 0 ? (double)(last - first) / s : 0, torn, good ? sum / (double)good : 0);
	uint64_t over = tell_stats();
	if (hold && !over) {
		printf("holding: not reading any more\n");
		while (!over) {
			sleep(5);
			over = tell_stats();
		}
	}
	err = call(WujiCamStop, NULL, 0, NULL, 0);
	uint64_t end[6] = {0};
	(void)call(WujiCamStats, NULL, 0, end, 6);
	if (err) {
		printf("stop: error %#x\n", err);
	}
	tell_stats();
	(void)IOConnectUnmapMemory64(camera, 0, mach_task_self(), at);
	IOServiceClose(camera);
	IOObjectRelease(service);
	free(copy);
	return good == want && saved && !torn && !err && !end[4] ? 0 : 1;
}
