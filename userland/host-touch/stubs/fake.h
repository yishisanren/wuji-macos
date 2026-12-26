// Just enough of Core Foundation and IOKit, written from memory of their headers, to run WujiTouchScreen.c on Linux. The Mac build has the last word.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef const void *CFTypeRef;
typedef const void *CFAllocatorRef;
typedef long CFIndex;
typedef unsigned long CFTypeID;
typedef unsigned char Boolean;
typedef uint32_t IOOptionBits;
typedef int IOReturn, kern_return_t;
typedef const struct FakeString *CFStringRef;
typedef const struct FakeNumber *CFNumberRef;
typedef const struct FakeBoolean *CFBooleanRef;
typedef const struct FakeArray *CFArrayRef;
typedef const struct FakeDictionary *CFDictionaryRef;
typedef struct FakeDictionary *CFMutableDictionaryRef;
typedef struct FakeLoop *CFRunLoopRef;
typedef struct FakeManager *IOHIDManagerRef;
typedef struct FakeDevice *IOHIDDeviceRef;
typedef struct FakeElement *IOHIDElementRef;
typedef struct FakeValue *IOHIDValueRef;
typedef uint32_t IOHIDElementCookie;
typedef unsigned int io_object_t, io_iterator_t, io_service_t, io_registry_entry_t, mach_port_t;
typedef struct { uint32_t numer, denom; } mach_timebase_info_data_t;
typedef struct { int x; } CFDictionaryKeyCallBacks, CFDictionaryValueCallBacks;
typedef enum { kIOHIDRequestTypePostEvent, kIOHIDRequestTypeListenEvent } IOHIDRequestType;
typedef enum { kIOHIDAccessTypeGranted, kIOHIDAccessTypeDenied, kIOHIDAccessTypeUnknown } IOHIDAccessType;
typedef void (*IOHIDDeviceCallback)(void *, IOReturn, void *, IOHIDDeviceRef);
typedef void (*IOHIDValueCallback)(void *, IOReturn, void *, IOHIDValueRef);

enum { kCFNumberIntType = 9, kIOHIDOptionsTypeNone = 0, kIOReturnSuccess = 0, KERN_SUCCESS = 0, IO_OBJECT_NULL = 0, kIOMainPortDefault = 0 };
#define kIOReturnNoMemory ((IOReturn)0xe00002bd)
#define kIOReturnNotPermitted ((IOReturn)0xe00002e2)
#define kIOReturnNotOpen ((IOReturn)0xe00002cd)
#define kIOHIDDeviceUsagePageKey "DeviceUsagePage"
#define kIOHIDDeviceUsageKey "DeviceUsage"
#define kIOHIDElementUsagePageKey "UsagePage"
#define kIOHIDElementUsageKey "Usage"
#define kIOHIDTransportKey "Transport"
#define kIOHIDDeviceKey "IOHIDDevice"
#define CFSTR(text) fakeString(text)

extern const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks;
extern const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks;
extern const CFBooleanRef kCFBooleanTrue;
extern const CFStringRef kCFRunLoopCommonModes;

CFStringRef fakeString(const char *text);
CFNumberRef CFNumberCreate(CFAllocatorRef, int, const void *);
CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef, CFIndex, const CFDictionaryKeyCallBacks *, const CFDictionaryValueCallBacks *);
void CFDictionarySetValue(CFMutableDictionaryRef, const void *, const void *);
void CFRelease(CFTypeRef);
Boolean CFEqual(CFTypeRef, CFTypeRef);
CFTypeID CFGetTypeID(CFTypeRef);
CFTypeID CFStringGetTypeID(void);
Boolean CFStringHasPrefix(CFStringRef, CFStringRef);
CFIndex CFArrayGetCount(CFArrayRef);
const void *CFArrayGetValueAtIndex(CFArrayRef, CFIndex);
CFRunLoopRef CFRunLoopGetMain(void);

IOHIDManagerRef IOHIDManagerCreate(CFAllocatorRef, IOOptionBits);
IOReturn IOHIDManagerOpen(IOHIDManagerRef, IOOptionBits);
IOReturn IOHIDManagerClose(IOHIDManagerRef, IOOptionBits);
void IOHIDManagerSetDeviceMatching(IOHIDManagerRef, CFDictionaryRef);
void IOHIDManagerSetInputValueMatching(IOHIDManagerRef, CFDictionaryRef);
void IOHIDManagerRegisterDeviceMatchingCallback(IOHIDManagerRef, IOHIDDeviceCallback, void *);
void IOHIDManagerRegisterDeviceRemovalCallback(IOHIDManagerRef, IOHIDDeviceCallback, void *);
void IOHIDManagerRegisterInputValueCallback(IOHIDManagerRef, IOHIDValueCallback, void *);
void IOHIDManagerScheduleWithRunLoop(IOHIDManagerRef, CFRunLoopRef, CFStringRef);
void IOHIDManagerUnscheduleFromRunLoop(IOHIDManagerRef, CFRunLoopRef, CFStringRef);
CFTypeRef IOHIDDeviceGetProperty(IOHIDDeviceRef, CFStringRef);
CFArrayRef IOHIDDeviceCopyMatchingElements(IOHIDDeviceRef, CFDictionaryRef, IOOptionBits);
IOReturn IOHIDDeviceGetValue(IOHIDDeviceRef, IOHIDElementRef, IOHIDValueRef *);
IOHIDElementRef IOHIDElementGetParent(IOHIDElementRef);
CFArrayRef IOHIDElementGetChildren(IOHIDElementRef);
IOHIDDeviceRef IOHIDElementGetDevice(IOHIDElementRef);
IOHIDElementCookie IOHIDElementGetCookie(IOHIDElementRef);
uint32_t IOHIDElementGetUsagePage(IOHIDElementRef);
uint32_t IOHIDElementGetUsage(IOHIDElementRef);
CFIndex IOHIDElementGetLogicalMax(IOHIDElementRef);
IOHIDElementRef IOHIDValueGetElement(IOHIDValueRef);
uint64_t IOHIDValueGetTimeStamp(IOHIDValueRef);
CFIndex IOHIDValueGetIntegerValue(IOHIDValueRef);
IOHIDAccessType IOHIDCheckAccess(IOHIDRequestType);
bool IOHIDRequestAccess(IOHIDRequestType);

CFMutableDictionaryRef IOServiceMatching(const char *);
kern_return_t IOServiceGetMatchingServices(mach_port_t, CFDictionaryRef, io_iterator_t *);
io_object_t IOIteratorNext(io_iterator_t);
kern_return_t IOObjectRelease(io_object_t);
Boolean IOIteratorIsValid(io_iterator_t);
kern_return_t mach_timebase_info(mach_timebase_info_data_t *);
CFTypeRef IORegistryEntryCreateCFProperty(io_registry_entry_t, CFStringRef, CFAllocatorRef, IOOptionBits);
Boolean IsSecureEventInputEnabled(void);
