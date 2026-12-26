#pragma once
#include <stdint.h>
#define NOTIFY_STATUS_OK 0
#define NOTIFY_TOKEN_INVALID -1
extern "C" { uint32_t notify_register_check(const char *, int *) __attribute__((warn_unused_result)); uint32_t notify_set_state(int, uint64_t); uint32_t notify_cancel(int); uint32_t notify_post(const char *); }
