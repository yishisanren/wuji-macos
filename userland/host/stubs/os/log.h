#pragma once
extern int OS_LOG_DEFAULT; extern "C" void os_log_stub(int, const char *, ...);
#define os_log(l, ...) os_log_stub(l, __VA_ARGS__)
