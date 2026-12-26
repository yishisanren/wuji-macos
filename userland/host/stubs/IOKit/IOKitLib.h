#pragma once
#import <Foundation/Foundation.h>
typedef unsigned io_service_t; typedef const struct __CFDictionary *CFMutableDictionaryRef_; extern "C" { extern const unsigned kIOMainPortDefault; CFDictionaryRef IOServiceMatching(const char *); io_service_t IOServiceGetMatchingService(unsigned, CFDictionaryRef);
CFTypeRef IORegistryEntryCreateCFProperty(io_service_t, CFStringRef, CFAllocatorRef, unsigned); int IOObjectRelease(unsigned); }
