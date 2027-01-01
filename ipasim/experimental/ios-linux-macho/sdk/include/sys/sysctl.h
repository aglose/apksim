#ifndef APX_SYS_SYSCTL_H
#define APX_SYS_SYSCTL_H
#include <sys/cdefs.h>
#include <sys/time.h>
#include <sys/types.h>
#define CTL_KERN 1
#define CTL_HW 6
#define KERN_OSTYPE 1
#define KERN_OSRELEASE 2
#define KERN_VERSION 4
#define KERN_HOSTNAME 10
#define KERN_PROC 14
#define KERN_PROC_PID 1
#define KERN_BOOTTIME 21
#define KERN_OSVERSION 65
#define HW_MODEL 2
#define HW_NCPU 3
#define HW_PAGESIZE 7
#define HW_MEMSIZE 24
#define P_TRACED 0x800
#define HW_MACHINE 1
// struct kinfo_proc, of which only what apps read has a name.
#define p_starttime p_un.__p_starttime
struct extern_proc { union { struct { void *__p_forw, *__p_back; } p_st1; struct timeval __p_starttime; } p_un; void *p_vmspace, *p_sigacts; int p_flag; char p_stat; pid_t p_pid; char apx_rest[252]; };
struct kinfo_proc { struct extern_proc kp_proc; struct { char apx_first[264]; pid_t e_ppid; char apx_rest[84]; } kp_eproc; };
_Static_assert(sizeof(struct kinfo_proc) == 648 && __builtin_offsetof(struct kinfo_proc, kp_eproc.e_ppid) == 560, "struct kinfo_proc");
__BEGIN_DECLS
int sysctl(int *, unsigned, void *, size_t *, void *, size_t), sysctlbyname(const char *, void *, size_t *, void *, size_t);
int sysctlnametomib(const char *, int *, size_t *);
__END_DECLS
#endif
