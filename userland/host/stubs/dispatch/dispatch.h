#pragma once
#include <stdint.h>
#include <objc_min.h>
@protocol OS_dispatch_object @end
typedef id<OS_dispatch_object> dispatch_queue_t, dispatch_semaphore_t, dispatch_source_t; typedef void (^dispatch_block_t)(void); typedef uint64_t dispatch_time_t; typedef unsigned long dispatch_block_flags_t;
typedef const struct dst *dispatch_source_type_t;
#define DISPATCH_TIME_NOW 0ull
#define DISPATCH_TIME_FOREVER (~0ull)
#define NSEC_PER_SEC 1000000000ull
#define NSEC_PER_MSEC 1000000ull
#define DISPATCH_QUEUE_SERIAL nullptr
enum { QOS_CLASS_USER_INITIATED = 0x19, QOS_CLASS_UTILITY = 0x11 };
extern "C" { extern const dispatch_source_type_t DISPATCH_SOURCE_TYPE_TIMER;
dispatch_queue_t dispatch_get_global_queue(long, unsigned long); dispatch_queue_t dispatch_get_main_queue(void); dispatch_queue_t dispatch_queue_create(const char *, id);
void dispatch_async(dispatch_queue_t, dispatch_block_t); void dispatch_sync(dispatch_queue_t, dispatch_block_t); void dispatch_after(dispatch_time_t, dispatch_queue_t, dispatch_block_t);
dispatch_time_t dispatch_time(dispatch_time_t, int64_t); dispatch_semaphore_t dispatch_semaphore_create(long); long dispatch_semaphore_signal(dispatch_semaphore_t); long dispatch_semaphore_wait(dispatch_semaphore_t, dispatch_time_t);
dispatch_block_t dispatch_block_create(dispatch_block_flags_t, dispatch_block_t); void dispatch_block_cancel(dispatch_block_t);
dispatch_source_t dispatch_source_create(dispatch_source_type_t, uintptr_t, uintptr_t, dispatch_queue_t); void dispatch_source_set_timer(dispatch_source_t, dispatch_time_t, uint64_t, uint64_t);
void dispatch_source_set_event_handler(dispatch_source_t, dispatch_block_t); void dispatch_resume(id); void dispatch_source_cancel(dispatch_source_t); }
