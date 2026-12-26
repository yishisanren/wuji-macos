// SPDX-License-Identifier: BSD-2-Clause-Patent
// The user side of the kernel's front camera service (WujiCameraProto.h), and the loop that keeps frames coming from it.
// C++17, only IOKitLib: test/client.cpp runs it against a made-up kernel.
#ifndef WUJI_CAMERA_CLIENT_H
#define WUJI_CAMERA_CLIENT_H

#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <time.h>
#include <unistd.h>

#include "WujiCameraTune.h"

class WujiCamera {
  public:
    ~WujiCamera() { close(); }

    // Null if the camera runs, else what went wrong. May take 3 s, the first time after a boot.
    const char *open() {
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(WUJI_CAM_SERVICE));
        if (!service) return "no camera service";
        error_ = IOServiceOpen(service, mach_task_self(), 0, &conn_);
        IOObjectRelease(service);
        if (error_) {
            conn_ = 0;
            return "the service does not open";
        }
        uint64_t out[4] = {};
        uint32_t n = 4;
        error_ = IOConnectCallScalarMethod(conn_, WujiCamStart, nullptr, 0, out, &n);
        if (error_) return close(), error_ == kIOReturnBusy ? "the camera is in use" : "the camera does not start";
        started_ = true;
        mach_vm_address_t at = 0;
        mach_vm_size_t size = 0;
        error_ = IOConnectMapMemory64(conn_, 0, mach_task_self(), &at, &size, kIOMapAnywhere | kIOMapReadOnly);
        if (error_) return close(), "no shared memory";
        base_ = reinterpret_cast<const uint8_t *>(static_cast<uintptr_t>(at));
        const wuji_cam_shared *s = shared();
        if (size < WUJI_CAM_BYTES || s->magic != WUJI_CAM_MAGIC || s->version != WUJI_CAM_VERSION || s->width != WUJI_CAM_WIDTH ||
            s->height != WUJI_CAM_HEIGHT || s->stride != WUJI_CAM_STRIDE || s->slots != WUJI_CAM_SLOTS ||
            s->slot_bytes != WUJI_CAM_SLOT_BYTES || s->data_offset != WUJI_CAM_DATA)
            return close(), "the kernel has another version of the camera's memory";
        return nullptr;
    }

    void close() {
        if (started_) IOConnectCallScalarMethod(conn_, WujiCamStop, nullptr, 0, nullptr, nullptr);
        if (base_) IOConnectUnmapMemory64(conn_, 0, mach_task_self(), reinterpret_cast<uintptr_t>(base_));
        if (conn_) IOServiceClose(conn_);
        started_ = false;
        base_ = nullptr;
        conn_ = 0;
    }

    enum Got { Frame, Nothing, Over };
    // out: sequence, slot, time_ns, frames lost since the start.
    Got wait(uint64_t last, uint32_t ms, uint64_t (&out)[4]) {
        const uint64_t in[2] = {last, ms};
        uint32_t n = 4;
        error_ = IOConnectCallScalarMethod(conn_, WujiCamWait, in, 2, out, &n);
        if (error_ == kIOReturnTimeout) return Nothing;
        // A frame that is not newer would make the caller spin.
        return error_ || n < 4 || out[0] <= last || out[1] >= WUJI_CAM_SLOTS ? Over : Frame;
    }

    bool expose(uint32_t *lines, uint32_t *gain) {
        const uint64_t in[2] = {*lines, *gain};
        uint64_t out[2] = {};
        uint32_t n = 2;
        if (IOConnectCallScalarMethod(conn_, WujiCamExpose, in, 2, out, &n) || n < 2) return false;
        *lines = static_cast<uint32_t>(out[0]);
        *gain = static_cast<uint32_t>(out[1]);
        return true;
    }

    bool stats(uint64_t (&out)[6]) {
        uint32_t n = 6;
        return !IOConnectCallScalarMethod(conn_, WujiCamStats, nullptr, 0, out, &n) && n == 6;
    }

    const wuji_cam_shared *shared() const { return reinterpret_cast<const wuji_cam_shared *>(base_); }
    const uint8_t *pixels(uint64_t slot) const { return base_ + WUJI_CAM_DATA + slot * WUJI_CAM_SLOT_BYTES; }
    kern_return_t error() const { return error_; }

  private:
    io_connect_t conn_ = 0;
    const uint8_t *base_ = nullptr;
    bool started_ = false;
    kern_return_t error_ = 0;
};

static inline uint64_t wujiNow() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// Runs the camera while sink.wanted(), starting it again every 2 s when it fails or has had no new frame for a second.
//   bool wanted()
//   bool convert(const wuji_convert &, const uint8_t *raw, uint32_t black, wuji_stats *)   into a picture of its own
//   void show(uint64_t time_ns, uint64_t lost)                                              that picture is good
//   void drop()                                                                             it is not
//   void say(const char *text, int error)
template <class Sink> static void wujiCameraRun(Sink &sink) {
    wuji_convert conv;
    wuji_convert_init(&conv);
    wuji_tune tune = {};
    while (sink.wanted()) {
        WujiCamera camera;
        const char *why = camera.open();
        tune.asked_lines = 0;
        uint64_t last = 0, good = wujiNow();
        while (!why && sink.wanted()) {
            uint64_t f[4] = {};
            const WujiCamera::Got got = camera.wait(last, 100, f);
            if (got == WujiCamera::Over) {
                why = "the stream is over";
            } else if (got == WujiCamera::Frame) {
                last = f[0];
                const wuji_cam_shared *shared = camera.shared();
                const wuji_cam_slot *slot = &shared->slot[f[1]];
                const uint32_t lines = slot->lines, gain = slot->gain;
                wuji_stats stats = {};
                if (wuji_cam_same(slot, last) && sink.convert(conv, camera.pixels(f[1]), shared->black, &stats)) {
                    if (wuji_cam_same(slot, last)) {
                        sink.show(f[2], f[3]);
                        good = wujiNow();
                        if (wuji_tune_due(&tune, lines, gain)) {
                            wuji_tune_white(&tune, &stats, &conv);
                            uint32_t to_lines, to_gain;
                            if (wuji_tune_exposure(&tune, &stats, shared, lines, gain, &to_lines, &to_gain) &&
                                camera.expose(&to_lines, &to_gain)) {
                                tune.asked_lines = to_lines;
                                tune.asked_gain = to_gain;
                            }
                        }
                    } else {
                        sink.drop();
                    }
                }
            }
            if (!why && wujiNow() - good > 1000000000ull) why = "no new frame for a second";
        }
        const int error = camera.error();
        uint64_t s[6];
        if (why && camera.shared() && camera.stats(s)) sink.say("the kernel's reason to stop (enum wuji_cam_end)", (int)s[3]);
        camera.close();
        if (why) sink.say(why, error);
        for (int i = 0; i < 20 && sink.wanted(); i++) usleep(100000);
    }
}

#endif
