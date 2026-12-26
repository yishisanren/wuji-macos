// SPDX-License-Identifier: BSD-2-Clause-Patent
// List cameras, or open one for 5 seconds and save the last frame as PNG.
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#include <crt_externs.h>
#include <dlfcn.h>
#include <spawn.h>

@interface Sink : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@end

@implementation Sink {
  @public
    long _frames;
    CMTime _first, _last;
    CVPixelBufferRef _image;
}
- (void)captureOutput:(AVCaptureOutput *)__unused output
    didOutputSampleBuffer:(CMSampleBufferRef)sb
           fromConnection:(AVCaptureConnection *)__unused connection {
    CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sb);
    if (!image) return;
    _last = CMSampleBufferGetPresentationTimeStamp(sb);
    if (_frames++ == 0) _first = _last;
    CVPixelBufferRelease(_image);
    _image = CVPixelBufferRetain(image);
}
@end

// TCC blames the responsible process, which from a root console is the console daemon (no usage string).
// Re-exec once as our own responsible process so the prompt uses this bundle's Info.plist.
static void becomeResponsible(char *argv[]) {
    if (getenv("CAMCHECK_CHILD")) return;
    int (*disclaim)(posix_spawnattr_t *, int) = dlsym(RTLD_DEFAULT, "responsibility_spawnattrs_setdisclaim");
    if (!disclaim) return;
    setenv("CAMCHECK_CHILD", "1", 1);
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETEXEC);
    disclaim(&attr, 1);
    const char *path = NSBundle.mainBundle.executablePath.fileSystemRepresentation;
    int rc = posix_spawn(NULL, path, NULL, &attr, argv, *_NSGetEnviron());
    fprintf(stderr, "re-exec failed: %s\n", strerror(rc));  // only reached on failure
}

static NSArray<AVCaptureDevice *> *cameras(void) {
    return [AVCaptureDeviceDiscoverySession
               discoverySessionWithDeviceTypes:@[ AVCaptureDeviceTypeBuiltInWideAngleCamera, AVCaptureDeviceTypeExternal ]
                                     mediaType:AVMediaTypeVideo
                                      position:AVCaptureDevicePositionUnspecified]
        .devices;
}

static void spin(double seconds) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

int main(int argc, char *argv[]) {
    if (argc != 1 && argc != 3) {
        fprintf(stderr, "usage: camcheck                      list cameras\n"
                        "       camcheck <name|id> <out.png>  capture 5 s, save last frame\n");
        return 2;
    }
    becomeResponsible(argv);
    @autoreleasepool {
        if (geteuid() == 0) fprintf(stderr, "warning: running as root; use sudo -u <console user>, or TCC cannot prompt\n");

        NSString *want = argc == 3 ? @(argv[1]) : nil;
        AVCaptureDevice *device = nil;
        // Extensions connect asynchronously: keep looking for 3 s.
        for (int i = 0; i < 30 && !device; i++) {
            for (AVCaptureDevice *d in cameras())
                if ([d.localizedName isEqual:want] || [d.uniqueID isEqual:want]) device = d;
            if (!device) spin(0.1);
        }
        NSArray<AVCaptureDevice *> *all = cameras();
        printf("cameras: %lu\n", (unsigned long)all.count);
        for (AVCaptureDevice *d in all)
            printf("  \"%s\" id=%s type=%s model=%s\n", d.localizedName.UTF8String, d.uniqueID.UTF8String,
                   d.deviceType.UTF8String, d.modelID.UTF8String);
        if (!want) return 0;
        if (!device) {
            fprintf(stderr, "FAIL: camera \"%s\" not found\n", argv[1]);
            return 1;
        }

        dispatch_semaphore_t answered = dispatch_semaphore_create(0);
        __block BOOL granted = NO;
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo
                                 completionHandler:^(BOOL ok) {
                                     granted = ok;
                                     dispatch_semaphore_signal(answered);
                                 }];
        long timedOut = dispatch_semaphore_wait(answered, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC));
        if (timedOut || !granted) {
            fprintf(stderr, "FAIL: camera access %s (TCC)\n", timedOut ? "not answered in 120 s" : "denied");
            return 1;
        }

        NSError *err = nil;
        AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&err];
        AVCaptureSession *session = [AVCaptureSession new];
        AVCaptureVideoDataOutput *output = [AVCaptureVideoDataOutput new];
        output.videoSettings = @{(id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)};
        Sink *sink = [Sink new];
        dispatch_queue_t queue = dispatch_queue_create("camcheck", DISPATCH_QUEUE_SERIAL);
        [output setSampleBufferDelegate:sink queue:queue];
        if (!input || ![session canAddInput:input] || ![session canAddOutput:output]) {
            fprintf(stderr, "FAIL: cannot open camera: %s\n", err.description.UTF8String ?: "session refused it");
            return 1;
        }
        [session addInput:input];
        [session addOutput:output];
        [NSNotificationCenter.defaultCenter addObserverForName:AVCaptureSessionRuntimeErrorNotification
                                                        object:session
                                                         queue:nil
                                                    usingBlock:^(NSNotification *n) {
                                                        fprintf(stderr, "session error: %s\n", n.userInfo.description.UTF8String);
                                                    }];
        [session startRunning];
        spin(5);
        [session stopRunning];
        dispatch_sync(queue, ^{
                      });  // let the last callback finish

        if (!sink->_image) {
            fprintf(stderr, "FAIL: opened \"%s\" but got no frames in 5 s\n", argv[1]);
            return 1;
        }
        double seconds = CMTimeGetSeconds(CMTimeSubtract(sink->_last, sink->_first));
        printf("frames: %ld  size: %zux%zu  average fps: %.2f\n", sink->_frames, CVPixelBufferGetWidth(sink->_image),
               CVPixelBufferGetHeight(sink->_image), seconds > 0 ? (sink->_frames - 1) / seconds : 0);

        // Software renderer: do not depend on the tablet's GPU driver.
        CIContext *ci = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer : @YES}];
        CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        BOOL saved = [ci writePNGRepresentationOfImage:[CIImage imageWithCVPixelBuffer:sink->_image]
                                                 toURL:[NSURL fileURLWithPath:@(argv[2])]
                                                format:kCIFormatRGBA8
                                            colorSpace:srgb
                                               options:@{}
                                                 error:&err];
        CGColorSpaceRelease(srgb);
        if (!saved) {
            fprintf(stderr, "FAIL: cannot write %s: %s\n", argv[2], err.description.UTF8String);
            return 1;
        }
        printf("saved: %s\nPASS\n", argv[2]);
    }
    return 0;
}
