// SPDX-License-Identifier: BSD-2-Clause-Patent
// CoreMediaIO camera extension: the tablet's front camera, 1280x720 420v 30 fps, from the kernel service in WujiCameraProto.h.
// Derived from OPDCameraExtension.mm (OPPO Pad Mini Native macOS Port contributors), see LICENSE.

#import <CoreMedia/CoreMedia.h>
#import <CoreMediaIO/CoreMediaIO.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <IOKit/audio/IOAudioTypes.h>
#import <os/log.h>

#include <atomic>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <set>
#include <sys/sysctl.h>

#include "WujiCameraClient.h"
#include "WujiCameraNotice.h"
#include "WujiCameraPpm.h"

static NSString *const kIdentifier = @"org.unixnu.wuji-camera";
static NSString *const kCameraName = @"前置摄像头";
static constexpr size_t kWidth = 1280, kHeight = 720;
static constexpr int32_t kFps = 30;
// Clockwise degrees from the sensor's picture to an upright one, with macOS in landscape as setup.sh sets it (display rotation 90,
// the tablet's left edge up). Android names 270 for this camera with the tablet upright (out/android-facts-2/camera.txt, device tree roll
// 0x10e); turning the tablet 90 clockwise leaves 180. The first real
// frame (out/macos-boot-53/front.raw.gz, tablet lying down) agrees: turned so, the lamps on the wall stand on their bracket.
static constexpr uint32_t kTurn = 180;
static_assert(kWidth == WUJI_OUT_W && kHeight == WUJI_OUT_H);

// The same for how the tablet is held now; not known (-1): as before.
static uint32_t turnNow(uint32_t before) {
    int held = -1;
    size_t size = sizeof held;
    if (sysctlbyname("kern.wuji_orientation", &held, &size, nullptr, 0)) return before;
    return held >= 0 && held < 360 && held % 90 == 0 ? (kTurn + 90 + 360 - held) % 360 : before;
}

static os_log_t gLog = os_log_create("org.unixnu.wuji-camera", "extension");

static CVPixelBufferPoolRef createPool() {
    NSDictionary *attrs = @{
        (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        (id)kCVPixelBufferWidthKey : @(kWidth),
        (id)kCVPixelBufferHeightKey : @(kHeight),
        (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
    };
    CVPixelBufferPoolRef pool = nullptr;
    CVPixelBufferPoolCreate(nullptr, nullptr, (__bridge CFDictionaryRef)attrs, &pool);
    return pool;
}

// A new picture; fill(y, yStride, uv, uvStride) draws it, or returns false.
template <class Fill> static CVPixelBufferRef copyPicture(CVPixelBufferPoolRef pool, Fill fill) {
    CVPixelBufferRef pb = nullptr;
    if (!pool || CVPixelBufferPoolCreatePixelBuffer(nullptr, pool, &pb) != kCVReturnSuccess) return nullptr;
    bool ok = false;
    if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
        ok = fill(static_cast<uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pb, 0)), CVPixelBufferGetBytesPerRowOfPlane(pb, 0),
                  static_cast<uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pb, 1)), CVPixelBufferGetBytesPerRowOfPlane(pb, 1));
        CVPixelBufferUnlockBaseAddress(pb, 0);
    }
    if (!ok) {
        CVPixelBufferRelease(pb);
        return nullptr;
    }
    CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2,
                          kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
                          kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2,
                          kCVAttachmentMode_ShouldPropagate);
    return pb;
}

static CVPixelBufferRef copyConverted(CVPixelBufferPoolRef pool, const wuji_convert &conv, const uint8_t *raw, uint32_t black,
                                      uint32_t turn, wuji_stats *stats) {
    return copyPicture(pool, [&](uint8_t *y, size_t yStride, uint8_t *uv, size_t uvStride) {
        return wuji_convert_frame(&conv, raw, black, turn, y, yStride, uv, uvStride, stats);
    });
}

static CVPixelBufferRef copyNotice(CVPixelBufferPoolRef pool) {
    return copyPicture(pool, [](uint8_t *y, size_t yStride, uint8_t *uv, size_t uvStride) {
        wuji_notice(y, yStride, uv, uvStride);
        return true;
    });
}

@interface WujiStreamSource : NSObject <CMIOExtensionStreamSource>
@property(nonatomic, readonly) CMIOExtensionStream *stream;
- (BOOL)isRun:(uint64_t)run;
- (uint32_t)turn;
- (void)send:(CVPixelBufferRef)pb time:(uint64_t)ns notice:(BOOL)notice run:(uint64_t)run;
@end

// Between wujiCameraRun and the stream, for one run (from the first client to the last).
struct StreamSink {
    WujiStreamSource *source;
    uint64_t run;
    CVPixelBufferPoolRef pool;
    CVPixelBufferRef picture;
    bool wanted() { return [source isRun:run]; }
    bool convert(const wuji_convert &conv, const uint8_t *raw, uint32_t black, wuji_stats *stats) {
        picture = copyConverted(pool, conv, raw, black, [source turn], stats);
        return picture != nullptr;
    }
    void show(uint64_t ns, uint64_t) {
        @autoreleasepool {
            [source send:picture time:ns notice:NO run:run];
        }
        drop();
    }
    void drop() {
        CVPixelBufferRelease(picture);
        picture = nullptr;
    }
    void say(const char *text, int error) { os_log_error(gLog, "%{public}s (0x%x)", text, error); }
};

@implementation WujiStreamSource {
    NSArray<CMIOExtensionStreamFormat *> *_formats;
    CVPixelBufferPoolRef _pool;
    dispatch_queue_t _queue, _noticeQueue;
    dispatch_source_t _noticeTimer;
    std::mutex _mu;                      // starting and stopping
    int _startCount;
    std::atomic<uint64_t> _run;          // changes with every start and stop
    std::atomic<uint64_t> _lastFrame;    // when the camera's last picture went out, or the start
    std::atomic<uint32_t> _turn;
    uint64_t _lookedAt;                  // for _turn; only on _noticeQueue
    std::mutex _sendMu;
    uint64_t _lastTime;
    CVPixelBufferRef _notice;            // only on _noticeQueue
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _turn = kTurn;
    _pool = createPool();
    _queue = dispatch_queue_create(
        "org.unixnu.wuji-camera.frames",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    _noticeQueue = dispatch_queue_create("org.unixnu.wuji-camera.notice", DISPATCH_QUEUE_SERIAL);

    NSDictionary *ext = @{
        (id)kCVImageBufferColorPrimariesKey : (id)kCVImageBufferColorPrimaries_ITU_R_709_2,
        (id)kCVImageBufferTransferFunctionKey : (id)kCVImageBufferTransferFunction_ITU_R_709_2,
        (id)kCVImageBufferYCbCrMatrixKey : (id)kCVImageBufferYCbCrMatrix_ITU_R_709_2,
    };
    CMVideoFormatDescriptionRef fd = nullptr;
    if (!_pool || CMVideoFormatDescriptionCreate(nullptr, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kWidth,
                                                 kHeight, (__bridge CFDictionaryRef)ext, &fd) != noErr) {
        return nil;
    }
    const CMTime dur = CMTimeMake(1, kFps);
    _formats = @[ [[CMIOExtensionStreamFormat alloc] initWithFormatDescription:fd
                                                              maxFrameDuration:dur
                                                              minFrameDuration:dur
                                                           validFrameDurations:nil] ];
    CFRelease(fd);
    _stream = [[CMIOExtensionStream alloc]
        initWithLocalizedName:kCameraName
                     streamID:[[NSUUID alloc] initWithUUIDString:@"7B0E5C1A-3D52-4E0B-9A57-2C6D8F1E4A11"]
                    direction:CMIOExtensionStreamDirectionSource
                    clockType:CMIOExtensionStreamClockTypeHostTime
                       source:self];
    return self;
}

- (NSArray<CMIOExtensionStreamFormat *> *)formats {
    return _formats;
}

- (NSSet<CMIOExtensionProperty> *)availableProperties {
    return [NSSet
        setWithObjects:CMIOExtensionPropertyStreamActiveFormatIndex, CMIOExtensionPropertyStreamFrameDuration, nil];
}

- (CMIOExtensionStreamProperties *)streamPropertiesForProperties:(NSSet<CMIOExtensionProperty> *)properties
                                                           error:(NSError **)__unused error {
    CMIOExtensionStreamProperties *props = [CMIOExtensionStreamProperties streamPropertiesWithDictionary:@{}];
    if ([properties containsObject:CMIOExtensionPropertyStreamActiveFormatIndex]) props.activeFormatIndex = @0;
    if ([properties containsObject:CMIOExtensionPropertyStreamFrameDuration]) {
        props.frameDuration = CFBridgingRelease(CMTimeCopyAsDictionary(CMTimeMake(1, kFps), nullptr));
    }
    return props;
}

// Single format and frame rate: nothing to change.
- (BOOL)setStreamProperties:(CMIOExtensionStreamProperties *)__unused properties error:(NSError **)__unused error {
    return YES;
}

// The framework does the client's TCC camera check before asking this.
- (BOOL)authorizedToStartStreamForClient:(CMIOExtensionClient *)__unused client {
    return YES;
}

- (BOOL)isRun:(uint64_t)run {
    return _run == run;
}

- (uint32_t)turn {
    return _turn;
}

- (void)send:(CVPixelBufferRef)pb time:(uint64_t)ns notice:(BOOL)notice run:(uint64_t)run {
    std::lock_guard<std::mutex> lk(_sendMu);
    const uint64_t now = wujiNow();
    if (_run != run || (notice && now - _lastFrame < NSEC_PER_SEC)) return;
    if (!notice) _lastFrame = now;
    // Clients want time to go forward, whatever the kernel says.
    if (ns > now || now - ns > NSEC_PER_SEC) ns = now;
    if (ns <= _lastTime) ns = _lastTime + 1;
    _lastTime = ns;
    CMVideoFormatDescriptionRef fd = nullptr;
    CMSampleBufferRef sb = nullptr;
    CMSampleTimingInfo timing = {CMTimeMake(1, kFps), CMTimeMake(static_cast<int64_t>(ns), NSEC_PER_SEC), kCMTimeInvalid};
    if (CMVideoFormatDescriptionCreateForImageBuffer(nullptr, pb, &fd) == noErr &&
        CMSampleBufferCreateReadyWithImageBuffer(nullptr, pb, fd, &timing, &sb) == noErr) {
        [_stream sendSampleBuffer:sb discontinuity:CMIOExtensionStreamDiscontinuityFlagNone hostTimeInNanoseconds:ns];
    }
    if (sb) CFRelease(sb);
    if (fd) CFRelease(fd);
}

// Neither starting nor stopping waits for the camera: both may take seconds, and the client's queue is not ours to block.
- (BOOL)startStreamAndReturnError:(NSError **)__unused error {
    std::lock_guard<std::mutex> lk(_mu);
    if (_startCount++ > 0) return YES;
    const uint64_t run = ++_run;
    _lastFrame = wujiNow();
    _turn = turnNow(_turn);
    dispatch_async(_queue, ^{
        StreamSink sink = {self, run, self->_pool, nullptr};
        wujiCameraRun(sink);
    });
    // Apart from the loop above, which may be waiting in the kernel. Sends nothing while the camera's pictures come. Once a second it looks
    // how the tablet is held.
    _noticeTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _noticeQueue);
    dispatch_source_set_timer(_noticeTimer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 10, NSEC_PER_SEC / 100);
    dispatch_source_set_event_handler(_noticeTimer, ^{
        const uint64_t now = wujiNow();
        if (now - self->_lookedAt >= NSEC_PER_SEC) {
            self->_lookedAt = now;
            self->_turn = turnNow(self->_turn);
        }
        if (now - self->_lastFrame < NSEC_PER_SEC) return;
        if (!self->_notice) self->_notice = copyNotice(self->_pool);
        if (self->_notice) [self send:self->_notice time:wujiNow() notice:YES run:run];
    });
    dispatch_resume(_noticeTimer);
    os_log(gLog, "stream started");
    return YES;
}

- (BOOL)stopStreamAndReturnError:(NSError **)__unused error {
    std::lock_guard<std::mutex> lk(_mu);
    if (_startCount == 0 || --_startCount > 0) return YES;
    ++_run;                              // the loop sees it within 0.1 s and turns the camera off
    dispatch_source_cancel(_noticeTimer);
    _noticeTimer = nil;
    os_log(gLog, "stream stopped");
    return YES;
}

@end

@interface WujiDeviceSource : NSObject <CMIOExtensionDeviceSource>
@property(nonatomic, readonly) CMIOExtensionDevice *device;
@end

@implementation WujiDeviceSource {
    WujiStreamSource *_streamSource;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    // legacyDeviceID becomes AVCaptureDevice.uniqueID, which can be typed on an ASCII-only console.
    _device = [[CMIOExtensionDevice alloc]
        initWithLocalizedName:kCameraName
                     deviceID:[[NSUUID alloc] initWithUUIDString:@"7B0E5C1A-3D52-4E0B-9A57-2C6D8F1E4A01"]
               legacyDeviceID:kIdentifier
                       source:self];
    _streamSource = [[WujiStreamSource alloc] init];
    NSError *err = nil;
    if (!_streamSource || ![_device addStream:_streamSource.stream error:&err]) {
        os_log_error(gLog, "addStream failed: %{public}@", err);
        return nil;
    }
    return self;
}

- (NSSet<CMIOExtensionProperty> *)availableProperties {
    return [NSSet setWithObjects:CMIOExtensionPropertyDeviceModel, CMIOExtensionPropertyDeviceTransportType,
                                 CMIOExtensionPropertyDeviceCanBeDefaultInputDevice, nil];
}

- (CMIOExtensionDeviceProperties *)devicePropertiesForProperties:(NSSet<CMIOExtensionProperty> *)properties
                                                           error:(NSError **)__unused error {
    CMIOExtensionDeviceProperties *props = [CMIOExtensionDeviceProperties devicePropertiesWithDictionary:@{}];
    if ([properties containsObject:CMIOExtensionPropertyDeviceModel]) props.model = @"SC820CS";
    if ([properties containsObject:CMIOExtensionPropertyDeviceTransportType]) {
        props.transportType = @(kIOAudioDeviceTransportTypeBuiltIn);
    }
    if ([properties containsObject:CMIOExtensionPropertyDeviceCanBeDefaultInputDevice]) {
        [props setPropertyState:[CMIOExtensionPropertyState propertyStateWithValue:@YES]
                    forProperty:CMIOExtensionPropertyDeviceCanBeDefaultInputDevice];
    }
    return props;
}

- (BOOL)setDeviceProperties:(CMIOExtensionDeviceProperties *)__unused properties error:(NSError **)__unused error {
    return YES;
}

@end

@interface WujiProviderSource : NSObject <CMIOExtensionProviderSource>
@property(nonatomic, readonly) CMIOExtensionProvider *provider;
@end

@implementation WujiProviderSource {
    WujiDeviceSource *_front;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _provider = [[CMIOExtensionProvider alloc]
        initWithSource:self
           clientQueue:dispatch_queue_create("org.unixnu.wuji-camera.client", DISPATCH_QUEUE_SERIAL)];
    _front = [[WujiDeviceSource alloc] init];
    NSError *err = nil;
    if (!_front || ![_provider addDevice:_front.device error:&err]) {
        os_log_error(gLog, "addDevice failed: %{public}@", err);
        return nil;
    }
    return self;
}

- (BOOL)connectClient:(CMIOExtensionClient *)client error:(NSError **)__unused error {
    os_log(gLog, "client connected: %{public}@ pid %d", client.signingID, client.pid);
    return YES;
}

- (void)disconnectClient:(CMIOExtensionClient *)client {
    os_log(gLog, "client disconnected: %{public}@ pid %d", client.signingID, client.pid);
}

- (NSSet<CMIOExtensionProperty> *)availableProperties {
    return [NSSet
        setWithObjects:CMIOExtensionPropertyProviderName, CMIOExtensionPropertyProviderManufacturer, nil];
}

- (CMIOExtensionProviderProperties *)providerPropertiesForProperties:(NSSet<CMIOExtensionProperty> *)properties
                                                               error:(NSError **)__unused error {
    CMIOExtensionProviderProperties *props =
        [CMIOExtensionProviderProperties providerPropertiesWithDictionary:@{}];
    if ([properties containsObject:CMIOExtensionPropertyProviderName]) props.name = @"Wuji Camera";
    if ([properties containsObject:CMIOExtensionPropertyProviderManufacturer]) props.manufacturer = @"UniXNU";
    return props;
}

- (BOOL)setProviderProperties:(CMIOExtensionProviderProperties *)__unused properties
                        error:(NSError **)__unused error {
    return YES;
}

@end

// Without the kernel: ten made-up sensor frames and the notice.
static int runSelfTest() {
    CVPixelBufferPoolRef pool = createPool();
    static uint8_t raw[static_cast<size_t>(WUJI_CAM_STRIDE) * WUJI_CAM_HEIGHT];
    wuji_convert conv;
    wuji_convert_init(&conv);
    std::set<uint64_t> sums;
    for (uint64_t i = 0; i < 11; ++i) {
        for (size_t row = 0; row < WUJI_CAM_HEIGHT; ++row)
            for (size_t x = 0; x < WUJI_CAM_STRIDE; ++x) raw[row * WUJI_CAM_STRIDE + x] = static_cast<uint8_t>((x / 20 + row / 16 + i * 8) & 255);
        const uint64_t before = wujiNow();
        CVPixelBufferRef pb = i < 10 ? copyConverted(pool, conv, raw, WUJI_CAM_BLACK, kTurn, nullptr) : copyNotice(pool);
        const double ms = (wujiNow() - before) / 1e6;
        if (!pb) {
            fprintf(stderr, "selftest FAIL: frame %llu not created\n", i);
            return 1;
        }
        CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        uint64_t sum = 0xcbf29ce484222325ULL;  // FNV-1a over visible pixels, stride padding excluded
        for (size_t plane = 0; plane < 2; ++plane) {
            const uint8_t *base = static_cast<uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pb, plane));
            const size_t stride = CVPixelBufferGetBytesPerRowOfPlane(pb, plane);
            for (size_t row = 0; row < CVPixelBufferGetHeightOfPlane(pb, plane); ++row)
                for (size_t x = 0; x < kWidth; ++x) sum = (sum ^ base[row * stride + x]) * 0x100000001b3ULL;
        }
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        const size_t w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb);
        printf("frame %llu %zux%zu 420v fnv1a=%016llx %.1f ms\n", i, w, h, sum, ms);
        CVPixelBufferRelease(pb);
        if (w != kWidth || h != kHeight || !sums.insert(sum).second) {
            fprintf(stderr, "selftest FAIL: wrong size or repeated frame\n");
            return 1;
        }
    }
    CVPixelBufferPoolRelease(pool);
    puts("selftest PASS");
    return 0;
}

// The kernel's service without the camera system: 30 frames, the first one saved.
struct TestSink {
    const char *path;
    CVPixelBufferPoolRef pool;
    uint64_t begin = wujiNow(), first = 0, last = 0, lost = 0, light = 0;
    double ms = 0, worst = 0;
    int converted = 0, shown = 0, torn = 0;
    bool saved = false;
    CVPixelBufferRef picture = nullptr;

    bool wanted() { return shown < 30 && wujiNow() - begin < 15 * NSEC_PER_SEC; }
    bool convert(const wuji_convert &conv, const uint8_t *raw, uint32_t black, wuji_stats *stats) {
        const uint64_t before = wujiNow();
        picture = copyConverted(pool, conv, raw, black, turnNow(kTurn), stats);
        const double took = (wujiNow() - before) / 1e6;
        converted++;
        ms += took;
        if (took > worst) worst = took;
        return picture != nullptr;
    }
    void show(uint64_t ns, uint64_t lostSoFar) {
        if (!shown++) first = ns;
        last = ns;
        lost = lostSoFar;
        CVPixelBufferLockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
        const uint8_t *y = static_cast<uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(picture, 0));
        const size_t stride = CVPixelBufferGetBytesPerRowOfPlane(picture, 0);
        uint64_t sum = 0;
        for (size_t row = 0; row < kHeight; ++row)
            for (size_t x = 0; x < kWidth; ++x) sum += y[row * stride + x];
        light += sum / (kWidth * kHeight);
        if (shown == 1)
            saved = wuji_write_ppm(path, y, stride, static_cast<uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(picture, 1)),
                                   CVPixelBufferGetBytesPerRowOfPlane(picture, 1));
        CVPixelBufferUnlockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
        CVPixelBufferRelease(picture);
        picture = nullptr;
    }
    void drop() {
        torn++;
        CVPixelBufferRelease(picture);
        picture = nullptr;
    }
    void say(const char *text, int error) { fprintf(stderr, "%s (0x%x)\n", text, error); }
};

static int runKernelTest(const char *path) {
    TestSink sink = {path, createPool()};
    if (!sink.pool) return 1;
    wujiCameraRun(sink);
    const double seconds = (sink.last - sink.first) / 1e9, fps = seconds > 0 ? (sink.shown - 1) / seconds : 0;
    printf("frames: %d  fps: %.2f  lost: %llu  overwritten while reading: %d\n", sink.shown, fps, sink.lost, sink.torn);
    if (sink.shown)
        printf("mean brightness (Y, 16 to 235): %llu  conversion: %.1f ms, at most %.1f ms\n", sink.light / sink.shown, sink.ms / sink.converted,
               sink.worst);
    if (sink.saved) printf("first frame: %s\n", path);
    const bool good = sink.shown == 30 && sink.saved && fps >= 24;
    puts(good ? "kerneltest PASS" : "kerneltest FAIL");
    return !good;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc > 1 && strcmp(argv[1], "--selftest") == 0) return runSelfTest();
        if (argc > 2 && strcmp(argv[1], "--kerneltest") == 0) return runKernelTest(argv[2]);
        os_log(gLog, "starting");
        WujiProviderSource *source = [[WujiProviderSource alloc] init];
        if (!source) return 1;
        [CMIOExtensionProvider startServiceWithProvider:source.provider];
        CFRunLoopRun();
    }
    return 0;
}
