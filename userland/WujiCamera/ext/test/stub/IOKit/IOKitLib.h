/* SPDX-License-Identifier: BSD-2-Clause-Patent
 * Just enough IOKit for test/client.cpp to be the kernel. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <time.h>
typedef int kern_return_t;
typedef uint32_t io_service_t, io_connect_t;
typedef uint64_t mach_vm_address_t, mach_vm_size_t;
#define kIOMainPortDefault   0
#define kIOMapAnywhere       1u
#define kIOMapReadOnly       0x1000u
#define kIOReturnBusy        ((kern_return_t)0xe00002d5)
#define kIOReturnTimeout     ((kern_return_t)0xe00002d6)
#define kIOReturnAborted     ((kern_return_t)0xe00002eb)
#define mach_task_self()     0
#ifndef __APPLE__   // macOS has both itself
#define CLOCK_UPTIME_RAW     CLOCK_MONOTONIC
static inline uint64_t clock_gettime_nsec_np(clockid_t c) { struct timespec t; clock_gettime(c, &t); return t.tv_sec * 1000000000ull + t.tv_nsec; }
#endif
const char *IOServiceMatching(const char *name);
io_service_t IOServiceGetMatchingService(int port, const char *match);
kern_return_t IOServiceOpen(io_service_t s, int task, uint32_t type, io_connect_t *c);
kern_return_t IOServiceClose(io_connect_t c);
kern_return_t IOObjectRelease(io_service_t s);
kern_return_t IOConnectMapMemory64(io_connect_t c, uint32_t type, int task, mach_vm_address_t *at, mach_vm_size_t *size, uint32_t options);
kern_return_t IOConnectUnmapMemory64(io_connect_t c, uint32_t type, int task, mach_vm_address_t at);
kern_return_t IOConnectCallScalarMethod(io_connect_t c, uint32_t method, const uint64_t *in, uint32_t in_count, uint64_t *out, uint32_t *out_count);
