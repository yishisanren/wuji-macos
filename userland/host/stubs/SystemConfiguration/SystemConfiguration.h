#pragma once
#import <Foundation/Foundation.h>
typedef const struct sds *SCDynamicStoreRef; typedef void (*SCDynamicStoreCallBack)(SCDynamicStoreRef, CFArrayRef, void *);
typedef struct { CFIndex version; void *info; const void *(*retain)(const void *); void (*release)(const void *); CFStringRef (*copyDescription)(const void *); } SCDynamicStoreContext;
enum { kSCStatusOK = 0, kSCStatusNoKey = 1004 };
extern "C" { SCDynamicStoreRef SCDynamicStoreCreate(CFAllocatorRef, CFStringRef, SCDynamicStoreCallBack, SCDynamicStoreContext *); CFStringRef SCDynamicStoreKeyCreateConsoleUser(CFAllocatorRef);
Boolean SCDynamicStoreSetNotificationKeys(SCDynamicStoreRef, CFArrayRef, CFArrayRef); Boolean SCDynamicStoreSetDispatchQueue(SCDynamicStoreRef, dispatch_queue_t); CFStringRef SCDynamicStoreCopyConsoleUser(SCDynamicStoreRef, uid_t *, gid_t *); int SCError(void); }
