#pragma once
#include <bsm/libbsm.h>
#include <stdint.h>
enum { PROC_PIDPATHINFO_MAXSIZE = 4096, PROC_PIDT_SHORTBSDINFO = 13, PROC_PIDTASKINFO = 4 };
struct proc_bsdshortinfo { uint32_t pbsi_pid, pbsi_ppid, pbsi_pgid, pbsi_status; char pbsi_comm[16]; }; struct proc_taskinfo { uint64_t pti_virtual_size, pti_resident_size, pti_total_user, pti_total_system; };
extern "C" { int proc_pidpath(int, void *, uint32_t); int proc_pidpath_audittoken(audit_token_t *, void *, uint32_t); int proc_pidinfo(int, int, uint64_t, void *, int); int proc_listallpids(void *, int); }
