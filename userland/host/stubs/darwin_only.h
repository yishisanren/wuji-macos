// What macOS has and Linux lacks, for the same syntax check.
#pragma once
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#define st_mtimespec st_mtim
#include <time.h>
enum { SOL_LOCAL = 0, LOCAL_PEERTOKEN = 6, SO_NOSIGPIPE = 0x1022, F_FULLFSYNC = 51, CLOCK_UPTIME_RAW = 8 };
extern "C" uint64_t clock_gettime_nsec_np(int);
#if !__GLIBC_PREREQ(2, 38)
extern "C" size_t strlcpy(char *, const char *, size_t);
#endif
