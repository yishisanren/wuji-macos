#pragma once
#include <sys/types.h>
typedef struct { unsigned int val[8]; } audit_token_t; extern "C" uid_t audit_token_to_euid(audit_token_t);
