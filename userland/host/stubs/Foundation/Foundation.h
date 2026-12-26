// Declarations only, just what opd-unlockd.mm and OPDUnlockMechanism.mm use, so that clang on Linux can check
// their syntax and types (host/syntax.sh). Written from Apple's documentation; the Mac build has the last word.
#pragma once
#include <dispatch/dispatch.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <objc_min.h>
typedef unsigned long NSUInteger; typedef long NSInteger; typedef double NSTimeInterval; typedef int32_t OSStatus; typedef double CGFloat;
struct CGPoint { CGFloat x, y; }; struct CGSize { CGFloat width, height; }; struct CGRect { CGPoint origin; CGSize size; }; typedef CGRect NSRect;
static inline NSRect NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return { { x, y }, { w, h } }; }
#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#define NS_RETURNS_RETAINED __attribute__((ns_returns_retained))
@class NSString, NSData, NSError, NSArray, NSDictionary, NSNumber;
typedef const struct __CFString *CFStringRef; typedef const void *CFTypeRef; typedef const struct __CFAllocator *CFAllocatorRef;
typedef const struct __CFDictionary *CFDictionaryRef; typedef const struct __CFArray *CFArrayRef; typedef const struct __CFURL *CFURLRef;
typedef unsigned long CFTypeID; typedef long CFIndex; typedef unsigned char Boolean; typedef uint32_t CFStringEncoding; typedef const void *CFPropertyListRef;
struct CFArrayCallBacks { int x; }; extern "C" {
extern const CFAllocatorRef kCFAllocatorDefault; extern const CFArrayCallBacks kCFTypeArrayCallBacks;
void CFRelease(CFTypeRef); CFTypeID CFGetTypeID(CFTypeRef); CFTypeID CFStringGetTypeID(void); Boolean CFEqual(CFTypeRef, CFTypeRef);
Boolean CFStringGetCString(CFStringRef, char *, CFIndex, CFStringEncoding); CFArrayRef CFArrayCreate(CFAllocatorRef, const void **, CFIndex, const CFArrayCallBacks *);
}
enum { kCFStringEncodingUTF8 = 0x08000100 };
#define CFSTR(s) ((CFStringRef)__builtin___CFStringMakeConstantString("" s ""))
@interface NSObject { Class isa; } + (instancetype)alloc; - (instancetype)init; - (BOOL)isEqual:(id)o; - (BOOL)isKindOfClass:(Class)c; + (Class)class; - (void)dealloc; @property (readonly, copy) NSString *description; @end
@protocol NSCopying @end @protocol NSFastEnumeration @end
@interface NSString : NSObject <NSCopying> @property (readonly) const char *UTF8String; @property (readonly) NSUInteger length;
+ (instancetype)stringWithUTF8String:(const char *)s; - (instancetype)initWithData:(NSData *)d encoding:(NSUInteger)e;
- (NSData *)dataUsingEncoding:(NSUInteger)e; - (NSInteger)compare:(NSString *)s; @end
@interface NSConstantString : NSString { char *c; unsigned int l; } @end
extern int __CFConstantStringClassReference[];
enum { NSUTF8StringEncoding = 4 };
@interface NSNumber : NSObject @property (readonly) BOOL boolValue; @property (readonly) unsigned int unsignedIntValue; @property (readonly) double doubleValue;
+ (NSNumber *)numberWithBool:(BOOL)b; + (NSNumber *)numberWithInt:(int)b; @end
@interface NSData : NSObject @property (readonly) const void *bytes; @property (readonly) NSUInteger length;
+ (instancetype)dataWithBytes:(const void *)b length:(NSUInteger)n; + (instancetype)dataWithBytesNoCopy:(void *)b length:(NSUInteger)n freeWhenDone:(BOOL)f; @end
@interface NSArray<__covariant T> : NSObject <NSFastEnumeration> @property (readonly) NSUInteger count; @property (readonly) T firstObject; - (NSUInteger)indexOfObject:(T)o; - (BOOL)containsObject:(T)o; - (NSArray<T> *)sortedArrayUsingSelector:(SEL)s;
- (T)objectAtIndexedSubscript:(NSUInteger)i; + (instancetype)arrayWithObjects:(const T __unsafe_unretained [])o count:(NSUInteger)n;
- (NSUInteger)countByEnumeratingWithState:(void *)s objects:(id __unsafe_unretained [])b count:(NSUInteger)n; @end
@interface NSMutableArray<T> : NSArray<T> - (void)setObject:(T)o atIndexedSubscript:(NSUInteger)i; @end
@interface NSDictionary<__covariant K, __covariant V> : NSObject - (V)objectForKeyedSubscript:(K)k; @property (readonly, copy) NSArray<K> *allKeys;
+ (instancetype)dictionaryWithObjects:(const V __unsafe_unretained [])o forKeys:(const K <NSCopying> __unsafe_unretained [])k count:(NSUInteger)n;
@end
@interface NSMutableDictionary<K, V> : NSDictionary<K, V> @end
@interface NSURL : NSObject + (NSURL *)fileURLWithPath:(NSString *)p; @end
@interface NSError : NSObject @property (readonly) NSInteger code; @end
enum { NSNotFound = LONG_MAX };
@interface NSJSONSerialization : NSObject + (NSData *)dataWithJSONObject:(id)o options:(NSUInteger)w error:(NSError **)e; + (id)JSONObjectWithData:(NSData *)d options:(NSUInteger)w error:(NSError **)e; @end
enum { NSPropertyListMutableContainersAndLeaves = 2, NSPropertyListXMLFormat_v1_0 = 100 };
@interface NSPropertyListSerialization : NSObject + (id)propertyListWithData:(NSData *)d options:(NSUInteger)o format:(NSUInteger *)f error:(NSError **)e;
+ (NSData *)dataWithPropertyList:(id)p format:(NSUInteger)f options:(NSUInteger)o error:(NSError **)e; @end
@interface NSFileHandle : NSObject + (NSFileHandle *)fileHandleWithNullDevice; - (BOOL)writeData:(NSData *)d error:(NSError **)e; - (BOOL)closeAndReturnError:(NSError **)e; - (NSData *)readDataToEndOfFileAndReturnError:(NSError **)e; @end
@interface NSPipe : NSObject + (NSPipe *)pipe; @property (readonly) NSFileHandle *fileHandleForReading, *fileHandleForWriting; @end
enum { NSTaskTerminationReasonExit = 1 };
@interface NSTask : NSObject @property (copy) NSURL *executableURL; @property (copy) NSArray<NSString *> *arguments; @property (retain) id standardInput, standardOutput, standardError;
- (BOOL)launchAndReturnError:(NSError **)e; - (void)waitUntilExit; @property (readonly) int processIdentifier, terminationStatus; @property (readonly) NSInteger terminationReason; @end
@interface NSThread : NSObject @property (class, readonly) BOOL isMainThread; @end
@interface NSNotification : NSObject @end
@interface NSOperationQueue : NSObject @property (class, readonly) NSOperationQueue *mainQueue; @end
@interface NSNotificationCenter : NSObject @property (class, readonly) NSNotificationCenter *defaultCenter;
- (id)addObserverForName:(NSString *)n object:(id)o queue:(NSOperationQueue *)q usingBlock:(void (^)(NSNotification *))b; - (void)removeObserver:(id)o; @end
@interface NSTimer : NSObject + (NSTimer *)timerWithTimeInterval:(NSTimeInterval)t repeats:(BOOL)r block:(void (^)(NSTimer *))b; - (void)invalidate; @end
extern NSString *const NSRunLoopCommonModes;
@interface NSRunLoop : NSObject @property (class, readonly) NSRunLoop *mainRunLoop; - (void)addTimer:(NSTimer *)t forMode:(NSString *)m; @end
typedef uint64_t NSActivityOptions; static const NSActivityOptions NSActivityUserInitiatedAllowingIdleSystemSleep = 0xefffff;
@interface NSProcessInfo : NSObject @property (class, readonly) NSProcessInfo *processInfo; - (id)beginActivityWithOptions:(NSActivityOptions)o reason:(NSString *)r; - (void)endActivity:(id)a; @end
