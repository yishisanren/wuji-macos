#pragma once
#include <stdint.h>
typedef uint32_t CGDirectDisplayID; extern "C" { uint32_t CGDisplayIsBuiltin(CGDirectDisplayID); uint32_t CGDisplayVendorNumber(CGDirectDisplayID); uint32_t CGDisplayIsAsleep(CGDirectDisplayID); }
