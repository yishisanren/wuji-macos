// SPDX-License-Identifier: BSD-2-Clause-Patent
// WujiCameraClient.h against a made-up kernel: missing, busy, silent, torn frames, stream over, wrong memory, stop at any time.
#include <assert.h>
#include <atomic>
#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <sys/resource.h>
#include <thread>

#include "../WujiCameraClient.h"

static struct Kernel {
    enum Kind { Good, Missing, Busy, NoStart, WrongVersion, Silent, Ends, Stale, BadSlot, Torn } kind;
    int opened, closed, started, stopped, mapped, unmapped, starts;
    uint64_t sequence;
    uint32_t lines, gain;
    wuji_cam_shared *memory;
} k;

const char *IOServiceMatching(const char *name) { return name; }
io_service_t IOServiceGetMatchingService(int, const char *match) {
    assert(!strcmp(match, "WujiCamera"));
    k.starts++;
    return k.kind == Kernel::Missing ? 0 : 7;
}
kern_return_t IOServiceOpen(io_service_t, int, uint32_t, io_connect_t *c) { return k.opened++, *c = 9, 0; }
kern_return_t IOServiceClose(io_connect_t c) { return assert(c == 9), k.closed++, 0; }
kern_return_t IOObjectRelease(io_service_t) { return 0; }
kern_return_t IOConnectMapMemory64(io_connect_t, uint32_t type, int, mach_vm_address_t *at, mach_vm_size_t *size, uint32_t options) {
    assert(type == 0 && options & kIOMapReadOnly && k.started > k.stopped);
    k.mapped++;
    *k.memory = {.magic = WUJI_CAM_MAGIC, .version = k.kind == Kernel::WrongVersion ? 2u : 1u, .width = WUJI_CAM_WIDTH, .height = WUJI_CAM_HEIGHT,
                 .stride = WUJI_CAM_STRIDE, .black = 65, .slots = 4, .slot_bytes = WUJI_CAM_SLOT_BYTES, .data_offset = WUJI_CAM_DATA, .line_ns = 13333,
                 .lines_min = 8, .lines_max = 2490, .gain_min = 1024, .gain_max = 16384, .streaming = 1, .reserved = 0, .slot = {}};
    *at = (uint64_t)k.memory;
    *size = WUJI_CAM_BYTES;
    return 0;
}
kern_return_t IOConnectUnmapMemory64(io_connect_t, uint32_t, int, mach_vm_address_t at) { return assert(at == (uint64_t)k.memory), k.unmapped++, 0; }
kern_return_t IOConnectCallScalarMethod(io_connect_t c, uint32_t method, const uint64_t *in, uint32_t in_count, uint64_t *out, uint32_t *n) {
    assert(c == 9);
    switch (method) {
    case WujiCamStart:
        if (k.kind == Kernel::Busy) return kIOReturnBusy;
        if (k.kind == Kernel::NoStart) return kIOReturnAborted;
        return k.started++, 0;
    case WujiCamStop: return k.stopped++, 0;
    case WujiCamStats:
        for (int i = 0; i < 6; i++) out[i] = 0;
        return out[3] = WujiCamScreenOff, 0;
    case WujiCamExpose:
        assert(in_count == 2 && in[0] >= 8 && in[0] <= 2490 && in[1] >= 1024 && in[1] <= 16384);
        return out[0] = k.lines = in[0], out[1] = k.gain = in[1], 0;
    case WujiCamWait: {
        assert(in_count == 2 && in[1] <= 1000 && *n == 4);
        if (k.kind == Kernel::Silent) return usleep(in[1] * 1000), kIOReturnTimeout;
        if (k.kind == Kernel::Stale) return out[0] = in[0], out[1] = 0, 0;
        usleep(5000);
        if (k.kind == Kernel::Ends && k.sequence % 10 == 9) return k.sequence++, kIOReturnAborted;
        const uint64_t q = ++k.sequence;
        out[0] = q, out[1] = k.kind == Kernel::BadSlot ? 4 : q % 4, out[2] = wujiNow(), out[3] = 0;
        // Torn: every other frame is gone before anybody looks
        if (out[1] < 4) k.memory->slot[q % 4] = {.sequence = k.kind == Kernel::Torn && q % 2 ? 0 : q, .time_ns = out[2], .lines = k.lines, .gain = k.gain, .reserved = 0};
        return 0;
    }
    }
    abort();
}

struct Sink {
    std::atomic<bool> on{true};
    int converted = 0, shown = 0, dropped = 0, said = 0;
    bool overtaken = false;   // the hardware takes the slot while we read it
    uint8_t y[1280 * 720], uv[1280 * 360];
    std::string text;
    bool wanted() { return on; }
    bool convert(const wuji_convert &c, const uint8_t *raw, uint32_t black, wuji_stats *s) {
        converted++;
        const bool ok = wuji_convert_frame(&c, raw, black, 180, y, 1280, uv, 1280, s);
        if (overtaken && converted % 3 == 0) k.memory->slot[k.sequence % 4].sequence = 0;
        return ok;
    }
    void show(uint64_t time, uint64_t) { assert(time <= wujiNow()); shown++; }
    void drop() { dropped++; }
    void say(const char *t, int e) { said++; text += t, text += "; "; if (said < 4) printf("    \"%s\" %x\n", t, (unsigned)e); }
};

static Sink *sink;

static void run(const char *name, Kernel::Kind kind, int ms, bool overtaken = false) {
    delete sink;
    sink = new Sink;
    sink->overtaken = overtaken;
    wuji_cam_shared *m = k.memory;
    k = {};
    k.memory = m, k.kind = kind, k.lines = 1500, k.gain = 1024;
    rusage before, after;
    getrusage(RUSAGE_SELF, &before);
    printf("%s\n", name);
    std::thread t([] { wujiCameraRun(*sink); });
    usleep(ms * 1000);
    const uint64_t asked = wujiNow();
    sink->on = false;
    t.join();
    const double stop = (wujiNow() - asked) / 1e6;
    getrusage(RUSAGE_SELF, &after);
    const double cpu = (after.ru_utime.tv_sec - before.ru_utime.tv_sec) * 1e3 + (after.ru_utime.tv_usec - before.ru_utime.tv_usec) / 1e3;
    printf("    %d ms: %d looks for the service, %d started, %d shown, %d dropped, processor %.0f ms, stopped in %.0f ms\n", ms, k.starts, k.started,
           sink->shown, sink->dropped, cpu, stop);
    assert(k.opened == k.closed && k.started == k.stopped && k.mapped == k.unmapped && stop < 300);
    if (kind != Kernel::Good && kind != Kernel::Torn && kind != Kernel::Ends) assert(!sink->shown && cpu < 50);
}

int main() {
    k.memory = static_cast<wuji_cam_shared *>(calloc(1, WUJI_CAM_BYTES));
    run("good", Kernel::Good, 1500);
    assert(sink->shown >= 10 && !sink->said && k.starts == 1);
    assert(k.gain > 1024 || k.lines > 1500);   // a black picture: the exposure went up
    run("overtaken while reading", Kernel::Good, 1000, true);
    assert(sink->dropped >= sink->converted / 3 && sink->shown >= 5 && sink->shown + sink->dropped == sink->converted);
    run("half of the frames gone before", Kernel::Torn, 1000);
    assert(sink->shown >= 5 && sink->shown == sink->converted);
    run("no service", Kernel::Missing, 4500);
    assert(k.starts == 3);
    run("busy", Kernel::Busy, 2500);
    assert(k.starts == 2 && sink->text.find("in use") != std::string::npos);
    run("does not start", Kernel::NoStart, 2500);
    assert(k.starts == 2);
    run("another version", Kernel::WrongVersion, 500);
    run("no frames", Kernel::Silent, 4500);
    assert(k.starts == 2 && sink->text.find("no new frame") != std::string::npos);
    run("the stream ends", Kernel::Ends, 3500);
    assert(k.starts == 2 && sink->shown >= 9);
    run("the same frame again and again", Kernel::Stale, 500);
    run("a slot that does not exist", Kernel::BadSlot, 500);
    puts("PASS");
}
