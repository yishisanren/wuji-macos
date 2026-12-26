#pragma once
#include <sys/types.h>
#include <stdint.h>
#define PROC_PIDPATHINFO_MAXSIZE 4096
int proc_pidpath(int pid, void *buffer, uint32_t size);
