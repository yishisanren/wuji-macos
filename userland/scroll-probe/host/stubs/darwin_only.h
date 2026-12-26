#pragma once
#include <stdint.h>
#include <time.h>
enum {CLOCK_UPTIME_RAW = 8};
uint64_t clock_gettime_nsec_np(clockid_t c);
char *strsep(char **s, const char *delimiters);
