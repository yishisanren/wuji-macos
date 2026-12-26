// SPDX-License-Identifier: BSD-2-Clause-Patent
// ../colorspace/opd-colorspace.c against made-up displays: only the built-in one is ever given another profile, whichever is the main one.
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint32_t CGDirectDisplayID;
typedef uint8_t UInt8;
typedef long CFIndex;
typedef const void *CFStringRef, *CFUUIDRef, *CFURLRef, *CGColorSpaceRef;
typedef const void **CFMutableDictionaryRef;                         // of one value
enum {kCGErrorSuccess, kCFStringEncodingUTF8};
static const int kCFTypeDictionaryKeyCallBacks, kCFTypeDictionaryValueCallBacks;
static const char kCFNull[] = "null", kColorSyncDeviceDefaultProfileID[] = "default", kColorSyncDisplayDeviceClass[] = "display";

typedef struct {CGDirectDisplayID id; bool builtIn; const char *profile;} Display;
static Display d[2];                                                 // the first is the main one
static uint32_t online;
static int changes;

static int CGGetOnlineDisplayList(uint32_t most, CGDirectDisplayID *ids, uint32_t *n)
{
    for (*n = 0; *n < online && *n < most; ++*n) ids[*n] = d[*n].id;
    return kCGErrorSuccess;
}
static Display *find(CGDirectDisplayID id) {return id == d[0].id ? &d[0] : &d[1];}
static uint32_t CGDisplayIsBuiltin(CGDirectDisplayID id) {return find(id)->builtIn;}
static CGColorSpaceRef CGDisplayCopyColorSpace(CGDirectDisplayID id) {return find(id);}
static CFStringRef CGColorSpaceGetName(CGColorSpaceRef space) {return ((const Display *)space)->profile;}
static bool CFStringGetCString(CFStringRef s, char *to, CFIndex size, int encoding) {(void)encoding; return snprintf(to, size, "%s", (const char *)s) < size;}
static CFUUIDRef CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID id) {return find(id);}
static CFMutableDictionaryRef CFDictionaryCreateMutable(void *a, CFIndex n, const int *k, const int *v)
{
    static const void *value;
    (void)a, (void)n, (void)k, (void)v;
    return &value;
}
static void CFDictionarySetValue(CFMutableDictionaryRef dict, const void *key, const void *value) {(void)key; *dict = value;}
static CFURLRef CFURLCreateFromFileSystemRepresentation(void *a, const UInt8 *path, CFIndex n, bool isDirectory) {(void)a, (void)n, (void)isDirectory; return path;}
static bool ColorSyncDeviceSetCustomProfiles(const void *class, CFUUIDRef device, CFMutableDictionaryRef dict)
{
    (void)class;
    find(((const Display *)device)->id)->profile = *dict == kCFNull ? NULL : strstr(*dict, "/Display P3.icc") ? "P3" : "?";
    ++changes;
    return true;
}
static void CFRelease(const void *what) {(void)what;}

#define main tool
#include "opd-colorspace.c"
#undef main

static int checks, failures;
static void check(const char *command, int result, int changed, const char *first, const char *second, const char *what)
{
    changes = 0;
    const int got = tool(2, (char *[]){"opd-colorspace", (char *)command, NULL});
    const char *a = d[0].profile ? d[0].profile : "none", *b = d[1].profile ? d[1].profile : "none";
    const bool ok = got == result && changes == changed && !strcmp(a, first) && !strcmp(b, second);
    ++checks;
    failures += !ok;
    printf("%s %s: %s; result %d, %d changes, main %s, other %s\n", ok ? "ok  " : "FAIL", command, what, got, changes, a, b);
}

int main(void)
{
    d[0] = (Display){7, false, NULL}, d[1] = (Display){1, true, NULL}, online = 2;
    check("status", 0, 0, "none", "none", "an external display is the main one, neither has a named profile");
    check("ensure", 0, 1, "none", "P3", "only the built-in one gets it");
    check("ensure", 0, 0, "none", "P3", "and only once");
    check("reset", 0, 1, "none", "none", "the built-in one");
    check("p3", 0, 1, "none", "P3", "the built-in one");
    d[1].profile = NULL, online = 1;
    check("ensure", 1, 0, "none", "none", "no built-in display: nothing");
    check("p3", 1, 0, "none", "none", "no built-in display: nothing");
    d[0] = (Display){1, true, NULL};
    check("ensure", 0, 1, "P3", "none", "the tablet alone");
    printf("%s: colorspace_test, %d checks, %d failures\n", failures ? "FAIL" : "PASS", checks, failures);
    return failures != 0;
}
