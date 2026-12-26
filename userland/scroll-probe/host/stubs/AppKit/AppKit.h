// The declarations scroll-probe.m uses, by hand from Apple's documentation, for syntax.sh only. Nothing here is Apple's file.
#pragma once
#include <limits.h>
#include <math.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
typedef signed char BOOL;
#define YES __objc_yes
#define NO __objc_no
#define nil ((id)0)
typedef unsigned char Boolean;
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef unsigned short unichar;
typedef double CGFloat;
typedef long CFIndex;
typedef const void *CFTypeRef;
typedef const struct __CFAllocator *CFAllocatorRef;
typedef const struct __attribute__((objc_bridge(NSArray))) __CFArray *CFArrayRef;
typedef const struct __attribute__((objc_bridge(NSDictionary))) __CFDictionary *CFDictionaryRef;
typedef const struct __attribute__((objc_bridge(NSString))) __CFString *CFStringRef;
typedef struct __CFRunLoop *CFRunLoopRef;
#define CFSTR(S) ((CFStringRef)__builtin___CFStringMakeConstantString(S))
extern const CFAllocatorRef kCFAllocatorDefault;
extern const CFStringRef kCFRunLoopDefaultMode, kCFPreferencesAnyApplication;
CFRunLoopRef CFRunLoopGetMain(void);
int32_t CFRunLoopRunInMode(CFStringRef mode, double seconds, Boolean returnAfterSourceHandled);
CFIndex CFArrayGetCount(CFArrayRef a);
const void *CFArrayGetValueAtIndex(CFArrayRef a, CFIndex i);
void CFRelease(CFTypeRef x);
CFTypeRef CFPreferencesCopyAppValue(CFStringRef key, CFStringRef application) __attribute__((cf_returns_retained));
static inline id CFBridgingRelease(CFTypeRef __attribute__((cf_consumed)) x) {return (__bridge_transfer id)x;}
#define MIN(A, B) ({__typeof__(A) a_ = (A); __typeof__(B) b_ = (B); a_ < b_ ? a_ : b_;})
#define MAX(A, B) ({__typeof__(A) a_ = (A); __typeof__(B) b_ = (B); a_ < b_ ? b_ : a_;})

typedef struct {CGFloat x, y;} CGPoint;
typedef struct {CGFloat width, height;} CGSize;
typedef struct {CGPoint origin; CGSize size;} CGRect;
typedef CGPoint NSPoint;
typedef CGRect NSRect;
typedef struct {NSUInteger location, length;} NSRange;
static inline CGPoint CGPointMake(CGFloat x, CGFloat y) {return (CGPoint){x, y};}
static inline NSPoint NSMakePoint(CGFloat x, CGFloat y) {return (NSPoint){x, y};}
static inline NSRect NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {return (NSRect){{x, y}, {w, h}};}
static inline NSRange NSMakeRange(NSUInteger l, NSUInteger n) {return (NSRange){l, n};}
CGFloat NSMidX(NSRect r);
CGFloat NSMidY(NSRect r);
BOOL NSPointInRect(NSPoint p, NSRect r);
typedef int32_t CGError;
enum {kCGErrorSuccess = 0};
typedef uint32_t CGDirectDisplayID, CGWindowID, CGWindowListOption;
enum {kCGWindowListOptionOnScreenOnly = 1, kCGWindowListOptionIncludingWindow = 8, kCGNullWindowID = 0};
extern const CFStringRef kCGWindowOwnerPID, kCGWindowOwnerName, kCGWindowLayer;
#define kCGSessionOnConsoleKey CFSTR("kCGSSessionOnConsoleKey")
#define kCGSessionLoginDoneKey CFSTR("kCGSessionLoginDoneKey")
#define kCGSessionUserIDKey CFSTR("kCGSSessionUserIDKey")
CFDictionaryRef CGSessionCopyCurrentDictionary(void) __attribute__((cf_returns_retained));
CFArrayRef CGWindowListCopyWindowInfo(CGWindowListOption option, CGWindowID relative) __attribute__((cf_returns_retained));
CGDirectDisplayID CGMainDisplayID(void);
CGRect CGDisplayBounds(CGDirectDisplayID d);
double CGDisplayRotation(CGDirectDisplayID d);
CGError CGGetOnlineDisplayList(uint32_t max, CGDirectDisplayID *displays, uint32_t *count);
CGError CGWarpMouseCursorPosition(CGPoint p);
CGError CGAssociateMouseAndMouseCursorPosition(Boolean connected);
bool CGCursorIsVisible(void) __attribute__((deprecated));
typedef struct __CGEvent *CGEventRef;
CGEventRef CGEventCreate(void *source);
CGPoint CGEventGetLocation(CGEventRef e);

@class NSString;
@protocol NSObject
- (BOOL)isEqual:(id)other;
- (BOOL)respondsToSelector:(SEL)s;
@end
@protocol NSCopying
@end
typedef struct {unsigned long state; id __unsafe_unretained *itemsPtr; unsigned long *mutationsPtr; unsigned long extra[5];} NSFastEnumerationState;
@protocol NSFastEnumeration
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id __unsafe_unretained [])o count:(NSUInteger)n;
@end
__attribute__((objc_root_class)) @interface NSObject <NSObject>
+ (instancetype)alloc;
- (instancetype)init;
@end
@interface NSString : NSObject <NSCopying>
@property (readonly) NSUInteger length;
@property (readonly) const char *UTF8String;
@property (readonly) NSString *lowercaseString, *pathExtension, *stringByDeletingLastPathComponent, *lastPathComponent;
@property (readonly) BOOL boolValue;
@property (readonly) int intValue;
+ (instancetype)stringWithUTF8String:(const char *)s;
+ (instancetype)stringWithFormat:(NSString *)f, ... __attribute__((format(__NSString__, 1, 2)));
- (unichar)characterAtIndex:(NSUInteger)i;
- (BOOL)hasPrefix:(NSString *)s;
- (BOOL)isEqualToString:(NSString *)s;
- (NSString *)substringFromIndex:(NSUInteger)i;
- (NSString *)stringByAppendingPathComponent:(NSString *)s;
@end
@interface NSConstantString : NSString
@end
@interface NSMutableString : NSString
+ (instancetype)string;
- (void)appendFormat:(NSString *)f, ... __attribute__((format(__NSString__, 1, 2)));
@end
@interface NSNumber : NSObject <NSCopying>
@property (readonly) int intValue;
@property (readonly) double doubleValue;
@property (readonly) BOOL boolValue;
+ (NSNumber *)numberWithInt:(int)v;
+ (NSNumber *)numberWithUnsignedInt:(unsigned)v;
+ (NSNumber *)numberWithBool:(BOOL)v;
+ (NSNumber *)numberWithDouble:(double)v;
@end
@interface NSData : NSObject
+ (instancetype)dataWithBytes:(const void *)b length:(NSUInteger)n;
@end
@interface NSArray<__covariant T> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly) T firstObject;
+ (instancetype)arrayWithObjects:(const T [])o count:(NSUInteger)n;
- (BOOL)containsObject:(T)o;
@end
@interface NSDictionary<__covariant K, __covariant V> : NSObject <NSFastEnumeration>
+ (instancetype)dictionaryWithObjects:(const V [])o forKeys:(const K<NSCopying> [])k count:(NSUInteger)n;
- (V)objectForKey:(K)k;
- (V)objectForKeyedSubscript:(K)k;
@end
@interface NSMutableDictionary<K, V> : NSDictionary<K, V>
+ (instancetype)dictionary;
- (void)setObject:(V)o forKeyedSubscript:(K<NSCopying>)k;
@end
@interface NSMutableOrderedSet<T> : NSObject <NSFastEnumeration>
+ (instancetype)orderedSet;
- (void)addObject:(T)o;
@end
@interface NSBundle : NSObject
@property (readonly) NSString *bundleIdentifier;
+ (instancetype)bundleWithPath:(NSString *)p;
@end
@interface NSFileManager : NSObject
@property (class, readonly) NSFileManager *defaultManager;
- (BOOL)fileExistsAtPath:(NSString *)p;
@end

typedef enum : NSInteger {NSApplicationActivationPolicyRegular, NSApplicationActivationPolicyAccessory, NSApplicationActivationPolicyProhibited} NSApplicationActivationPolicy;
typedef enum : NSUInteger {NSEventTypeLeftMouseDown = 1, NSEventTypeLeftMouseUp, NSEventTypeRightMouseDown, NSEventTypeMouseMoved = 5, NSEventTypeLeftMouseDragged,
    NSEventTypeScrollWheel = 22} NSEventType;
typedef enum : unsigned long long {NSEventMaskAny = ~0ull} NSEventMask;
typedef enum : NSUInteger {NSEventPhaseNone} NSEventPhase;
typedef enum : NSUInteger {NSWindowStyleMaskBorderless = 0, NSWindowStyleMaskTitled = 1} NSWindowStyleMask;
typedef enum : NSUInteger {NSBackingStoreBuffered = 2} NSBackingStoreType;
typedef enum : NSInteger {NSTextAlignmentCenter = 1} NSTextAlignment;
typedef enum : NSInteger {NSScrollerStyleLegacy, NSScrollerStyleOverlay} NSScrollerStyle;
@interface NSColor : NSObject
@property (class, readonly) NSColor *darkGrayColor, *whiteColor;
@end
@interface NSFont : NSObject
+ (NSFont *)systemFontOfSize:(CGFloat)s;
@end
@interface NSScreen : NSObject
@property (class, readonly) NSScreen *mainScreen;
@property (readonly) NSRect frame;
@end
@interface NSView : NSObject
@property NSRect frame, bounds;
- (void)addSubview:(NSView *)v;
- (void)layoutSubtreeIfNeeded;
- (BOOL)scrollPoint:(NSPoint)p;
@end
@interface NSTextField : NSView
@property (copy) NSString *stringValue;
@property (strong) NSFont *font;
@property (copy) NSColor *textColor;
@property NSTextAlignment alignment;
+ (instancetype)wrappingLabelWithString:(NSString *)s;
@end
@interface NSClipView : NSView
@end
@interface NSScroller : NSView
@property (class, readonly) NSScrollerStyle preferredScrollerStyle;
@end
@interface NSScrollView : NSView
@property (strong) NSView *documentView;
@property (strong) NSClipView *contentView;
@property CGFloat verticalLineScroll;
@end
@interface NSTextView : NSView
@property (copy) NSString *string;
@property (strong) NSFont *font;
@property NSRange selectedRange;
@property BOOL automaticSpellingCorrectionEnabled, automaticTextReplacementEnabled, automaticTextCompletionEnabled;
+ (NSScrollView *)scrollableTextView;
@end
@interface NSWindow : NSObject
@property (copy) NSColor *backgroundColor;
@property (strong) NSView *contentView;
@property (readonly) NSRect frame;
@property (readonly) NSInteger windowNumber;
@property BOOL acceptsMouseMovedEvents;
- (instancetype)initWithContentRect:(NSRect)r styleMask:(NSWindowStyleMask)s backing:(NSBackingStoreType)b defer:(BOOL)d;
- (void)makeKeyAndOrderFront:(id)sender;
- (void)orderFrontRegardless;
- (void)orderOut:(id)sender;
- (BOOL)makeFirstResponder:(id)r;
+ (NSInteger)windowNumberAtPoint:(NSPoint)p belowWindowWithWindowNumber:(NSInteger)n;
@end
@interface NSEvent : NSObject
@property (class, readonly) NSPoint mouseLocation;
@property (readonly) NSEventType type;
@property (readonly, weak) NSWindow *window;
@property (readonly) CGFloat scrollingDeltaX, scrollingDeltaY;
@property (readonly) BOOL hasPreciseScrollingDeltas;
@property (readonly) NSEventPhase phase, momentumPhase;
@property (readonly) CGEventRef CGEvent;
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)m handler:(NSEvent *(^)(NSEvent *e))h;
@end
@interface NSApplication : NSObject
@property (class, readonly, strong) NSApplication *sharedApplication;
@property (readonly, getter=isActive) BOOL active;
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)p;
- (void)activateIgnoringOtherApps:(BOOL)y;
- (void)run;
@end
extern NSApplication *NSApp;
@interface NSRunningApplication : NSObject
@property (readonly) NSString *bundleIdentifier;
+ (instancetype)runningApplicationWithProcessIdentifier:(int)pid;
@end

@protocol OS_dispatch_queue <NSObject>
@end
typedef NSObject<OS_dispatch_queue> *dispatch_queue_t;
typedef void (^dispatch_block_t)(void);
enum {QOS_CLASS_USER_INITIATED = 0x19};
dispatch_queue_t dispatch_get_global_queue(long quality, unsigned long flags);
dispatch_queue_t dispatch_get_main_queue(void);
void dispatch_async(dispatch_queue_t q, dispatch_block_t b);
void dispatch_sync(dispatch_queue_t q, dispatch_block_t b);
