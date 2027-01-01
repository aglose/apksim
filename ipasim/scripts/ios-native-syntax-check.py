#!/usr/bin/env python3
"""Linux-runnable clang syntax, type, ARC, prototype, and build-native.sh checker for native/ios/.

Generates minimal, accurate macOS 15 / Mac Catalyst mock Apple SDK headers in a
temporary directory and runs real `clang -Wall -Wextra -Werror -fsyntax-only`
(with `-fobjc-arc -fobjc-runtime=macosx-15.0 -fblocks` for `.m` files) against
every `.c` and `.m` file in native/ios/{common,coresim,uikitmac}.

Also checks:
  1. Every non-test `.c`/`.m` file in native/ios/ is built by scripts/build-native.sh.
  2. Every `#import <Framework/...>` used by a target has the matching `-framework`
     flag in scripts/build-native.sh (accounting for standard Apple SDK umbrella links).
  3. Every exported C function prototype in native/ios/**/*.h has a matching
     definition with identical signature.
  4. Darwin LP64 `int64_t`/`uint64_t` printf format-specifier traps (on macOS
     `int64_t` is `long long`, whereas on Linux x86_64 it is `long`).
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parent.parent
NATIVE_IOS_DIR = REPO_ROOT / "native" / "ios"
BUILD_NATIVE_SH = REPO_ROOT / "scripts" / "build-native.sh"


# ---------------------------------------------------------------------------
# Accurate macOS 15 / Mac Catalyst Mock SDK Headers
# ---------------------------------------------------------------------------

MOCK_HEADERS: dict[str, str] = {
    # ---- Darwin C / POSIX extensions ----
    "include/crt_externs.h": r"""
#ifndef _CRT_EXTERNS_H_
#define _CRT_EXTERNS_H_
extern char ***_NSGetEnviron(void);
extern int *_NSGetArgc(void);
extern char ***_NSGetArgv(void);
#endif
""",
    "include/TargetConditionals.h": r"""
#ifndef _TARGETCONDITIONALS_H_
#define _TARGETCONDITIONALS_H_
#ifndef TARGET_OS_MAC
#define TARGET_OS_MAC 1
#endif
#ifndef TARGET_OS_OSX
#define TARGET_OS_OSX 0
#endif
#ifndef TARGET_OS_IPHONE
#define TARGET_OS_IPHONE 0
#endif
#ifndef TARGET_OS_IOS
#define TARGET_OS_IOS TARGET_OS_IPHONE
#endif
#ifndef TARGET_OS_MACCATALYST
#define TARGET_OS_MACCATALYST 0
#endif
#ifndef TARGET_OS_SIMULATOR
#define TARGET_OS_SIMULATOR 0
#endif
#ifndef TARGET_OS_TV
#define TARGET_OS_TV 0
#endif
#ifndef TARGET_OS_WATCH
#define TARGET_OS_WATCH 0
#endif
#endif
""",
    "include/unistd.h": r"""
#include_next <unistd.h>
#ifndef _CS_DARWIN_USER_TEMP_DIR
#define _CS_DARWIN_USER_TEMP_DIR 65537
#endif
""",
    "include/spawn.h": r"""
#include_next <spawn.h>
#ifndef _APKSIM_MOCK_DARWIN_SPAWN_H_
#define _APKSIM_MOCK_DARWIN_SPAWN_H_
#if defined(TARGET_OS_MACCATALYST) && TARGET_OS_MACCATALYST
int posix_spawn_file_actions_addchdir_np(posix_spawn_file_actions_t * __restrict, const char * __restrict)
    __attribute__((unavailable("not available on Mac Catalyst (SPI-only on iOS)")));
#else
int posix_spawn_file_actions_addchdir_np(posix_spawn_file_actions_t * __restrict, const char * __restrict);
#endif
#ifndef POSIX_SPAWN_CLOEXEC_DEFAULT
#define POSIX_SPAWN_CLOEXEC_DEFAULT 0x4000
#endif
#endif
""",
    "include/sys/stat.h": r"""
#include_next <sys/stat.h>
#ifndef _APKSIM_MOCK_DARWIN_STAT_H_
#define _APKSIM_MOCK_DARWIN_STAT_H_
#ifndef st_mtimespec
#define st_mtimespec st_mtim
#endif
#ifndef st_ctimespec
#define st_ctimespec st_ctim
#endif
#ifndef st_atimespec
#define st_atimespec st_atim
#endif
#endif
""",
    "include/os/lock.h": r"""
#ifndef _OS_LOCK_H_
#define _OS_LOCK_H_
#include <stdint.h>
#include <stdbool.h>
typedef struct os_unfair_lock_s {
    uint32_t _os_unfair_lock_opaque;
} os_unfair_lock, *os_unfair_lock_t;
#define OS_UNFAIR_LOCK_INIT ((os_unfair_lock){0})
void os_unfair_lock_lock(os_unfair_lock_t lock);
bool os_unfair_lock_trylock(os_unfair_lock_t lock);
void os_unfair_lock_unlock(os_unfair_lock_t lock);
void os_unfair_lock_assert_owner(const os_unfair_lock *lock);
void os_unfair_lock_assert_not_owner(const os_unfair_lock *lock);
#endif
""",
    "include/libkern/OSByteOrder.h": r"""
#ifndef _LIBKERN_OSBYTEORDER_H_
#define _LIBKERN_OSBYTEORDER_H_
#include <stdint.h>
static inline uint16_t OSSwapInt16(uint16_t data) { return __builtin_bswap16(data); }
static inline uint32_t OSSwapInt32(uint32_t data) { return __builtin_bswap32(data); }
static inline uint64_t OSSwapInt64(uint64_t data) { return __builtin_bswap64(data); }
static inline uint16_t OSSwapBigToHostInt16(uint16_t data) { return __builtin_bswap16(data); }
static inline uint32_t OSSwapBigToHostInt32(uint32_t data) { return __builtin_bswap32(data); }
static inline uint64_t OSSwapBigToHostInt64(uint64_t data) { return __builtin_bswap64(data); }
static inline uint16_t OSSwapHostToBigInt16(uint16_t data) { return __builtin_bswap16(data); }
static inline uint32_t OSSwapHostToBigInt32(uint32_t data) { return __builtin_bswap32(data); }
static inline uint64_t OSSwapHostToBigInt64(uint64_t data) { return __builtin_bswap64(data); }
static inline uint16_t OSSwapLittleToHostInt16(uint16_t data) { return data; }
static inline uint32_t OSSwapLittleToHostInt32(uint32_t data) { return data; }
static inline uint64_t OSSwapLittleToHostInt64(uint64_t data) { return data; }
#endif
""",
    "include/mach/mach_time.h": r"""
#ifndef _MACH_MACH_TIME_H_
#define _MACH_MACH_TIME_H_
#include <stdint.h>
typedef int kern_return_t;
#define KERN_SUCCESS 0
struct mach_timebase_info {
    uint32_t numer;
    uint32_t denom;
};
typedef struct mach_timebase_info *mach_timebase_info_t;
typedef struct mach_timebase_info mach_timebase_info_data_t;
kern_return_t mach_timebase_info(mach_timebase_info_t info);
uint64_t mach_absolute_time(void);
uint64_t mach_continuous_time(void);
#endif
""",
    "include/mach/mach.h": r"""
#ifndef _MACH_MACH_H_
#define _MACH_MACH_H_
#include <stdint.h>
#include <mach/mach_time.h>
typedef unsigned int mach_port_t;
typedef mach_port_t task_t;
typedef mach_port_t task_name_t;
typedef unsigned int mach_msg_type_number_t;
typedef int *task_info_t;
typedef unsigned int task_flavor_t;
typedef uint64_t mach_vm_size_t;
typedef int32_t integer_t;
typedef int32_t policy_t;
extern mach_port_t mach_task_self_;
#define mach_task_self() mach_task_self_

struct time_value {
    integer_t seconds;
    integer_t microseconds;
};
typedef struct time_value time_value_t;

#define TASK_BASIC_INFO_64 5
struct task_basic_info_64 {
    integer_t suspend_count;
    mach_vm_size_t virtual_size;
    mach_vm_size_t resident_size;
    time_value_t user_time;
    time_value_t system_time;
    policy_t policy;
};
typedef struct task_basic_info_64 task_basic_info_64_data_t;
#define TASK_BASIC_INFO_64_COUNT ((mach_msg_type_number_t)(sizeof(task_basic_info_64_data_t) / sizeof(int32_t)))

#define TASK_THREAD_TIMES_INFO 3
struct task_thread_times_info {
    time_value_t user_time;
    time_value_t system_time;
};
typedef struct task_thread_times_info task_thread_times_info_data_t;
#define TASK_THREAD_TIMES_INFO_COUNT ((mach_msg_type_number_t)(sizeof(task_thread_times_info_data_t) / sizeof(int32_t)))

#define TASK_VM_INFO 22
typedef struct task_vm_info {
    mach_vm_size_t virtual_size;
    int32_t region_count;
    int32_t page_size;
    mach_vm_size_t resident_size;
    mach_vm_size_t resident_size_peak;
    mach_vm_size_t device;
    mach_vm_size_t device_peak;
    mach_vm_size_t internal;
    mach_vm_size_t internal_peak;
    mach_vm_size_t external;
    mach_vm_size_t external_peak;
    mach_vm_size_t reusable;
    mach_vm_size_t reusable_peak;
    mach_vm_size_t purgeable_volatile_pmap;
    mach_vm_size_t purgeable_volatile_resident;
    mach_vm_size_t purgeable_volatile_virtual;
    mach_vm_size_t compressed;
    mach_vm_size_t compressed_peak;
    mach_vm_size_t compressed_lifetime;
    mach_vm_size_t phys_footprint;
} task_vm_info_data_t;
#define TASK_VM_INFO_COUNT ((mach_msg_type_number_t)(sizeof(task_vm_info_data_t) / sizeof(int32_t)))

#define MACH_TASK_BASIC_INFO 20
typedef struct mach_task_basic_info {
    mach_vm_size_t virtual_size;
    mach_vm_size_t resident_size;
    mach_vm_size_t resident_size_max;
    time_value_t user_time;
    time_value_t system_time;
    int32_t policy;
    int32_t suspend_count;
} mach_task_basic_info_data_t;
#define MACH_TASK_BASIC_INFO_COUNT ((mach_msg_type_number_t)(sizeof(mach_task_basic_info_data_t) / sizeof(int32_t)))

kern_return_t task_info(task_name_t target_task, task_flavor_t flavor, task_info_t task_info_out, mach_msg_type_number_t *task_info_outCnt);
#endif
""",
    "include/mach-o/loader.h": r"""
#ifndef _MACHO_LOADER_H_
#define _MACHO_LOADER_H_
#include <stdint.h>
typedef int32_t cpu_type_t;
typedef int32_t cpu_subtype_t;
typedef int32_t vm_prot_t;

#define CPU_ARCH_ABI64 0x01000000
#define CPU_TYPE_I386 ((cpu_type_t)7)
#define CPU_TYPE_X86_64 (CPU_TYPE_I386 | CPU_ARCH_ABI64)
#define CPU_TYPE_ARM ((cpu_type_t)12)
#define CPU_TYPE_ARM64 (CPU_TYPE_ARM | CPU_ARCH_ABI64)

#define MH_MAGIC 0xfeedfaceu
#define MH_CIGAM 0xcefaedfeu
#define MH_MAGIC_64 0xfeedfacfu
#define MH_CIGAM_64 0xcffaedfeu

struct mach_header {
    uint32_t magic;
    cpu_type_t cputype;
    cpu_subtype_t cpusubtype;
    uint32_t filetype;
    uint32_t ncmds;
    uint32_t sizeofcmds;
    uint32_t flags;
};

struct mach_header_64 {
    uint32_t magic;
    cpu_type_t cputype;
    cpu_subtype_t cpusubtype;
    uint32_t filetype;
    uint32_t ncmds;
    uint32_t sizeofcmds;
    uint32_t flags;
    uint32_t reserved;
};

struct load_command {
    uint32_t cmd;
    uint32_t cmdsize;
};

#define LC_ENCRYPTION_INFO 0x21u
#define LC_VERSION_MIN_IPHONEOS 0x25u
#define LC_ENCRYPTION_INFO_64 0x2cu
#define LC_BUILD_VERSION 0x32u

struct version_min_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t version;
    uint32_t sdk;
};

struct build_version_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t platform;
    uint32_t minos;
    uint32_t sdk;
    uint32_t ntools;
};

struct encryption_info_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t cryptoff;
    uint32_t cryptsize;
    uint32_t cryptid;
};

struct encryption_info_command_64 {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t cryptoff;
    uint32_t cryptsize;
    uint32_t cryptid;
    uint32_t pad;
};

#define PLATFORM_MACOS 1
#define PLATFORM_IOS 2
#define PLATFORM_MACCATALYST 6
#define PLATFORM_IOSSIMULATOR 7
#endif
""",
    "include/mach-o/fat.h": r"""
#ifndef _MACHO_FAT_H_
#define _MACHO_FAT_H_
#include <stdint.h>
#include <mach-o/loader.h>
#define FAT_MAGIC 0xcafebabeu
#define FAT_CIGAM 0xbebafecau
#define FAT_MAGIC_64 0xcafebabfu
#define FAT_CIGAM_64 0xbfbafecau

struct fat_header {
    uint32_t magic;
    uint32_t nfat_arch;
};

struct fat_arch {
    cpu_type_t cputype;
    cpu_subtype_t cpusubtype;
    uint32_t offset;
    uint32_t size;
    uint32_t align;
};

struct fat_arch_64 {
    cpu_type_t cputype;
    cpu_subtype_t cpusubtype;
    uint64_t offset;
    uint64_t size;
    uint32_t align;
    uint32_t reserved;
};
#endif
""",
    "include/mach-o/dyld.h": r"""
#ifndef _MACHO_DYLD_H_
#define _MACHO_DYLD_H_
#include <stdint.h>
int _NSGetExecutablePath(char *buf, uint32_t *bufsize);
uint32_t _dyld_image_count(void);
const char *_dyld_get_image_name(uint32_t image_index);
#endif
""",
    "include/sys/resource.h": r"""
#include_next <sys/resource.h>
#ifndef _APKSIM_MOCK_DARWIN_RESOURCE_H_
#define _APKSIM_MOCK_DARWIN_RESOURCE_H_
#include <stdint.h>
typedef void *rusage_info_t;
#define RUSAGE_INFO_V4 4
struct rusage_info_v4 {
    uint8_t ri_uuid[16];
    uint64_t ri_user_time;
    uint64_t ri_system_time;
    uint64_t ri_pkg_idle_wkups;
    uint64_t ri_interrupt_wkups;
    uint64_t ri_pageins;
    uint64_t ri_wired_size;
    uint64_t ri_resident_size;
    uint64_t ri_phys_footprint;
    uint64_t ri_proc_start_abstime;
    uint64_t ri_proc_exit_abstime;
    uint64_t ri_child_user_time;
    uint64_t ri_child_system_time;
    uint64_t ri_child_pkg_idle_wkups;
    uint64_t ri_child_interrupt_wkups;
    uint64_t ri_child_pageins;
    uint64_t ri_child_elapsed_abstime;
    uint64_t ri_diskio_bytesread;
    uint64_t ri_diskio_byteswritten;
    uint64_t ri_cpu_time_qos_default;
    uint64_t ri_cpu_time_qos_maintenance;
    uint64_t ri_cpu_time_qos_background;
    uint64_t ri_cpu_time_qos_utility;
    uint64_t ri_cpu_time_qos_legacy;
    uint64_t ri_cpu_time_qos_user_initiated;
    uint64_t ri_cpu_time_qos_user_interactive;
    uint64_t ri_billed_system_time;
    uint64_t ri_serviced_system_time;
    uint64_t ri_logical_writes;
    uint64_t ri_lifetime_max_phys_footprint;
    uint64_t ri_instructions;
    uint64_t ri_cycles;
    uint64_t ri_billed_energy;
    uint64_t ri_serviced_energy;
    uint64_t ri_interval_max_phys_footprint;
    uint64_t ri_runnable_time;
};
int proc_pid_rusage(int pid, int flavor, rusage_info_t *buffer);
#endif
""",
    "include/libproc.h": r"""
#ifndef _LIBPROC_H_
#define _LIBPROC_H_
#include <stdint.h>
#include <sys/types.h>
#include <sys/resource.h>
#define PROC_PIDTBSDINFO 3
#define PROC_PIDTASKINFO 4
#define PROC_PIDPATHINFO_MAXSIZE 4096
#define MAXCOMLEN 16
struct proc_bsdinfo {
    uint32_t pbi_flags;
    uint32_t pbi_status;
    uint32_t pbi_xstatus;
    uint32_t pbi_pid;
    uint32_t pbi_ppid;
    uid_t pbi_uid;
    gid_t pbi_gid;
    uid_t pbi_ruid;
    gid_t pbi_rgid;
    uid_t pbi_svuid;
    gid_t pbi_svgid;
    uint32_t rfu_1;
    char pbi_comm[MAXCOMLEN];
    char pbi_name[2 * MAXCOMLEN];
    uint32_t pbi_nfiles;
    uint32_t pbi_pgid;
    uint32_t pbi_pjobc;
    uint32_t e_tdev;
    uint32_t e_tpgid;
    int32_t pbi_nice;
    uint64_t pbi_start_tvsec;
    uint64_t pbi_start_tvusec;
};
struct proc_taskinfo {
    uint64_t pti_virtual_size;
    uint64_t pti_resident_size;
    uint64_t pti_total_user;
    uint64_t pti_total_system;
    uint64_t pti_threads_user;
    uint64_t pti_threads_system;
    int32_t pti_policy;
    int32_t pti_faults;
    int32_t pti_pageins;
    int32_t pti_cow_faults;
    int32_t pti_messages_sent;
    int32_t pti_messages_received;
    int32_t pti_syscalls_mach;
    int32_t pti_syscalls_unix;
    int32_t pti_csw;
    int32_t pti_threadnum;
    int32_t pti_numrunning;
    int32_t pti_priority;
};
int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize);
int proc_pidpath(int pid, void *buffer, uint32_t buffersize);
int proc_listallpids(void *buffer, int buffersize);
#endif
""",
    "include/sys/sysctl.h": r"""
#ifndef _SYS_SYSCTL_H_
#define _SYS_SYSCTL_H_
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
int sysctl(int *name, unsigned int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen);
int sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen);
#define CTL_KERN 1
#define CTL_HW 6
#define KERN_PROC 14
#define KERN_PROC_ALL 0
#define KERN_PROC_PID 1
#define KERN_PROCARGS2 49
#define HW_MEMSIZE 24
#endif
""",
    # ---- Objective-C Runtime & Dispatch ----
    "include/objc/objc.h": r"""
#ifndef _OBJC_OBJC_H_
#define _OBJC_OBJC_H_
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef signed char BOOL;
#define YES ((BOOL)1)
#define NO  ((BOOL)0)

#ifndef Nil
#define Nil ((void *)0)
#endif
#ifndef nil
#define nil ((void *)0)
#endif

typedef struct objc_class *Class;
typedef struct objc_object *id;
typedef struct objc_selector *SEL;
typedef id (*IMP)(id, SEL, ...);

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")
#define NS_ENUM(_type, _name) enum _name : _type _name; enum _name : _type
#define NS_OPTIONS(_type, _name) enum _name : _type _name; enum _name : _type
#define NS_CLOSED_ENUM(_type, _name) enum _name : _type _name; enum _name : _type
#define NS_FORMAT_FUNCTION(F, A) __attribute__((format(__NSString__, F, A)))
#define NS_DESIGNATED_INITIALIZER __attribute__((objc_designated_initializer))
#define NS_UNAVAILABLE __attribute__((unavailable))
#define NS_REQUIRES_NIL_TERMINATION __attribute__((sentinel(0, 1)))
#define OBJC_EXTERN extern
#define CF_RETURNS_RETAINED __attribute__((cf_returns_retained))
#define CF_RETURNS_NOT_RETAINED __attribute__((cf_returns_not_retained))
#define CF_BRIDGED_TYPE(T) __attribute__((objc_bridge(T)))
#define CF_BRIDGED_MUTABLE_TYPE(T) __attribute__((objc_bridge_mutable(T)))
#define CF_IMPLICIT_BRIDGING_ENABLED
#define CF_IMPLICIT_BRIDGING_DISABLED

typedef long NSInteger;
typedef unsigned long NSUInteger;
#define NSIntegerMax LONG_MAX
#define NSIntegerMin LONG_MIN
#define NSUIntegerMax ULONG_MAX
#define NSNotFound NSIntegerMax
#endif
""",
    "include/objc/runtime.h": r"""
#ifndef _OBJC_RUNTIME_H_
#define _OBJC_RUNTIME_H_
#include <objc/objc.h>
#include <stdint.h>

typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
typedef struct objc_property *objc_property_t;
@class Protocol;

Class _Nullable objc_getClass(const char * _Nonnull name);
Class _Nullable objc_lookUpClass(const char * _Nonnull name);
Class _Nullable object_getClass(id _Nullable obj);
const char * _Nonnull class_getName(Class _Nullable cls);
Class _Nullable class_getSuperclass(Class _Nullable cls);
BOOL class_isMetaClass(Class _Nullable cls);
Method _Nullable class_getInstanceMethod(Class _Nullable cls, SEL _Nonnull name);
Method _Nullable class_getClassMethod(Class _Nullable cls, SEL _Nonnull name);
IMP _Nullable class_getMethodImplementation(Class _Nullable cls, SEL _Nonnull name);
BOOL class_addMethod(Class _Nullable cls, SEL _Nonnull name, IMP _Nonnull imp, const char * _Nullable types);
IMP _Nullable class_replaceMethod(Class _Nullable cls, SEL _Nonnull name, IMP _Nonnull imp, const char * _Nullable types);
BOOL class_respondsToSelector(Class _Nullable cls, SEL _Nonnull sel);
void method_exchangeImplementations(Method _Nonnull m1, Method _Nonnull m2);
IMP _Nonnull method_getImplementation(Method _Nonnull m);
IMP _Nonnull method_setImplementation(Method _Nonnull m, IMP _Nonnull imp);
IMP _Nonnull imp_implementationWithBlock(id _Nonnull block);
const char * _Nullable method_getTypeEncoding(Method _Nonnull m);
SEL _Nonnull sel_registerName(const char * _Nonnull str);
const char * _Nonnull sel_getName(SEL _Nonnull sel);
Ivar _Nullable class_getInstanceVariable(Class _Nullable cls, const char * _Nonnull name);
id _Nullable object_getIvar(id _Nullable obj, Ivar _Nonnull ivar);
void object_setIvar(id _Nullable obj, Ivar _Nonnull ivar, id _Nullable value);
ptrdiff_t ivar_getOffset(Ivar _Nonnull v);
const char * _Nullable ivar_getName(Ivar _Nonnull v);
const char * _Nullable ivar_getTypeEncoding(Ivar _Nonnull v);
Ivar _Nonnull * _Nullable class_copyIvarList(Class _Nullable cls, unsigned int * _Nullable outCount);
Method _Nonnull * _Nullable class_copyMethodList(Class _Nullable cls, unsigned int * _Nullable outCount);

typedef NS_ENUM(uintptr_t, objc_AssociationPolicy) {
    OBJC_ASSOCIATION_ASSIGN = 0,
    OBJC_ASSOCIATION_RETAIN_NONATOMIC = 1,
    OBJC_ASSOCIATION_COPY_NONATOMIC = 3,
    OBJC_ASSOCIATION_RETAIN = 01401,
    OBJC_ASSOCIATION_COPY = 01403
};
void objc_setAssociatedObject(id _Nonnull object, const void * _Nonnull key, id _Nullable value, objc_AssociationPolicy policy);
id _Nullable objc_getAssociatedObject(id _Nonnull object, const void * _Nonnull key);
void objc_removeAssociatedObjects(id _Nonnull object);
#endif
""",
    "include/objc/message.h": r"""
#ifndef _OBJC_MESSAGE_H_
#define _OBJC_MESSAGE_H_
#include <objc/objc.h>
void objc_msgSend(void);
void objc_msgSendSuper(void);
#endif
""",
    "include/dispatch/dispatch.h": r"""
#ifndef _DISPATCH_DISPATCH_H_
#define _DISPATCH_DISPATCH_H_
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

@protocol OS_dispatch_object
@end
typedef id<OS_dispatch_object> dispatch_object_t;
@protocol OS_dispatch_queue <OS_dispatch_object>
@end
typedef id<OS_dispatch_queue> dispatch_queue_t;
@protocol OS_dispatch_semaphore <OS_dispatch_object>
@end
typedef id<OS_dispatch_semaphore> dispatch_semaphore_t;
@protocol OS_dispatch_group <OS_dispatch_object>
@end
typedef id<OS_dispatch_group> dispatch_group_t;
@protocol OS_dispatch_source <OS_dispatch_object>
@end
typedef id<OS_dispatch_source> dispatch_source_t;
@protocol OS_dispatch_queue_attr <OS_dispatch_object>
@end
typedef id<OS_dispatch_queue_attr> dispatch_queue_attr_t;

typedef long dispatch_once_t;
typedef uint64_t dispatch_time_t;
typedef void (^dispatch_block_t)(void);

#define DISPATCH_TIME_NOW ((dispatch_time_t)0ull)
#define DISPATCH_TIME_FOREVER (~0ull)
#define NSEC_PER_SEC 1000000000ull
#define NSEC_PER_MSEC 1000000ull
#define NSEC_PER_USEC 1000ull
#define USEC_PER_SEC 1000000ull

#define DISPATCH_QUEUE_SERIAL NULL
extern const dispatch_queue_attr_t _dispatch_queue_attr_concurrent;
#define DISPATCH_QUEUE_CONCURRENT (_dispatch_queue_attr_concurrent)

#define DISPATCH_QUEUE_PRIORITY_HIGH 2
#define DISPATCH_QUEUE_PRIORITY_DEFAULT 0
#define DISPATCH_QUEUE_PRIORITY_LOW (-2)
#define DISPATCH_QUEUE_PRIORITY_BACKGROUND INT16_MIN

#define QOS_CLASS_USER_INTERACTIVE 0x21
#define QOS_CLASS_USER_INITIATED 0x19
#define QOS_CLASS_DEFAULT 0x15
#define QOS_CLASS_UTILITY 0x11
#define QOS_CLASS_BACKGROUND 0x09

dispatch_queue_t dispatch_get_main_queue(void);
dispatch_queue_t dispatch_get_global_queue(intptr_t identifier, uintptr_t flags);
dispatch_queue_t dispatch_queue_create(const char *label, dispatch_queue_attr_t attr);
void dispatch_async(dispatch_queue_t queue, dispatch_block_t block);
void dispatch_sync(dispatch_queue_t queue, dispatch_block_t block);
void dispatch_after(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block);
void dispatch_once(dispatch_once_t *predicate, dispatch_block_t block);
dispatch_time_t dispatch_time(dispatch_time_t when, int64_t delta);

dispatch_semaphore_t dispatch_semaphore_create(intptr_t value);
intptr_t dispatch_semaphore_wait(dispatch_semaphore_t dsema, dispatch_time_t timeout);
intptr_t dispatch_semaphore_signal(dispatch_semaphore_t dsema);

dispatch_group_t dispatch_group_create(void);
void dispatch_group_async(dispatch_group_t group, dispatch_queue_t queue, dispatch_block_t block);
void dispatch_group_enter(dispatch_group_t group);
void dispatch_group_leave(dispatch_group_t group);
intptr_t dispatch_group_wait(dispatch_group_t group, dispatch_time_t timeout);

typedef const struct dispatch_source_type_s *dispatch_source_type_t;
extern const struct dispatch_source_type_s _dispatch_source_type_timer;
extern const struct dispatch_source_type_s _dispatch_source_type_signal;
#define DISPATCH_SOURCE_TYPE_TIMER (&_dispatch_source_type_timer)
#define DISPATCH_SOURCE_TYPE_SIGNAL (&_dispatch_source_type_signal)
dispatch_source_t dispatch_source_create(dispatch_source_type_t type, uintptr_t handle, uintptr_t mask, dispatch_queue_t queue);
void dispatch_source_set_timer(dispatch_source_t source, dispatch_time_t start, uint64_t interval, uint64_t leeway);
void dispatch_source_set_event_handler(dispatch_source_t source, dispatch_block_t handler);
void dispatch_source_cancel(dispatch_source_t source);
void dispatch_resume(dispatch_object_t object);
void dispatch_suspend(dispatch_object_t object);
#endif
""",
    # ---- CoreFoundation.framework ----
    "frameworks/CoreFoundation.framework/Headers/CoreFoundation.h": r"""
#ifndef _COREFOUNDATION_H_
#define _COREFOUNDATION_H_
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <objc/objc.h>

typedef uint8_t UInt8;
typedef uint16_t UInt16;
typedef uint32_t UInt32;
typedef uint64_t UInt64;
typedef int8_t SInt8;
typedef int16_t SInt16;
typedef int32_t SInt32;
typedef int64_t SInt64;
typedef int32_t OSStatus;
typedef uint32_t FourCharCode;
typedef FourCharCode OSType;
enum { noErr = 0 };

typedef long CFIndex;
typedef unsigned long CFTypeID;
typedef unsigned long CFOptionFlags;
typedef unsigned long CFHashCode;
typedef double CFTimeInterval;
typedef CFTimeInterval CFAbsoluteTime;
typedef unsigned char Boolean;

typedef const void *CFTypeRef;
typedef const struct __CFAllocator *CFAllocatorRef;
typedef const struct __CFString *CFStringRef;
typedef struct __CFString *CFMutableStringRef;
typedef const struct __CFData *CFDataRef;
typedef struct __CFData *CFMutableDataRef;
typedef const struct __CFArray *CFArrayRef;
typedef struct __CFArray *CFMutableArrayRef;
typedef const struct __CFDictionary *CFDictionaryRef;
typedef struct __CFDictionary *CFMutableDictionaryRef;
typedef const struct __CFNumber *CFNumberRef;
typedef const struct __CFBoolean *CFBooleanRef;
typedef const struct __CFError *CFErrorRef;
typedef const struct __CFURL *CFURLRef;
typedef struct __CFRunLoop *CFRunLoopRef;

extern const CFAllocatorRef kCFAllocatorDefault;
extern const CFBooleanRef kCFBooleanTrue;
extern const CFBooleanRef kCFBooleanFalse;

#define CFSTR(cStr) ((CFStringRef)__builtin___CFStringMakeConstantString("" cStr ""))

CFTypeRef CFRetain(CFTypeRef cf);
void CFRelease(CFTypeRef cf);
CFTypeID CFGetTypeID(CFTypeRef cf);

typedef struct {
    CFIndex version;
    const void *(*retain)(CFAllocatorRef, const void *);
    void (*release)(CFAllocatorRef, const void *);
    CFStringRef (*copyDescription)(const void *);
    Boolean (*equal)(const void *, const void *);
    CFHashCode (*hash)(const void *);
} CFDictionaryKeyCallBacks;

typedef struct {
    CFIndex version;
    const void *(*retain)(CFAllocatorRef, const void *);
    void (*release)(CFAllocatorRef, const void *);
    CFStringRef (*copyDescription)(const void *);
    Boolean (*equal)(const void *, const void *);
} CFDictionaryValueCallBacks;

extern const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks;
extern const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks;

typedef struct {
    CFIndex version;
    const void *(*retain)(CFAllocatorRef, const void *);
    void (*release)(CFAllocatorRef, const void *);
    CFStringRef (*copyDescription)(const void *);
    Boolean (*equal)(const void *, const void *);
} CFArrayCallBacks;
extern const CFArrayCallBacks kCFTypeArrayCallBacks;

CFDictionaryRef CFDictionaryCreate(CFAllocatorRef allocator, const void **keys, const void **values, CFIndex numValues, const CFDictionaryKeyCallBacks *keyCallBacks, const CFDictionaryValueCallBacks *valueCallBacks);
CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef allocator, CFIndex capacity, const CFDictionaryKeyCallBacks *keyCallBacks, const CFDictionaryValueCallBacks *valueCallBacks);
void CFDictionarySetValue(CFMutableDictionaryRef theDict, const void *key, const void *value);
const void *CFDictionaryGetValue(CFDictionaryRef theDict, const void *key);
Boolean CFDictionaryContainsKey(CFDictionaryRef theDict, const void *key);
CFIndex CFDictionaryGetCount(CFDictionaryRef theDict);
CFTypeID CFDictionaryGetTypeID(void);

CFArrayRef CFArrayCreate(CFAllocatorRef allocator, const void **values, CFIndex numValues, const CFArrayCallBacks *callBacks);
CFIndex CFArrayGetCount(CFArrayRef theArray);
const void *CFArrayGetValueAtIndex(CFArrayRef theArray, CFIndex idx);

typedef CFIndex CFNumberType;
enum {
    kCFNumberSInt8Type = 1,
    kCFNumberSInt16Type = 2,
    kCFNumberSInt32Type = 3,
    kCFNumberSInt64Type = 4,
    kCFNumberFloat32Type = 5,
    kCFNumberFloat64Type = 6,
    kCFNumberCharType = 7,
    kCFNumberShortType = 8,
    kCFNumberIntType = 9,
    kCFNumberLongType = 10,
    kCFNumberLongLongType = 11,
    kCFNumberFloatType = 12,
    kCFNumberDoubleType = 13,
    kCFNumberCFIndexType = 14,
    kCFNumberNSIntegerType = 15,
    kCFNumberCGFloatType = 16
};
CFNumberRef CFNumberCreate(CFAllocatorRef allocator, CFNumberType theType, const void *valuePtr);
Boolean CFNumberGetValue(CFNumberRef number, CFNumberType theType, void *valuePtr);

CFDataRef CFDataCreate(CFAllocatorRef allocator, const uint8_t *bytes, CFIndex length);
CFMutableDataRef CFDataCreateMutable(CFAllocatorRef allocator, CFIndex capacity);
CFIndex CFDataGetLength(CFDataRef theData);
const uint8_t *CFDataGetBytePtr(CFDataRef theData);
uint8_t *CFDataGetMutableBytePtr(CFMutableDataRef theData);

CFURLRef CFURLCreateFromFileSystemRepresentation(CFAllocatorRef allocator, const UInt8 *buffer, CFIndex bufLen, Boolean isDirectory);

typedef uint32_t CFStringEncoding;
enum { kCFStringEncodingUTF8 = 0x08000100u };
CFStringRef CFStringCreateWithCString(CFAllocatorRef alloc, const char *cStr, CFStringEncoding encoding);
Boolean CFStringGetCString(CFStringRef theString, char *buffer, CFIndex bufferSize, CFStringEncoding encoding);
const char *CFStringGetCStringPtr(CFStringRef theString, CFStringEncoding encoding);
CFStringRef CFErrorCopyDescription(CFErrorRef err);
CFIndex CFErrorGetCode(CFErrorRef err);
CFAbsoluteTime CFAbsoluteTimeGetCurrent(void);
#endif
""",
    # ---- Foundation.framework ----
    "frameworks/Foundation.framework/Headers/Foundation.h": r"""
#ifndef _FOUNDATION_H_
#define _FOUNDATION_H_
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <objc/objc.h>
#if TARGET_OS_OSX
#include <CoreGraphics/CoreGraphics.h>
#endif
#include <limits.h>
#include <stdarg.h>

NS_ASSUME_NONNULL_BEGIN

static inline CFTypeRef _Nullable CFBridgingRetain(id _Nullable X) {
    return (__bridge_retained CFTypeRef)X;
}
static inline id _Nullable CFBridgingRelease(CFTypeRef _Nullable X) {
    return (__bridge_transfer id)X;
}

typedef unsigned short unichar;
typedef double NSTimeInterval;
typedef struct _NSRange {
    NSUInteger location;
    NSUInteger length;
} NSRange;

static inline NSRange NSMakeRange(NSUInteger loc, NSUInteger len) {
    NSRange r = {loc, len};
    return r;
}
static inline NSUInteger NSMaxRange(NSRange range) { return range.location + range.length; }

typedef NS_OPTIONS(NSUInteger, NSSortOptions) {
    NSSortConcurrent = (1UL << 0),
    NSSortStable = (1UL << 4)
};

typedef NS_ENUM(NSInteger, NSComparisonResult) {
    NSOrderedAscending = -1L,
    NSOrderedSame = 0,
    NSOrderedDescending = 1
};

typedef NS_OPTIONS(NSUInteger, NSStringCompareOptions) {
    NSCaseInsensitiveSearch = 1,
    NSLiteralSearch = 2,
    NSBackwardsSearch = 4,
    NSAnchoredSearch = 8,
    NSNumericSearch = 64,
    NSRegularExpressionSearch = 1024
};

typedef NSUInteger NSStringEncoding;
enum {
    NSASCIIStringEncoding = 1,
    NSUTF8StringEncoding = 4
};

typedef NS_ENUM(NSUInteger, NSPropertyListFormat) {
    NSPropertyListOpenStepFormat = 1,
    NSPropertyListXMLFormat_v1_0 = 100,
    NSPropertyListBinaryFormat_v1_0 = 200
};

typedef NS_OPTIONS(NSUInteger, NSPropertyListMutabilityOptions) {
    NSPropertyListImmutable = 0,
    NSPropertyListMutableContainers = 1,
    NSPropertyListMutableContainersAndLeaves = 2
};

typedef NS_OPTIONS(NSUInteger, NSJSONReadingOptions) {
    NSJSONReadingMutableContainers = (1UL << 0),
    NSJSONReadingMutableLeaves = (1UL << 1),
    NSJSONReadingFragmentsAllowed = (1UL << 2),
    NSJSONReadingAllowFragments = NSJSONReadingFragmentsAllowed
};

typedef NS_OPTIONS(NSUInteger, NSJSONWritingOptions) {
    NSJSONWritingPrettyPrinted = (1UL << 0),
    NSJSONWritingSortedKeys = (1UL << 1),
    NSJSONWritingWithoutEscapingSlashes = (1UL << 3)
};

typedef NS_OPTIONS(NSUInteger, NSDataBase64DecodingOptions) {
    NSDataBase64DecodingIgnoreUnknownCharacters = 1UL << 0
};

typedef NS_OPTIONS(NSUInteger, NSDataBase64EncodingOptions) {
    NSDataBase64Encoding64CharacterLineLength = 1UL << 0,
    NSDataBase64Encoding76CharacterLineLength = 1UL << 1
};

typedef NS_OPTIONS(NSUInteger, NSDataWritingOptions) {
    NSDataWritingAtomic = 1UL << 0
};

typedef struct {
    unsigned long state;
    id __unsafe_unretained _Nullable * _Nullable itemsPtr;
    unsigned long * _Nullable mutationsPtr;
    unsigned long extra[5];
} NSFastEnumerationState;

@protocol NSFastEnumeration
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained _Nullable [_Nonnull])buffer count:(NSUInteger)len;
@end

@class NSString, NSAttributedString, NSError, NSData, NSNumber, NSURL, NSDate, NSNotification, NSTimeZone, NSLocale, NSCharacterSet, NSMutableString, NSMutableData, NSValue, NSIndexPath, NSBundle, NSThread, NSRunLoop, NSFileManager, NSProcessInfo, NSUserDefaults, NSUUID, NSRegularExpression, NSTextCheckingResult, NSURLSession, NSURLSessionConfiguration, NSURLSessionTask, NSURLSessionDataTask, NSURLRequest, NSURLResponse, NSURLAuthenticationChallenge, NSURLCredential, NSURLProtectionSpace, NSPipe, NSTask, NSFileHandle, NSNotificationCenter, NSOperationQueue, NSInvocation, NSMethodSignature, NSUserActivity;

@protocol NSObject
- (BOOL)isEqual:(nullable id)object;
@property (readonly) NSUInteger hash;
@property (readonly) Class superclass;
- (Class)class;
- (instancetype)self;
- (nullable id)performSelector:(SEL)aSelector;
- (nullable id)performSelector:(SEL)aSelector withObject:(nullable id)object;
- (nullable id)performSelector:(SEL)aSelector withObject:(nullable id)object1 withObject:(nullable id)object2;
- (BOOL)isKindOfClass:(Class)aClass;
- (BOOL)isMemberOfClass:(Class)aClass;
- (BOOL)conformsToProtocol:(Protocol *)aProtocol;
- (BOOL)respondsToSelector:(SEL)aSelector;
@property (readonly, copy) NSString *description;
@optional
@property (readonly, copy) NSString *debugDescription;
@end

@protocol NSCopying
- (id)copyWithZone:(nullable void *)zone;
@end

@protocol NSMutableCopying
- (id)mutableCopyWithZone:(nullable void *)zone;
@end

@protocol NSSecureCoding
@end

__attribute__((objc_root_class))
@interface NSObject <NSObject>
+ (void)load;
+ (void)initialize;
+ (instancetype)alloc;
+ (instancetype)new;
- (instancetype)init;
- (id)copy;
- (id)mutableCopy;
- (void)dealloc;
+ (Class)class;
+ (BOOL)instancesRespondToSelector:(SEL)aSelector;
+ (BOOL)isSubclassOfClass:(Class)aClass;
- (nullable id)valueForKey:(NSString *)key;
- (void)setValue:(nullable id)value forKey:(NSString *)key;
- (nullable id)valueForKeyPath:(NSString *)keyPath;
- (void)setValue:(nullable id)value forKeyPath:(NSString *)keyPath;
- (nullable NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector;
- (nullable id)forwardingTargetForSelector:(SEL)aSelector;
- (void)forwardInvocation:(NSInvocation *)anInvocation;
@end

@interface NSEnumerator<ObjectType> : NSObject <NSFastEnumeration>
- (nullable ObjectType)nextObject;
@end

@interface NSDirectoryEnumerator<ObjectType> : NSEnumerator<ObjectType>
- (void)skipDescendants;
@end

// Parameterized collection interfaces declared before NSString so NSArray<NSString *> works.
@interface NSArray<__covariant ObjectType> : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (nullable, nonatomic, readonly) ObjectType firstObject;
@property (nullable, nonatomic, readonly) ObjectType lastObject;
+ (instancetype)array;
+ (instancetype)arrayWithObject:(ObjectType)anObject;
+ (instancetype)arrayWithObjects:(ObjectType)firstObj, ... NS_REQUIRES_NIL_TERMINATION;
+ (instancetype)arrayWithObjects:(const ObjectType _Nonnull [_Nullable])objects count:(NSUInteger)cnt;
+ (instancetype)arrayWithArray:(NSArray<ObjectType> *)array;
- (ObjectType)objectAtIndex:(NSUInteger)index;
- (ObjectType)objectAtIndexedSubscript:(NSUInteger)idx;
- (BOOL)containsObject:(ObjectType)anObject;
- (NSUInteger)indexOfObject:(ObjectType)anObject;
- (NSEnumerator<ObjectType> *)objectEnumerator;
- (NSEnumerator<ObjectType> *)reverseObjectEnumerator;
- (NSArray<ObjectType> *)sortedArrayUsingComparator:(NSComparisonResult (^)(ObjectType obj1, ObjectType obj2))cmptr;
- (NSArray<ObjectType> *)sortedArrayWithOptions:(NSSortOptions)opts usingComparator:(NSComparisonResult (^)(ObjectType obj1, ObjectType obj2))cmptr;
- (NSArray<ObjectType> *)arrayByAddingObject:(ObjectType)anObject;
- (NSArray<ObjectType> *)arrayByAddingObjectsFromArray:(NSArray<ObjectType> *)otherArray;
- (NSArray<ObjectType> *)subarrayWithRange:(NSRange)range;
- (NSString *)componentsJoinedByString:(NSString *)separator;
@end

@interface NSEnumerator<ObjectType> (NSExtendedEnumerator)
@property (readonly, copy) NSArray<ObjectType> *allObjects;
@end

@interface NSMutableArray<ObjectType> : NSArray<ObjectType>
+ (instancetype)arrayWithCapacity:(NSUInteger)numItems;
- (void)addObject:(ObjectType)anObject;
- (void)addObjectsFromArray:(NSArray<ObjectType> *)otherArray;
- (void)insertObject:(ObjectType)anObject atIndex:(NSUInteger)index;
- (void)removeLastObject;
- (void)removeObjectAtIndex:(NSUInteger)index;
- (void)removeObject:(ObjectType)anObject;
- (void)removeAllObjects;
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(ObjectType)anObject;
- (void)setObject:(ObjectType)obj atIndexedSubscript:(NSUInteger)idx;
- (void)sortUsingComparator:(NSComparisonResult (^)(ObjectType obj1, ObjectType obj2))cmptr;
@end

@interface NSSet<__covariant ObjectType> : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
+ (instancetype)set;
+ (instancetype)setWithObject:(ObjectType)object;
+ (instancetype)setWithArray:(NSArray<ObjectType> *)array;
- (BOOL)containsObject:(ObjectType)anObject;
- (nullable ObjectType)anyObject;
@end

@interface NSMutableSet<ObjectType> : NSSet<ObjectType>
+ (instancetype)setWithCapacity:(NSUInteger)numItems;
- (void)addObject:(ObjectType)object;
- (void)removeObject:(ObjectType)object;
- (void)removeAllObjects;
@end

typedef NS_OPTIONS(NSUInteger, NSPointerFunctionsOptions) {
    NSPointerFunctionsStrongMemory = (0UL << 0),
    NSPointerFunctionsObjectPersonality = (0UL << 8),
    NSPointerFunctionsObjectPointerPersonality = (2UL << 8)
};

@interface NSHashTable<ObjectType> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<ObjectType> *allObjects;
+ (NSHashTable<ObjectType> *)weakObjectsHashTable;
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options capacity:(NSUInteger)initialCapacity;
- (BOOL)containsObject:(nullable ObjectType)anObject;
- (void)addObject:(nullable ObjectType)object;
- (void)removeObject:(nullable ObjectType)object;
- (void)removeAllObjects;
@end

@interface NSDictionary<__covariant KeyType, __covariant ObjectType> : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<KeyType> *allKeys;
@property (readonly, copy) NSArray<ObjectType> *allValues;
+ (instancetype)dictionary;
+ (instancetype)dictionaryWithObjects:(const ObjectType _Nonnull [_Nullable])objects forKeys:(const KeyType <NSCopying> _Nonnull [_Nullable])keys count:(NSUInteger)cnt;
+ (instancetype)dictionaryWithDictionary:(NSDictionary<KeyType, ObjectType> *)dict;
+ (nullable NSDictionary<KeyType, ObjectType> *)dictionaryWithContentsOfFile:(NSString *)path;
- (nullable ObjectType)objectForKey:(KeyType)aKey;
- (nullable ObjectType)objectForKeyedSubscript:(KeyType)key;
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(KeyType key, ObjectType obj, BOOL *stop))block;
@end

@interface NSMutableDictionary<KeyType, ObjectType> : NSDictionary<KeyType, ObjectType>
+ (instancetype)dictionaryWithCapacity:(NSUInteger)numItems;
- (void)setObject:(ObjectType)anObject forKey:(KeyType <NSCopying>)aKey;
- (void)setObject:(nullable ObjectType)obj forKeyedSubscript:(KeyType <NSCopying>)key;
- (void)removeObjectForKey:(KeyType)aKey;
- (void)removeAllObjects;
- (void)addEntriesFromDictionary:(NSDictionary<KeyType, ObjectType> *)otherDictionary;
@end

typedef NSString *NSNotificationName;
typedef NSString *NSErrorDomain;
typedef NSString *NSErrorUserInfoKey;
typedef NSString *NSRunLoopMode;
extern NSRunLoopMode const NSDefaultRunLoopMode;
extern NSRunLoopMode const NSRunLoopCommonModes;
extern NSErrorUserInfoKey const NSLocalizedDescriptionKey;
extern NSErrorDomain const NSPOSIXErrorDomain;
extern NSString * const NSUserActivityTypeBrowsingWeb;

@interface NSString : NSObject <NSCopying, NSMutableCopying>
@property (readonly) NSUInteger length;
@property (readonly, nullable) const char *UTF8String;
@property (readonly) double doubleValue;
@property (readonly) float floatValue;
@property (readonly) int intValue;
@property (readonly) NSInteger integerValue;
@property (readonly) long long longLongValue;
@property (readonly) BOOL boolValue;
@property (readonly, copy) NSString *lowercaseString;
@property (readonly, copy) NSString *uppercaseString;
@property (readonly, copy) NSString *lastPathComponent;
@property (readonly, copy) NSString *pathExtension;
@property (readonly, copy) NSString *stringByDeletingLastPathComponent;
@property (readonly, copy) NSString *stringByDeletingPathExtension;
@property (readonly, copy) NSString *stringByStandardizingPath;
@property (readonly, copy) NSString *stringByResolvingSymlinksInPath;
@property (readonly, copy) NSString *stringByExpandingTildeInPath;
@property (readonly, copy) NSArray<NSString *> *pathComponents;
@property (readonly) const char *fileSystemRepresentation;
+ (instancetype)string;
+ (instancetype)stringWithFormat:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
+ (nullable instancetype)stringWithUTF8String:(const char *)nullTerminatedCString;
+ (nullable instancetype)stringWithContentsOfFile:(NSString *)path encoding:(NSStringEncoding)enc error:(NSError * _Nullable * _Nullable)error;
- (nullable instancetype)initWithUTF8String:(const char *)nullTerminatedCString;
- (nullable instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding;
- (nullable instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)len encoding:(NSStringEncoding)encoding;
- (instancetype)initWithFormat:(NSString *)format arguments:(va_list)argList NS_FORMAT_FUNCTION(1, 0);
- (uint16_t)characterAtIndex:(NSUInteger)index;
- (BOOL)isEqualToString:(NSString *)aString;
- (NSComparisonResult)compare:(NSString *)string;
- (NSComparisonResult)compare:(NSString *)string options:(NSStringCompareOptions)mask;
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)string;
- (BOOL)hasPrefix:(NSString *)str;
- (BOOL)hasSuffix:(NSString *)str;
- (BOOL)containsString:(NSString *)str;
- (BOOL)localizedCaseInsensitiveContainsString:(NSString *)str;
- (NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)index;
- (NSRange)rangeOfString:(NSString *)searchString;
- (NSRange)rangeOfString:(NSString *)searchString options:(NSStringCompareOptions)mask;
- (NSString *)substringFromIndex:(NSUInteger)from;
- (NSString *)substringToIndex:(NSUInteger)to;
- (NSString *)substringWithRange:(NSRange)range;
- (NSString *)stringByAppendingString:(NSString *)aString;
- (NSString *)stringByAppendingFormat:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
- (NSString *)stringByAppendingPathComponent:(NSString *)str;
- (NSString *)stringByAppendingPathExtension:(NSString *)str;
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)target withString:(NSString *)replacement;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)target withString:(NSString *)replacement options:(NSStringCompareOptions)options range:(NSRange)searchRange;
- (NSArray<NSString *> *)componentsSeparatedByString:(NSString *)separator;
- (NSArray<NSString *> *)componentsSeparatedByCharactersInSet:(NSCharacterSet *)separator;
- (void)enumerateLinesUsingBlock:(void (^)(NSString *line, BOOL *stop))block;
- (nullable NSData *)dataUsingEncoding:(NSStringEncoding)encoding;
- (void)getCharacters:(unichar *)buffer range:(NSRange)range;
+ (instancetype)stringWithCharacters:(const unichar *)characters length:(NSUInteger)length;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile encoding:(NSStringEncoding)enc error:(NSError * _Nullable * _Nullable)error;
@end

@interface NSMutableString : NSString
+ (instancetype)stringWithCapacity:(NSUInteger)capacity;
- (void)appendString:(NSString *)aString;
- (void)appendFormat:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)aString;
- (NSUInteger)replaceOccurrencesOfString:(NSString *)target withString:(NSString *)replacement options:(NSStringCompareOptions)options range:(NSRange)searchRange;
@end

@interface NSCharacterSet : NSObject
@property (class, readonly, copy) NSCharacterSet *whitespaceCharacterSet;
@property (class, readonly, copy) NSCharacterSet *whitespaceAndNewlineCharacterSet;
@property (class, readonly, copy) NSCharacterSet *newlineCharacterSet;
@property (class, readonly, copy) NSCharacterSet *alphanumericCharacterSet;
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)aString;
@property (readonly, copy) NSCharacterSet *invertedSet;
@end

@interface NSNumber : NSObject <NSCopying>
@property (readonly) char charValue;
@property (readonly) unsigned char unsignedCharValue;
@property (readonly) short shortValue;
@property (readonly) unsigned short unsignedShortValue;
@property (readonly) int intValue;
@property (readonly) unsigned int unsignedIntValue;
@property (readonly) long longValue;
@property (readonly) unsigned long unsignedLongValue;
@property (readonly) long long longLongValue;
@property (readonly) unsigned long long unsignedLongLongValue;
@property (readonly) float floatValue;
@property (readonly) double doubleValue;
@property (readonly) BOOL boolValue;
@property (readonly) NSInteger integerValue;
@property (readonly) NSUInteger unsignedIntegerValue;
@property (readonly, copy) NSString *stringValue;
+ (NSNumber *)numberWithChar:(char)value;
+ (NSNumber *)numberWithUnsignedChar:(unsigned char)value;
+ (NSNumber *)numberWithShort:(short)value;
+ (NSNumber *)numberWithUnsignedShort:(unsigned short)value;
+ (NSNumber *)numberWithInt:(int)value;
+ (NSNumber *)numberWithUnsignedInt:(unsigned int)value;
+ (NSNumber *)numberWithLong:(long)value;
+ (NSNumber *)numberWithUnsignedLong:(unsigned long)value;
+ (NSNumber *)numberWithLongLong:(long long)value;
+ (NSNumber *)numberWithUnsignedLongLong:(unsigned long long)value;
+ (NSNumber *)numberWithFloat:(float)value;
+ (NSNumber *)numberWithDouble:(double)value;
+ (NSNumber *)numberWithBool:(BOOL)value;
+ (NSNumber *)numberWithInteger:(NSInteger)value;
+ (NSNumber *)numberWithUnsignedInteger:(NSUInteger)value;
@end

#if TARGET_OS_OSX
typedef CGPoint NSPoint;
typedef CGSize NSSize;
typedef CGRect NSRect;
static inline CGRect NSRectToCGRect(NSRect nsrect) { return nsrect; }
static inline NSRect NSRectFromCGRect(CGRect cgrect) { return cgrect; }
#endif

@interface NSValue : NSObject <NSCopying>
+ (NSValue *)valueWithPointer:(nullable const void *)pointer;
@property (nullable, readonly) void *pointerValue;
#if TARGET_OS_OSX
@property (readonly) NSRect rectValue;
@property (readonly) NSPoint pointValue;
@property (readonly) NSSize sizeValue;
#endif
@end

@interface NSNull : NSObject
+ (NSNull *)null;
@end

@interface NSData : NSObject <NSCopying, NSMutableCopying>
@property (readonly) NSUInteger length;
@property (readonly) const void *bytes;
+ (instancetype)data;
+ (instancetype)dataWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
+ (nullable instancetype)dataWithContentsOfFile:(NSString *)path;
+ (nullable instancetype)dataWithContentsOfFile:(NSString *)path options:(NSUInteger)readOptionsMask error:(NSError * _Nullable * _Nullable)errorPtr;
- (nullable instancetype)initWithBase64EncodedString:(NSString *)base64String options:(NSDataBase64DecodingOptions)options;
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)options;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile;
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)writeOptionsMask error:(NSError * _Nullable * _Nullable)errorPtr;
@end

@interface NSMutableData : NSData
@property (readonly) void *mutableBytes;
@property NSUInteger length;
+ (nullable instancetype)dataWithLength:(NSUInteger)length;
+ (nullable instancetype)dataWithCapacity:(NSUInteger)aNumItems;
- (void)appendBytes:(const void *)bytes length:(NSUInteger)length;
- (void)appendData:(NSData *)other;
@end

@interface NSException : NSObject
@property (readonly, copy) NSString *name;
@property (nullable, readonly, copy) NSString *reason;
@end

@interface NSError : NSObject
@property (readonly, copy) NSErrorDomain domain;
@property (readonly) NSInteger code;
@property (readonly, copy) NSDictionary<NSErrorUserInfoKey, id> *userInfo;
@property (readonly, copy) NSString *localizedDescription;
+ (instancetype)errorWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(nullable NSDictionary<NSErrorUserInfoKey, id> *)dict;
@end

@interface NSURL : NSObject <NSCopying>
@property (nullable, readonly, copy) NSString *absoluteString;
@property (nullable, readonly, copy) NSString *scheme;
@property (nullable, readonly, copy) NSString *host;
@property (nullable, readonly, copy) NSNumber *port;
@property (nullable, readonly, copy) NSString *path;
+ (nullable instancetype)URLWithString:(NSString *)URLString;
+ (NSURL *)fileURLWithPath:(NSString *)path;
+ (NSURL *)fileURLWithPath:(NSString *)path isDirectory:(BOOL)isDir;
@end

@interface NSUserActivity : NSObject
@property (readonly, copy) NSString *activityType;
@property (nullable, copy) NSURL *webpageURL;
- (instancetype)initWithActivityType:(NSString *)activityType;
@end

@interface NSDate : NSObject <NSCopying>
@property (readonly) NSTimeInterval timeIntervalSince1970;
@property (readonly) NSTimeInterval timeIntervalSinceNow;
+ (instancetype)date;
+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)secs;
+ (instancetype)dateWithTimeIntervalSince1970:(NSTimeInterval)secs;
+ (instancetype)distantFuture;
@end

@interface NSTimeZone : NSObject
@property (class, readonly, copy) NSTimeZone *localTimeZone;
@property (class, copy) NSTimeZone *defaultTimeZone;
@property (class, readonly, copy) NSTimeZone *systemTimeZone;
@property (readonly, copy) NSString *name;
+ (nullable instancetype)timeZoneWithName:(NSString *)tzName;
+ (void)resetSystemTimeZone;
@end

@interface NSLocale : NSObject
@property (class, readonly, copy) NSLocale *currentLocale;
@property (readonly, copy) NSString *localeIdentifier;
@end

@interface NSUUID : NSObject
@property (readonly, copy) NSString *UUIDString;
+ (instancetype)UUID;
- (nullable instancetype)initWithUUIDString:(NSString *)string;
@end

@interface NSBundle : NSObject
@property (class, readonly, strong) NSBundle *mainBundle;
@property (nullable, readonly, copy) NSString *bundleIdentifier;
@property (readonly, copy) NSString *bundlePath;
@property (nullable, readonly, copy) NSString *executablePath;
@property (nullable, readonly, copy) NSDictionary<NSString *, id> *infoDictionary;
+ (nullable instancetype)bundleWithPath:(NSString *)path;
- (BOOL)load;
- (BOOL)loadAndReturnError:(NSError * _Nullable * _Nullable)error;
- (nullable Class)classNamed:(NSString *)className;
@end

@interface NSThread : NSObject
@property (class, readonly) BOOL isMainThread;
@property (class, readonly, strong) NSThread *currentThread;
+ (void)sleepForTimeInterval:(NSTimeInterval)ti;
@end

@interface NSRunLoop : NSObject
@property (class, readonly, strong) NSRunLoop *currentRunLoop;
@property (class, readonly, strong) NSRunLoop *mainRunLoop;
- (void)runUntilDate:(NSDate *)limitDate;
- (BOOL)runMode:(NSRunLoopMode)mode beforeDate:(NSDate *)limitDate;
@end

typedef NSString *NSFileAttributeKey;
typedef NSString *NSFileAttributeType;
extern NSFileAttributeKey const NSFilePosixPermissions;
extern NSFileAttributeKey const NSFileSize;
extern NSFileAttributeKey const NSFileType;
extern NSFileAttributeType const NSFileTypeDirectory;
extern NSFileAttributeType const NSFileTypeRegular;
extern NSFileAttributeType const NSFileTypeSymbolicLink;

@interface NSFileManager : NSObject
@property (class, readonly, strong) NSFileManager *defaultManager;
- (BOOL)fileExistsAtPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(nullable BOOL *)isDirectory;
- (BOOL)isReadableFileAtPath:(NSString *)path;
- (BOOL)isExecutableFileAtPath:(NSString *)path;
- (NSString *)stringWithFileSystemRepresentation:(const char *)str length:(NSUInteger)len;
- (nullable NSDirectoryEnumerator<NSString *> *)enumeratorAtPath:(NSString *)path;
- (BOOL)createDirectoryAtPath:(NSString *)path withIntermediateDirectories:(BOOL)createIntermediates attributes:(nullable NSDictionary<NSFileAttributeKey, id> *)attributes error:(NSError * _Nullable * _Nullable)error;
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError * _Nullable * _Nullable)error;
- (BOOL)copyItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError * _Nullable * _Nullable)error;
- (BOOL)moveItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError * _Nullable * _Nullable)error;
- (BOOL)createSymbolicLinkAtPath:(NSString *)path withDestinationPath:(NSString *)destPath error:(NSError * _Nullable * _Nullable)error;
- (nullable NSString *)destinationOfSymbolicLinkAtPath:(NSString *)path error:(NSError * _Nullable * _Nullable)error;
- (nullable NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError * _Nullable * _Nullable)error;
- (nullable NSDictionary<NSFileAttributeKey, id> *)attributesOfItemAtPath:(NSString *)path error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setAttributes:(NSDictionary<NSFileAttributeKey, id> *)attributes ofItemAtPath:(NSString *)path error:(NSError * _Nullable * _Nullable)error;
@end

typedef NS_OPTIONS(uint64_t, NSActivityOptions) {
    NSActivityIdleDisplaySleepDisabled = (1ULL << 40),
    NSActivityIdleSystemSleepDisabled = (1ULL << 20),
    NSActivitySuddenTerminationDisabled = (1ULL << 14),
    NSActivityAutomaticTerminationDisabled = (1ULL << 15),
    NSActivityUserInitiated = (0x00FFFFFFULL | NSActivityIdleSystemSleepDisabled),
    NSActivityUserInitiatedAllowingIdleSystemSleep = (NSActivityUserInitiated & ~NSActivityIdleSystemSleepDisabled),
    NSActivityLatencyCritical = 0xFF00000000ULL,
};

@interface NSAttributedString : NSObject
@property (readonly, copy) NSString *string;
@end

@interface NSProcessInfo : NSObject
@property (class, readonly, strong) NSProcessInfo *processInfo;
@property (readonly, copy) NSDictionary<NSString *, NSString *> *environment;
@property (readonly, copy) NSArray<NSString *> *arguments;
@property (readonly) int processIdentifier;
@property (readonly, copy) NSString *processName;
@property (readonly) unsigned long long physicalMemory;
@property (readonly) NSTimeInterval systemUptime;
- (id<NSObject>)beginActivityWithOptions:(NSActivityOptions)options reason:(NSString *)reason;
- (void)endActivity:(id<NSObject>)activity;
@end

@interface NSUserDefaults : NSObject
@property (class, readonly, strong) NSUserDefaults *standardUserDefaults;
- (nullable id)objectForKey:(NSString *)defaultName;
- (nullable NSArray<NSString *> *)stringArrayForKey:(NSString *)defaultName;
- (void)setObject:(nullable id)value forKey:(NSString *)defaultName;
- (void)removeObjectForKey:(NSString *)defaultName;
- (BOOL)synchronize;
- (void)setBool:(BOOL)value forKey:(NSString *)defaultName;
- (BOOL)boolForKey:(NSString *)defaultName;
@end

@interface NSNotification : NSObject
@property (readonly, copy) NSNotificationName name;
@property (nullable, readonly, retain) id object;
@property (nullable, readonly, copy) NSDictionary *userInfo;
@end

@interface NSNotificationCenter : NSObject
@property (class, readonly, strong) NSNotificationCenter *defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)aSelector name:(nullable NSNotificationName)aName object:(nullable id)anObject;
- (id<NSObject>)addObserverForName:(nullable NSNotificationName)name object:(nullable id)obj queue:(nullable NSOperationQueue *)queue usingBlock:(void (^)(NSNotification *note))block;
- (void)postNotificationName:(NSNotificationName)aName object:(nullable id)anObject;
- (void)postNotificationName:(NSNotificationName)aName object:(nullable id)anObject userInfo:(nullable NSDictionary *)aUserInfo;
- (void)removeObserver:(id)observer;
@end

@interface NSOperationQueue : NSObject
@property (class, readonly, strong) NSOperationQueue *mainQueue;
- (void)addOperationWithBlock:(void (^)(void))block;
@end

@interface NSPropertyListSerialization : NSObject
+ (nullable id)propertyListWithData:(NSData *)data options:(NSPropertyListMutabilityOptions)opt format:(nullable NSPropertyListFormat *)format error:(out NSError * _Nullable * _Nullable)error;
+ (nullable NSData *)dataWithPropertyList:(id)plist format:(NSPropertyListFormat)format options:(NSUInteger)opt error:(out NSError * _Nullable * _Nullable)error;
@end

@interface NSJSONSerialization : NSObject
+ (nullable id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError * _Nullable * _Nullable)error;
+ (nullable NSData *)dataWithJSONObject:(id)obj options:(NSJSONWritingOptions)opt error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)isValidJSONObject:(id)obj;
@end

@interface NSURLProtectionSpace : NSObject
@property (readonly, copy) NSString *host;
@property (readonly) NSInteger port;
@property (readonly, copy) NSString *authenticationMethod;
@property (nullable, readonly) void *serverTrust;
@end

extern NSString * const NSURLAuthenticationMethodServerTrust;

@interface NSURLCredential : NSObject
+ (NSURLCredential *)credentialForTrust:(void *)trust;
@end

@interface NSURLAuthenticationChallenge : NSObject
@property (readonly, strong) NSURLProtectionSpace *protectionSpace;
@end

typedef NS_ENUM(NSInteger, NSURLSessionAuthChallengeDisposition) {
    NSURLSessionAuthChallengeUseCredential = 0,
    NSURLSessionAuthChallengePerformDefaultHandling = 1,
    NSURLSessionAuthChallengeCancelAuthenticationChallenge = 2,
    NSURLSessionAuthChallengeRejectProtectionSpace = 3
};

@protocol NSURLSessionDelegate <NSObject>
@optional
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition disposition, NSURLCredential * _Nullable credential))completionHandler;
@end

@protocol NSURLSessionTaskDelegate <NSURLSessionDelegate>
@optional
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition disposition, NSURLCredential * _Nullable credential))completionHandler;
@end

@interface NSURLSessionConfiguration : NSObject <NSCopying>
@property (class, readonly, strong) NSURLSessionConfiguration *defaultSessionConfiguration;
@property (class, readonly, strong) NSURLSessionConfiguration *ephemeralSessionConfiguration;
@property (nullable, copy) NSDictionary *connectionProxyDictionary;
@property (nullable, copy) NSArray<Class> *protocolClasses;
@property BOOL waitsForConnectivity;
@property NSTimeInterval timeoutIntervalForRequest;
+ (NSURLSessionConfiguration *)backgroundSessionConfigurationWithIdentifier:(NSString *)identifier;
@end

@interface NSURLSession : NSObject
@property (class, readonly, strong) NSURLSession *sharedSession;
@property (readonly, copy) NSURLSessionConfiguration *configuration;
@property (nullable, readonly, retain) id<NSURLSessionDelegate> delegate;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration delegate:(nullable id<NSURLSessionDelegate>)delegate delegateQueue:(nullable NSOperationQueue *)queue;
- (void)finishTasksAndInvalidate;
- (void)invalidateAndCancel;
@end

@interface NSURLRequest : NSObject <NSCopying>
@property (nullable, readonly, copy) NSURL *URL;
@end

@interface NSURLProtocol : NSObject
@property (readonly, copy) NSURLRequest *request;
@property (nullable, readonly, retain) id client;
+ (BOOL)registerClass:(Class)protocolClass;
+ (void)unregisterClass:(Class)protocolClass;
+ (BOOL)canInitWithRequest:(NSURLRequest *)request;
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request;
- (void)startLoading;
- (void)stopLoading;
@end

@protocol NSURLProtocolClient <NSObject>
- (void)URLProtocol:(NSURLProtocol *)protocol didFailWithError:(NSError *)error;
@end

extern NSErrorDomain const NSURLErrorDomain;
enum { NSURLErrorNotConnectedToInternet = -1009 };

@interface NSInvocation : NSObject
@property SEL selector;
@property (nullable, assign) id target;
+ (NSInvocation *)invocationWithMethodSignature:(NSMethodSignature *)sig;
- (void)setArgument:(void *)argumentLocation atIndex:(NSInteger)idx;
- (void)getReturnValue:(void *)retLoc;
- (void)invoke;
- (void)invokeWithTarget:(id)target;
@end

@interface NSMethodSignature : NSObject
@property (readonly) NSUInteger numberOfArguments;
@property (readonly) NSUInteger methodReturnLength;
@property (readonly) const char *methodReturnType;
- (const char *)getArgumentTypeAtIndex:(NSUInteger)idx;
@end

@interface NSIndexPath : NSObject
@end

void NSLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
NSString *NSHomeDirectory(void);
NSString *NSTemporaryDirectory(void);
Class _Nullable NSClassFromString(NSString *aClassName);
NSString *NSStringFromClass(Class aClass);
SEL NSSelectorFromString(NSString *aSelectorName);
NSString *NSStringFromSelector(SEL aSelector);

NS_ASSUME_NONNULL_END
#endif
""",
    # ---- CoreGraphics.framework ----
    "frameworks/CoreGraphics.framework/Headers/CoreGraphics.h": r"""
#ifndef _COREGRAPHICS_H_
#define _COREGRAPHICS_H_
#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

typedef double CGFloat;

struct CGPoint { CGFloat x; CGFloat y; };
typedef struct CGPoint CGPoint;
struct CGSize { CGFloat width; CGFloat height; };
typedef struct CGSize CGSize;
struct CGRect { CGPoint origin; CGSize size; };
typedef struct CGRect CGRect;

typedef struct CGAffineTransform { CGFloat a, b, c, d, tx, ty; } CGAffineTransform;
static inline CGAffineTransform CGAffineTransformMake(CGFloat a, CGFloat b, CGFloat c, CGFloat d, CGFloat tx, CGFloat ty) {
    CGAffineTransform t = {a, b, c, d, tx, ty};
    return t;
}

extern const CGPoint CGPointZero;
extern const CGSize CGSizeZero;
extern const CGRect CGRectZero;
extern const CGRect CGRectNull;

static inline CGPoint CGPointMake(CGFloat x, CGFloat y) { CGPoint p = {x, y}; return p; }
static inline CGSize CGSizeMake(CGFloat w, CGFloat h) { CGSize s = {w, h}; return s; }
static inline CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { CGRect r = {{x, y}, {w, h}}; return r; }
static inline CGFloat CGRectGetMinX(CGRect r) { return r.origin.x; }
static inline CGFloat CGRectGetMinY(CGRect r) { return r.origin.y; }
static inline CGFloat CGRectGetMaxX(CGRect r) { return r.origin.x + r.size.width; }
static inline CGFloat CGRectGetMaxY(CGRect r) { return r.origin.y + r.size.height; }
static inline CGFloat CGRectGetMidX(CGRect r) { return r.origin.x + r.size.width * 0.5; }
static inline CGFloat CGRectGetMidY(CGRect r) { return r.origin.y + r.size.height * 0.5; }
static inline CGFloat CGRectGetWidth(CGRect r) { return r.size.width; }
static inline CGFloat CGRectGetHeight(CGRect r) { return r.size.height; }
static inline bool CGRectIsEmpty(CGRect r) { return r.size.width <= 0 || r.size.height <= 0; }
static inline bool CGRectIsNull(CGRect r) { return r.size.width < 0; }
static inline bool CGRectContainsPoint(CGRect r, CGPoint p) {
    return p.x >= r.origin.x && p.x <= r.origin.x + r.size.width && p.y >= r.origin.y && p.y <= r.origin.y + r.size.height;
}
CGRect CGRectIntersection(CGRect r1, CGRect r2);
CGRect CGRectUnion(CGRect r1, CGRect r2);
bool CGRectIntersectsRect(CGRect r1, CGRect r2);

typedef struct CGColorSpace *CGColorSpaceRef;
typedef struct CGDataProvider *CGDataProviderRef;
typedef struct CGImage *CGImageRef;
typedef struct CGContext *CGContextRef;
typedef struct CGColor *CGColorRef;

extern const CFStringRef kCGColorSpaceSRGB;

typedef enum {
    kCGImageAlphaNone = 0,
    kCGImageAlphaPremultipliedLast = 1,
    kCGImageAlphaPremultipliedFirst = 2,
    kCGImageAlphaLast = 3,
    kCGImageAlphaFirst = 4,
    kCGImageAlphaNoneSkipLast = 5,
    kCGImageAlphaNoneSkipFirst = 6,
    kCGImageAlphaOnly = 7
} CGImageAlphaInfo;

typedef enum {
    kCGBitmapAlphaInfoMask = 0x1F,
    kCGBitmapFloatInfoMask = 0xF00,
    kCGBitmapFloatComponents = (1 << 8),
    kCGBitmapByteOrderMask = 0x7000,
    kCGBitmapByteOrderDefault = (0 << 12),
    kCGBitmapByteOrder16Little = (1 << 12),
    kCGBitmapByteOrder32Little = (2 << 12),
    kCGBitmapByteOrder16Big = (3 << 12),
    kCGBitmapByteOrder32Big = (4 << 12)
} CGBitmapInfo;

typedef enum {
    kCGRenderingIntentDefault = 0
} CGColorRenderingIntent;

CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef name);
CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);
void CGColorSpaceRelease(CGColorSpaceRef space);

typedef void (*CGDataProviderReleaseDataCallback)(void *info, const void *data, size_t size);
CGDataProviderRef CGDataProviderCreateWithData(void *info, const void *data, size_t size, CGDataProviderReleaseDataCallback releaseData);
void CGDataProviderRelease(CGDataProviderRef provider);

CGImageRef CGImageCreate(size_t width, size_t height, size_t bitsPerComponent, size_t bitsPerPixel, size_t bytesPerRow, CGColorSpaceRef space, CGBitmapInfo bitmapInfo, CGDataProviderRef provider, const CGFloat *decode, bool shouldInterpolate, CGColorRenderingIntent intent);
void CGImageRelease(CGImageRef image);
size_t CGImageGetWidth(CGImageRef image);
size_t CGImageGetHeight(CGImageRef image);
size_t CGImageGetBytesPerRow(CGImageRef image);

CGContextRef CGBitmapContextCreate(void *data, size_t width, size_t height, size_t bitsPerComponent, size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo);
void CGContextRelease(CGContextRef c);
void CGContextSaveGState(CGContextRef c);
void CGContextRestoreGState(CGContextRef c);
void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy);
void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty);
void CGContextConcatCTM(CGContextRef c, CGAffineTransform transform);
void CGContextClipToRect(CGContextRef c, CGRect rect);
void CGContextClearRect(CGContextRef c, CGRect rect);
void CGContextSetRGBFillColor(CGContextRef c, CGFloat r, CGFloat g, CGFloat b, CGFloat a);
void CGContextFillRect(CGContextRef c, CGRect rect);
void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image);
CGImageRef CGBitmapContextCreateImage(CGContextRef c);
#endif
""",
    # ---- ImageIO.framework ----
    "frameworks/ImageIO.framework/Headers/ImageIO.h": r"""
#ifndef _IMAGEIO_H_
#define _IMAGEIO_H_
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>

typedef struct CGImageDestination *CGImageDestinationRef;
typedef struct CGImageSource *CGImageSourceRef;

extern const CFStringRef kCGImageDestinationLossyCompressionQuality;

CGImageDestinationRef CGImageDestinationCreateWithData(CFMutableDataRef data, CFStringRef type, size_t count, CFDictionaryRef options);
void CGImageDestinationAddImage(CGImageDestinationRef idst, CGImageRef image, CFDictionaryRef properties);
bool CGImageDestinationFinalize(CGImageDestinationRef idst);

CGImageSourceRef CGImageSourceCreateWithData(CFDataRef data, CFDictionaryRef options);
CGImageSourceRef CGImageSourceCreateWithURL(CFURLRef url, CFDictionaryRef options);
CGImageRef CGImageSourceCreateImageAtIndex(CGImageSourceRef isrc, size_t index, CFDictionaryRef options);
#endif
""",
    # ---- IOSurface.framework ----
    "frameworks/IOSurface.framework/Headers/IOSurface.h": r"""
#ifndef _IOSURFACE_H_
#define _IOSURFACE_H_
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stddef.h>
#include <mach/mach.h>

typedef kern_return_t IOReturn;
#define kIOReturnSuccess KERN_SUCCESS

typedef struct __IOSurface *IOSurfaceRef;
typedef uint32_t IOSurfaceLockOptions;
enum {
    kIOSurfaceLockReadOnly = 0x00000001,
    kIOSurfaceLockAvoidSync = 0x00000002
};

CFTypeID IOSurfaceGetTypeID(void);
IOReturn IOSurfaceLock(IOSurfaceRef buffer, IOSurfaceLockOptions options, uint32_t *seed);
IOReturn IOSurfaceUnlock(IOSurfaceRef buffer, IOSurfaceLockOptions options, uint32_t *seed);
size_t IOSurfaceGetWidth(IOSurfaceRef buffer);
size_t IOSurfaceGetHeight(IOSurfaceRef buffer);
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef buffer);
void *IOSurfaceGetBaseAddress(IOSurfaceRef buffer);
OSType IOSurfaceGetPixelFormat(IOSurfaceRef buffer);
uint32_t IOSurfaceGetSeed(IOSurfaceRef buffer);
#endif
""",
    # ---- CoreVideo.framework ----
    "frameworks/CoreVideo.framework/Headers/CoreVideo.h": r"""
#ifndef _COREVIDEO_H_
#define _COREVIDEO_H_
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stddef.h>

typedef int32_t CVReturn;
enum { kCVReturnSuccess = 0 };

typedef struct __CVBuffer *CVBufferRef;
typedef CVBufferRef CVImageBufferRef;
typedef CVImageBufferRef CVPixelBufferRef;
typedef struct __CVPixelBufferPool *CVPixelBufferPoolRef;
typedef uint64_t CVPixelBufferLockFlags;

enum {
    kCVPixelFormatType_32BGRA = 0x42475241u,
    kCVPixelFormatType_32ARGB = 0x00000020u
};

extern const CFStringRef kCVPixelBufferPixelFormatTypeKey;
extern const CFStringRef kCVImageBufferColorPrimaries_ITU_R_709_2;
extern const CFStringRef kCVImageBufferTransferFunction_ITU_R_709_2;
extern const CFStringRef kCVImageBufferYCbCrMatrix_ITU_R_709_2;

CVReturn CVPixelBufferCreate(CFAllocatorRef allocator, size_t width, size_t height, OSType pixelFormatType, CFDictionaryRef pixelBufferAttributes, CVPixelBufferRef *pixelBufferOut);
CVReturn CVPixelBufferPoolCreatePixelBuffer(CFAllocatorRef allocator, CVPixelBufferPoolRef pixelBufferPool, CVPixelBufferRef *pixelBufferOut);
CVReturn CVPixelBufferLockBaseAddress(CVPixelBufferRef pixelBuffer, CVPixelBufferLockFlags lockFlags);
CVReturn CVPixelBufferUnlockBaseAddress(CVPixelBufferRef pixelBuffer, CVPixelBufferLockFlags unlockFlags);
void *CVPixelBufferGetBaseAddress(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetBytesPerRow(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetWidth(CVPixelBufferRef pixelBuffer);
size_t CVPixelBufferGetHeight(CVPixelBufferRef pixelBuffer);
void CVPixelBufferRelease(CVPixelBufferRef texture);
#endif
""",
    # ---- CoreMedia.framework ----
    "frameworks/CoreMedia.framework/Headers/CoreMedia.h": r"""
#ifndef _COREMEDIA_H_
#define _COREMEDIA_H_
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef int64_t CMTimeValue;
typedef int32_t CMTimeScale;
typedef uint32_t CMTimeFlags;
typedef int64_t CMTimeEpoch;

typedef struct {
    CMTimeValue value;
    CMTimeScale timescale;
    CMTimeFlags flags;
    CMTimeEpoch epoch;
} CMTime;

extern const CMTime kCMTimeInvalid;
CMTime CMTimeMake(int64_t value, int32_t timescale);

typedef struct {
    CMTime duration;
    CMTime presentationTimeStamp;
    CMTime decodeTimeStamp;
} CMSampleTimingInfo;

typedef FourCharCode CMVideoCodecType;
enum { kCMVideoCodecType_H264 = 0x61766331u };

typedef struct opaqueCMSampleBuffer *CMSampleBufferRef;
typedef const struct opaqueCMFormatDescription *CMFormatDescriptionRef;
typedef CMFormatDescriptionRef CMVideoFormatDescriptionRef;
typedef struct OpaqueCMBlockBuffer *CMBlockBufferRef;

extern const CFStringRef kCMSampleAttachmentKey_NotSync;

Boolean CMSampleBufferDataIsReady(CMSampleBufferRef sbuf);
CFArrayRef CMSampleBufferGetSampleAttachmentsArray(CMSampleBufferRef sbuf, Boolean createIfNecessary);
CMFormatDescriptionRef CMSampleBufferGetFormatDescription(CMSampleBufferRef sbuf);
CMBlockBufferRef CMSampleBufferGetDataBuffer(CMSampleBufferRef sbuf);
OSStatus CMVideoFormatDescriptionCreateForImageBuffer(CFAllocatorRef allocator, CVImageBufferRef imageBuffer, CMVideoFormatDescriptionRef *formatDescriptionOut);
OSStatus CMSampleBufferCreateReadyWithImageBuffer(CFAllocatorRef allocator, CVImageBufferRef imageBuffer, CMVideoFormatDescriptionRef formatDescription, const CMSampleTimingInfo *sampleTiming, CMSampleBufferRef *sampleBufferOut);
OSStatus CMVideoFormatDescriptionGetH264ParameterSetAtIndex(CMFormatDescriptionRef videoDesc, size_t parameterSetIndex, const uint8_t **parameterSetPointerOut, size_t *parameterSetSizeOut, size_t *parameterSetCountOut, int *NALUnitHeaderLengthOut);
OSStatus CMBlockBufferGetDataPointer(CMBlockBufferRef theBuffer, size_t offset, size_t *lengthAtOffsetOut, size_t *totalLengthOut, char **dataPointerOut);
OSStatus CMBlockBufferCopyDataBytes(CMBlockBufferRef theSourceBuffer, size_t offsetToData, size_t dataLength, void *destination);
#endif
""",
    # ---- VideoToolbox.framework ----
    "frameworks/VideoToolbox.framework/Headers/VideoToolbox.h": r"""
#ifndef _VIDEOTOOLBOX_H_
#define _VIDEOTOOLBOX_H_
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <CoreMedia/CoreMedia.h>
#include <stdint.h>

typedef CFTypeRef VTSessionRef;
typedef struct OpaqueVTCompressionSession *VTCompressionSessionRef;
typedef uint32_t VTEncodeInfoFlags;

typedef void (*VTCompressionOutputCallback)(
    void *outputCallbackRefCon,
    void *sourceFrameRefCon,
    OSStatus status,
    VTEncodeInfoFlags infoFlags,
    CMSampleBufferRef sampleBuffer);

extern const CFStringRef kVTVideoEncoderSpecification_EnableLowLatencyRateControl;
extern const CFStringRef kVTCompressionPropertyKey_RealTime;
extern const CFStringRef kVTCompressionPropertyKey_AllowFrameReordering;
extern const CFStringRef kVTCompressionPropertyKey_ProfileLevel;
extern const CFStringRef kVTProfileLevel_H264_High_AutoLevel;
extern const CFStringRef kVTCompressionPropertyKey_AverageBitRate;
extern const CFStringRef kVTCompressionPropertyKey_MaxKeyFrameInterval;
extern const CFStringRef kVTCompressionPropertyKey_ExpectedFrameRate;
extern const CFStringRef kVTCompressionPropertyKey_ColorPrimaries;
extern const CFStringRef kVTCompressionPropertyKey_TransferFunction;
extern const CFStringRef kVTCompressionPropertyKey_YCbCrMatrix;
extern const CFStringRef kVTEncodeFrameOptionKey_ForceKeyFrame;

OSStatus VTCompressionSessionCreate(
    CFAllocatorRef allocator,
    int32_t width,
    int32_t height,
    CMVideoCodecType codecType,
    CFDictionaryRef encoderSpecification,
    CFDictionaryRef sourceImageBufferAttributes,
    CFAllocatorRef compressedDataAllocator,
    VTCompressionOutputCallback outputCallback,
    void *outputCallbackRefCon,
    VTCompressionSessionRef *compressionSessionOut);

OSStatus VTSessionSetProperty(VTSessionRef session, CFStringRef propertyKey, CFTypeRef propertyValue);
OSStatus VTCompressionSessionPrepareToEncodeFrames(VTCompressionSessionRef session);
OSStatus VTCompressionSessionEncodeFrame(VTCompressionSessionRef session, CVImageBufferRef imageBuffer, CMTime presentationTimeStamp, CMTime duration, CFDictionaryRef frameProperties, void *sourceFrameRefCon, VTEncodeInfoFlags *infoFlagsOut);
OSStatus VTCompressionSessionCompleteFrames(VTCompressionSessionRef session, CMTime completeUntilPresentationTimeStamp);
void VTCompressionSessionInvalidate(VTCompressionSessionRef session);
CVPixelBufferPoolRef VTCompressionSessionGetPixelBufferPool(VTCompressionSessionRef session);
#endif
""",
    # ---- Security.framework ----
    "frameworks/Security.framework/Headers/Security.h": r"""
#ifndef _SECURITY_H_
#define _SECURITY_H_
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>

typedef struct __SecCertificate *SecCertificateRef;
typedef struct __SecTrust *SecTrustRef;
typedef struct __SecCode *SecStaticCodeRef;
typedef struct __SecKey *SecKeyRef;
typedef uint32_t SecCSFlags;
enum {
    errSecSuccess = 0,
    errSecIO = -36,
    errSecParam = -50,
    errSecDuplicateItem = -25299,
    errSecItemNotFound = -25300
};
enum {
    kSecCSDefaultFlags = 0,
    kSecCSSigningInformation = 1 << 1
};

extern const CFStringRef kSecCodeInfoIdentifier;
extern const CFStringRef kSecCodeInfoEntitlementsDict;
extern const CFStringRef kSecClass;
extern const CFStringRef kSecClassGenericPassword;
extern const CFStringRef kSecClassInternetPassword;
extern const CFStringRef kSecClassKey;
extern const CFStringRef kSecAttrService;
extern const CFStringRef kSecAttrAccount;
extern const CFStringRef kSecAttrServer;
extern const CFStringRef kSecAttrProtocol;
extern const CFStringRef kSecAttrPort;
extern const CFStringRef kSecAttrPath;
extern const CFStringRef kSecAttrLabel;
extern const CFStringRef kSecAttrApplicationTag;
extern const CFStringRef kSecAttrGeneric;
extern const CFStringRef kSecAttrAccessGroup;
extern const CFStringRef kSecAttrSecurityDomain;
extern const CFStringRef kSecAttrAuthenticationType;
extern const CFStringRef kSecAttrApplicationLabel;
extern const CFStringRef kSecAttrKeyClass;
extern const CFStringRef kSecAttrKeyType;
extern const CFStringRef kSecAttrKeySizeInBits;
extern const CFStringRef kSecAttrSynchronizable;
extern const CFStringRef kSecAttrSynchronizableAny;
extern const CFStringRef kSecValueData;
extern const CFStringRef kSecValueRef;
extern const CFStringRef kSecValuePersistentRef;
extern const CFStringRef kSecReturnData;
extern const CFStringRef kSecReturnAttributes;
extern const CFStringRef kSecReturnRef;
extern const CFStringRef kSecReturnPersistentRef;
extern const CFStringRef kSecMatchLimit;
extern const CFStringRef kSecMatchLimitOne;
extern const CFStringRef kSecMatchLimitAll;

SecCertificateRef SecCertificateCreateWithData(CFAllocatorRef allocator, CFDataRef data);
OSStatus SecTrustSetAnchorCertificates(SecTrustRef trust, CFArrayRef anchorCertificates);
OSStatus SecTrustSetAnchorCertificatesOnly(SecTrustRef trust, Boolean anchorCertificatesOnly);
bool SecTrustEvaluateWithError(SecTrustRef trust, CFErrorRef *error);
OSStatus SecStaticCodeCreateWithPath(CFURLRef path, SecCSFlags flags, SecStaticCodeRef *staticCode);
OSStatus SecCodeCopySigningInformation(SecStaticCodeRef code, SecCSFlags flags, CFDictionaryRef *information);
CFTypeID SecKeyGetTypeID(void);
SecKeyRef SecKeyCreateWithData(CFDataRef keyData, CFDictionaryRef attributes, CFErrorRef *error);
CFDataRef SecKeyCopyExternalRepresentation(SecKeyRef key, CFErrorRef *error);
CFDictionaryRef SecKeyCopyAttributes(SecKeyRef key);
OSStatus SecItemAdd(CFDictionaryRef attributes, CFTypeRef *result);
OSStatus SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result);
OSStatus SecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributesToUpdate);
OSStatus SecItemDelete(CFDictionaryRef query);
#endif
""",
    # ---- QuartzCore.framework ----
    "frameworks/QuartzCore.framework/Headers/QuartzCore.h": r"""
#ifndef _QUARTZCORE_H_
#define _QUARTZCORE_H_
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct CAFrameRateRange {
    float minimum;
    float maximum;
    float preferred;
} CAFrameRateRange;

static inline CAFrameRateRange CAFrameRateRangeMake(float minimum, float maximum, float preferred) {
    CAFrameRateRange r = {minimum, maximum, preferred};
    return r;
}

@interface CALayer : NSObject
@property CGRect bounds;
@property CGRect frame;
@property CGFloat contentsScale;
@property float speed;
@property float opacity;
@property (getter=isHidden) BOOL hidden;
@property (nullable, strong) id contents;
@property (copy) NSString *contentsGravity;
@property (nullable, copy) NSArray<CALayer *> *sublayers;
- (nullable instancetype)presentationLayer;
- (void)renderInContext:(CGContextRef)ctx;
- (nullable NSArray<NSString *> *)animationKeys;
- (CGRect)convertRect:(CGRect)r fromLayer:(nullable CALayer *)l;
- (CGPoint)convertPoint:(CGPoint)p fromLayer:(nullable CALayer *)l;
@property CGFloat zPosition;
@property BOOL masksToBounds;
@property (getter=isOpaque) BOOL opaque;
@end

@interface CADisplayLink : NSObject
@property (readonly) CFTimeInterval timestamp;
@property (readonly) CFTimeInterval targetTimestamp;
@property (getter=isPaused) BOOL paused;
@property NSInteger preferredFramesPerSecond;
@property CAFrameRateRange preferredFrameRateRange;
+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel;
- (void)addToRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode;
- (void)invalidate;
@end

@interface CATransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)flush;
@end

CFTimeInterval CACurrentMediaTime(void);

NS_ASSUME_NONNULL_END
#endif
""",
    # ---- UIKit.framework (Mac Catalyst / iOS 15+) ----
    "frameworks/UIKit.framework/Headers/UIKit.h": r"""
#ifndef _UIKIT_H_
#define _UIKIT_H_
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

typedef CGFloat UIWindowLevel;
typedef uint64_t UIAccessibilityTraits;

extern UIAccessibilityTraits const UIAccessibilityTraitNone;
extern UIAccessibilityTraits const UIAccessibilityTraitButton;
extern UIAccessibilityTraits const UIAccessibilityTraitLink;
extern UIAccessibilityTraits const UIAccessibilityTraitHeader;
extern UIAccessibilityTraits const UIAccessibilityTraitSearchField;
extern UIAccessibilityTraits const UIAccessibilityTraitImage;
extern UIAccessibilityTraits const UIAccessibilityTraitSelected;
extern UIAccessibilityTraits const UIAccessibilityTraitStaticText;
extern UIAccessibilityTraits const UIAccessibilityTraitNotEnabled;
extern UIAccessibilityTraits const UIAccessibilityTraitAdjustable;
extern NSNotificationName const UIAccessibilityVoiceOverStatusDidChangeNotification;

@protocol UICoordinateSpace <NSObject>
@property (nonatomic, readonly) CGRect bounds;
@end

@interface NSObject (UIAccessibilityMock)
@property (nonatomic, copy, nullable) NSArray *accessibilityElements;
@property (nonatomic) CGRect accessibilityFrame;
@property (nonatomic) UIAccessibilityTraits accessibilityTraits;
@property (nonatomic, copy, nullable) NSString *accessibilityLabel;
@property (nonatomic, copy, nullable) NSString *accessibilityValue;
@property (nonatomic, copy, nullable) NSString *accessibilityHint;
@property (nonatomic, copy, nullable) NSString *accessibilityIdentifier;
- (NSInteger)accessibilityElementCount;
- (nullable id)accessibilityElementAtIndex:(NSInteger)index;
- (BOOL)accessibilityActivate;
@end

@interface UIAccessibilityElement : NSObject
@property (nonatomic) CGRect accessibilityFrameInContainerSpace;
@property (nonatomic) CGRect accessibilityFrame;
@property (nonatomic, copy, nullable) NSString *accessibilityLabel;
@property (nonatomic, copy, nullable) NSString *accessibilityValue;
@property (nonatomic, copy, nullable) NSString *accessibilityHint;
@property (nonatomic, copy, nullable) NSString *accessibilityIdentifier;
@property (nonatomic) UIAccessibilityTraits accessibilityTraits;
@end

typedef NS_ENUM(NSInteger, UIUserInterfaceStyle) {
    UIUserInterfaceStyleUnspecified = 0,
    UIUserInterfaceStyleLight = 1,
    UIUserInterfaceStyleDark = 2
};

typedef NS_ENUM(NSInteger, UISceneActivationState) {
    UISceneActivationStateUnattached = -1,
    UISceneActivationStateForegroundActive = 0,
    UISceneActivationStateForegroundInactive = 1,
    UISceneActivationStateBackground = 2
};

typedef NS_OPTIONS(NSUInteger, UIControlEvents) {
    UIControlEventTouchDown = 1 << 0,
    UIControlEventTouchUpInside = 1 << 6,
    UIControlEventValueChanged = 1 << 12,
    UIControlEventPrimaryActionTriggered = 1 << 13,
    UIControlEventEditingChanged = 1 << 17,
    UIControlEventEditingDidEndOnExit = 1 << 19
};

typedef NS_ENUM(NSInteger, UITouchPhase) {
    UITouchPhaseBegan = 0,
    UITouchPhaseMoved = 1,
    UITouchPhaseStationary = 2,
    UITouchPhaseEnded = 3,
    UITouchPhaseCancelled = 4
};

typedef NS_ENUM(NSInteger, UIPressPhase) {
    UIPressPhaseBegan = 0,
    UIPressPhaseChanged = 1,
    UIPressPhaseStationary = 2,
    UIPressPhaseEnded = 3,
    UIPressPhaseCancelled = 4
};

typedef NS_OPTIONS(NSInteger, UIKeyModifierFlags) {
    UIKeyModifierAlphaShift = 1 << 16,
    UIKeyModifierShift = 1 << 17,
    UIKeyModifierControl = 1 << 18,
    UIKeyModifierAlternate = 1 << 19,
    UIKeyModifierCommand = 1 << 20
};

typedef NS_ENUM(NSInteger, UIKeyboardHIDUsage) {
    UIKeyboardHIDUsageKeyboardA = 4,
    UIKeyboardHIDUsageKeyboardZ = 29,
    UIKeyboardHIDUsageKeyboard1 = 30,
    UIKeyboardHIDUsageKeyboard0 = 39,
    UIKeyboardHIDUsageKeyboardReturnOrEnter = 40,
    UIKeyboardHIDUsageKeyboardEscape = 41,
    UIKeyboardHIDUsageKeyboardDeleteOrBackspace = 42,
    UIKeyboardHIDUsageKeyboardTab = 43,
    UIKeyboardHIDUsageKeyboardSpacebar = 44,
    UIKeyboardHIDUsageKeyboardRightArrow = 79,
    UIKeyboardHIDUsageKeyboardLeftArrow = 80,
    UIKeyboardHIDUsageKeyboardDownArrow = 81,
    UIKeyboardHIDUsageKeyboardUpArrow = 82
};

typedef NS_ENUM(NSInteger, UIInterfaceOrientation) {
    UIInterfaceOrientationUnknown = 0,
    UIInterfaceOrientationPortrait = 1,
    UIInterfaceOrientationPortraitUpsideDown = 2,
    UIInterfaceOrientationLandscapeLeft = 4,
    UIInterfaceOrientationLandscapeRight = 3
};

@class UIApplication, UIScene, UIWindowScene, UIWindow, UIView, UIViewController, UIScreen, UIEvent, UITouch, UIControl, UIButton, UILabel, UITextField, UITextView, UIScrollView, UISwitch, UISlider, UINavigationController, UITabBarController, UIGestureRecognizer, UIPasteboard, UIImage, UITraitCollection, UISceneSizeRestrictions, UITextPosition, UITextRange, UIKey, UIPress, UIPressesEvent;

@protocol UIKeyInput <NSObject>
@property (nonatomic, readonly) BOOL hasText;
- (void)insertText:(NSString *)text;
- (void)deleteBackward;
@end

@interface UITextPosition : NSObject
@end

@interface UITextRange : NSObject
@property (nonatomic, readonly) UITextPosition *start;
@property (nonatomic, readonly) UITextPosition *end;
@property (nonatomic, readonly, getter=isEmpty) BOOL empty;
@end

@protocol UITextInput <UIKeyInput>
@optional
@property (nullable, readwrite, copy) UITextRange *selectedTextRange;
@property (nonatomic, readonly) UITextPosition *beginningOfDocument;
- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)toPosition;
- (nullable NSString *)textInRange:(UITextRange *)range;
- (void)replaceRange:(UITextRange *)range withText:(NSString *)text;
@end

@interface UITraitCollection : NSObject
@property (nonatomic, readonly) UIUserInterfaceStyle userInterfaceStyle;
@property (nonatomic, readonly) CGFloat displayScale;
@end

typedef struct UIEdgeInsets {
    CGFloat top, left, bottom, right;
} UIEdgeInsets;

typedef NS_ENUM(NSInteger, UIEventSubtype) {
    UIEventSubtypeMotionShake = 1,
};

@interface UIResponder : NSObject
@property (nonatomic, readonly, nullable) UIResponder *nextResponder;
@property (nonatomic, readonly) BOOL canBecomeFirstResponder;
@property (nonatomic, readonly) BOOL isFirstResponder;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (void)motionEnded:(UIEventSubtype)motion withEvent:(nullable UIEvent *)event;
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(nullable UIEvent *)event;
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(nullable UIPressesEvent *)event;
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(nullable UIPressesEvent *)event;
- (void)cut:(nullable id)sender;
- (void)copy:(nullable id)sender;
- (void)paste:(nullable id)sender;
- (void)select:(nullable id)sender;
- (void)selectAll:(nullable id)sender;
@end

@interface UIScreen : NSObject
@property (class, nonatomic, readonly) UIScreen *mainScreen;
@property (nonatomic, readonly) CGRect bounds;
@property (nonatomic, readonly) CGRect nativeBounds;
@property (nonatomic, readonly) CGFloat scale;
@property (nonatomic, readonly) CGFloat nativeScale;
@property (nonatomic, readonly) id<UICoordinateSpace> coordinateSpace;
@end

@interface UISceneSizeRestrictions : NSObject
@property (nonatomic) CGSize minimumSize;
@property (nonatomic) CGSize maximumSize;
@end

@protocol UIUserActivityRestoring <NSObject>
@end

@interface UISceneOpenURLOptions : NSObject
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, nullable) NSString *sourceApplication;
@property (nonatomic, readonly) BOOL openInPlace;
@end

@interface UIOpenURLContext : NSObject
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly, strong) UISceneOpenURLOptions *options;
@end

@protocol UISceneDelegate <NSObject>
@optional
- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)userActivity;
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts;
- (void)sceneDidBecomeActive:(UIScene *)scene;
- (void)sceneWillResignActive:(UIScene *)scene;
- (void)sceneWillEnterForeground:(UIScene *)scene;
- (void)sceneDidEnterBackground:(UIScene *)scene;
@end

@protocol UIApplicationDelegate <NSObject>
@optional
- (void)applicationDidBecomeActive:(UIApplication *)application;
- (void)applicationWillResignActive:(UIApplication *)application;
- (void)applicationWillEnterForeground:(UIApplication *)application;
- (void)applicationDidEnterBackground:(UIApplication *)application;
- (void)applicationProtectedDataWillBecomeUnavailable:(UIApplication *)application;
- (void)applicationProtectedDataDidBecomeAvailable:(UIApplication *)application;
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary<NSString *, id> *)options;
- (BOOL)application:(UIApplication *)application continueUserActivity:(NSUserActivity *)userActivity restorationHandler:(void (^)(NSArray<id<UIUserActivityRestoring>> * _Nullable restorableObjects))restorationHandler;
@end

@interface UIScene : UIResponder
@property (nonatomic, readonly) UISceneActivationState activationState;
@property (nullable, nonatomic, copy) NSString *title;
@property (nullable, nonatomic, strong) id<UISceneDelegate> delegate;
@end

@interface UIWindowScene : UIScene
@property (nonatomic, readonly) UIScreen *screen;
@property (nonatomic, readonly) NSArray<UIWindow *> *windows;
@property (nonatomic, readonly, nullable) UIWindow *keyWindow;
@property (nonatomic, readonly, nullable) UISceneSizeRestrictions *sizeRestrictions;
@property (nonatomic, readonly) UIInterfaceOrientation interfaceOrientation;
@end

@interface UIView : UIResponder
@property (nonatomic) CGRect frame;
@property (nonatomic) CGRect bounds;
@property (nonatomic) CGPoint center;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) CGFloat alpha;
@property (nonatomic, getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property (nonatomic) BOOL clipsToBounds;
@property (nonatomic, readonly, strong) CALayer *layer;
@property (nonatomic, readonly, nullable) UIView *superview;
@property (nonatomic, readonly, copy) NSArray<UIView *> *subviews;
@property (nonatomic, readonly, nullable) UIWindow *window;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
@property (nonatomic) UIUserInterfaceStyle overrideUserInterfaceStyle;
@property (nonatomic, copy, nullable) NSArray<UIGestureRecognizer *> *gestureRecognizers;
@property (nonatomic) BOOL isAccessibilityElement;
@property (nonatomic, copy, nullable) NSString *accessibilityLabel;
@property (nonatomic, copy, nullable) NSString *accessibilityValue;
@property (nonatomic, copy, nullable) NSString *accessibilityHint;
@property (nonatomic, copy, nullable) NSString *accessibilityIdentifier;
@property (nonatomic) UIAccessibilityTraits accessibilityTraits;
@property (nonatomic) CGRect accessibilityFrame;
@property (nonatomic) CGFloat contentScaleFactor;
- (nullable UIView *)hitTest:(CGPoint)point withEvent:(nullable UIEvent *)event;
- (BOOL)pointInside:(CGPoint)point withEvent:(nullable UIEvent *)event;
- (CGPoint)convertPoint:(CGPoint)point toView:(nullable UIView *)view;
- (CGPoint)convertPoint:(CGPoint)point fromView:(nullable UIView *)view;
- (CGRect)convertRect:(CGRect)rect toView:(nullable UIView *)view;
- (CGRect)convertRect:(CGRect)rect fromView:(nullable UIView *)view;
- (CGRect)convertRect:(CGRect)rect fromCoordinateSpace:(id<UICoordinateSpace>)coordinateSpace;
- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates;
- (void)layoutIfNeeded;
- (void)setNeedsLayout;
- (void)setNeedsDisplay;
- (NSInteger)accessibilityElementCount;
- (nullable id)accessibilityElementAtIndex:(NSInteger)index;
- (BOOL)accessibilityActivate;
- (BOOL)endEditing:(BOOL)force;
@end

@interface UIWindow : UIView
@property (nonatomic) UIWindowLevel windowLevel;
@property (nonatomic, readonly, getter=isKeyWindow) BOOL keyWindow;
@property (nonatomic, strong, nullable) UIViewController *rootViewController;
@property (nonatomic, weak, nullable) UIWindowScene *windowScene;
@property (nonatomic, strong) UIScreen *screen;
- (void)makeKeyAndVisible;
- (CGPoint)convertPoint:(CGPoint)point toWindow:(nullable UIWindow *)window;
- (CGRect)convertRect:(CGRect)rect toWindow:(nullable UIWindow *)window;
@end

@interface UIViewController : UIResponder
@property (nonatomic, strong, nullable) UIView *view;
@property (nonatomic, readonly, nullable) UIView *viewIfLoaded;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, readonly, nullable) UIViewController *presentedViewController;
@property (nonatomic, readonly, nullable, weak) UIViewController *parentViewController;
@property (nonatomic, readonly, nullable) UINavigationController *navigationController;
@property (nonatomic, readonly) NSArray<UIViewController *> *childViewControllers;
- (void)dismissViewControllerAnimated:(BOOL)flag completion:(void (^ _Nullable)(void))completion;
@end

@interface UINavigationController : UIViewController
@property (nonatomic, copy) NSArray<UIViewController *> *viewControllers;
@property (nonatomic, readonly, nullable) UIViewController *topViewController;
- (nullable UIViewController *)popViewControllerAnimated:(BOOL)animated;
- (nullable NSArray<UIViewController *> *)popToRootViewControllerAnimated:(BOOL)animated;
@end

@interface UITabBarController : UIViewController
@property (nonatomic, nullable, assign) UIViewController *selectedViewController;
@property (nonatomic) NSUInteger selectedIndex;
@end

@interface UIControl : UIView
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, getter=isSelected) BOOL selected;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
- (void)sendActionsForControlEvents:(UIControlEvents)controlEvents;
@end

@interface UIButton : UIControl
@property (nonatomic, readonly, nullable) NSString *currentTitle;
@property (nonatomic, readonly, nullable) UILabel *titleLabel;
@end

@interface UILabel : UIView
@property (nonatomic, copy, nullable) NSString *text;
@end

@interface UIImageView : UIView
@property (nonatomic, strong, nullable) UIImage *image;
@end

@interface UIScrollView : UIView
@property (nonatomic) CGPoint contentOffset;
@property (nonatomic) CGSize contentSize;
@property (nonatomic, readonly) UIEdgeInsets adjustedContentInset;
@property (nonatomic) BOOL scrollEnabled;
- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated;
@end

@protocol UITextFieldDelegate <NSObject>
@optional
- (BOOL)textFieldShouldReturn:(UITextField *)textField;
- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string;
@end

@protocol UITextViewDelegate <NSObject>
@optional
- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text;
@end

@interface UITextField : UIControl <UITextInput>
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, copy, nullable) NSString *placeholder;
@property (nonatomic, getter=isSecureTextEntry) BOOL secureTextEntry;
@property (nonatomic, weak, nullable) id<UITextFieldDelegate> delegate;
@end

@interface UITextView : UIScrollView <UITextInput>
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, getter=isEditable) BOOL editable;
@property (nonatomic, weak, nullable) id delegate;
@end

@interface UISwitch : UIControl
@property (nonatomic, getter=isOn) BOOL on;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end

@interface UISlider : UIControl
@property (nonatomic) float value;
@property (nonatomic) float minimumValue;
@property (nonatomic) float maximumValue;
@end

typedef NS_ENUM(NSInteger, UIGestureRecognizerState) {
    UIGestureRecognizerStatePossible = 0,
    UIGestureRecognizerStateBegan = 1,
    UIGestureRecognizerStateChanged = 2,
    UIGestureRecognizerStateEnded = 3,
    UIGestureRecognizerStateCancelled = 4,
    UIGestureRecognizerStateFailed = 5,
    UIGestureRecognizerStateRecognized = UIGestureRecognizerStateEnded
};

@interface UIGestureRecognizer : NSObject
@property (nonatomic, readonly) UIGestureRecognizerState state;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, nullable) UIView *view;
@end

@interface UITapGestureRecognizer : UIGestureRecognizer
@end

@interface UILongPressGestureRecognizer : UIGestureRecognizer
@end

@interface UITouch : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) UITouchPhase phase;
@property (nonatomic, readonly) NSUInteger tapCount;
@property (nonatomic, readonly, nullable) UIWindow *window;
@property (nonatomic, readonly, nullable) UIView *view;
- (CGPoint)locationInView:(nullable UIView *)view;
- (CGPoint)previousLocationInView:(nullable UIView *)view;
@end

@interface UIEvent : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly, nullable) NSSet<UITouch *> *allTouches;
- (nullable NSSet<UITouch *> *)touchesForWindow:(UIWindow *)window;
- (nullable NSSet<UITouch *> *)touchesForView:(UIView *)view;
@end

@interface UIKey : NSObject
@property (nonatomic, readonly) NSString *characters;
@property (nonatomic, readonly) NSString *charactersIgnoringModifiers;
@property (nonatomic, readonly) UIKeyModifierFlags modifierFlags;
@property (nonatomic, readonly) UIKeyboardHIDUsage keyCode;
@end

@interface UIPress : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) UIPressPhase phase;
@property (nonatomic, readonly, nullable) UIKey *key;
@property (nonatomic, readonly, nullable) UIWindow *window;
@property (nonatomic, readonly, nullable) UIResponder *responder;
@end

@interface UIPressesEvent : UIEvent
@property (nonatomic, readonly) NSSet<UIPress *> *allPresses;
@end

@interface UIPasteboard : NSObject
@property (class, nonatomic, readonly) UIPasteboard *generalPasteboard;
@property (nonatomic, copy, nullable) NSString *string;
@end

@interface UIApplication : UIResponder
@property (class, nonatomic, readonly) UIApplication *sharedApplication;
@property (nonatomic, readonly) NSSet<UIScene *> *connectedScenes;
@property (nonatomic, readonly) NSArray<UIWindow *> *windows;
@property (nonatomic, readonly, nullable) UIWindow *keyWindow;
@property (nonatomic, weak, nullable) id<UIApplicationDelegate> delegate;
- (void)sendEvent:(UIEvent *)event;
- (BOOL)sendAction:(SEL)action to:(nullable id)target from:(nullable id)sender forEvent:(nullable UIEvent *)event;
- (void)openURL:(NSURL *)url options:(NSDictionary<NSString *, id> *)options completionHandler:(void (^ _Nullable)(BOOL success))completion;
@end

typedef NS_ENUM(NSInteger, UITableViewScrollPosition) {
    UITableViewScrollPositionNone = 0,
    UITableViewScrollPositionTop = 1,
    UITableViewScrollPositionMiddle = 2,
    UITableViewScrollPositionBottom = 3
};

@class UITableView, UITableViewCell, UICollectionView, UICollectionViewCell, UINavigationItem, UINavigationBar, UISearchBar, UISegmentedControl;

@protocol UITableViewDelegate <NSObject>
@optional
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
@end

@protocol UICollectionViewDelegate <NSObject>
@optional
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface UITableViewCell : UIView
@property (nonatomic, readonly, strong, nullable) UILabel *textLabel;
@end

@interface UITableView : UIScrollView
@property (nonatomic, weak, nullable) id<UITableViewDelegate> delegate;
- (nullable NSIndexPath *)indexPathForCell:(UITableViewCell *)cell;
- (void)selectRowAtIndexPath:(nullable NSIndexPath *)indexPath animated:(BOOL)animated scrollPosition:(UITableViewScrollPosition)scrollPosition;
@end

typedef NS_OPTIONS(NSUInteger, UICollectionViewScrollPosition) {
    UICollectionViewScrollPositionNone = 0
};

@interface UICollectionViewCell : UIView
@end

@interface UICollectionView : UIScrollView
@property (nonatomic, weak, nullable) id<UICollectionViewDelegate> delegate;
- (nullable NSIndexPath *)indexPathForCell:(UICollectionViewCell *)cell;
- (void)selectItemAtIndexPath:(nullable NSIndexPath *)indexPath animated:(BOOL)animated scrollPosition:(UICollectionViewScrollPosition)scrollPosition;
@end

@interface UISearchBar : UIView
@property (nullable, nonatomic, copy) NSString *text;
@property (nullable, nonatomic, copy) NSString *placeholder;
@end

@interface UISegmentedControl : UIControl
@property (nonatomic, readonly) NSUInteger numberOfSegments;
@property (nonatomic) NSInteger selectedSegmentIndex;
- (nullable NSString *)titleForSegmentAtIndex:(NSUInteger)segment;
@end

@interface UINavigationItem : NSObject
@property (nullable, nonatomic, copy) NSString *title;
@end

@interface UINavigationBar : UIView
@property (nullable, nonatomic, readonly, strong) UINavigationItem *topItem;
@end

extern NSNotificationName const UIApplicationDidFinishLaunchingNotification;
extern NSNotificationName const UIApplicationDidBecomeActiveNotification;
extern NSNotificationName const UIApplicationWillResignActiveNotification;
extern NSNotificationName const UIApplicationDidEnterBackgroundNotification;
extern NSNotificationName const UIApplicationWillEnterForegroundNotification;
extern NSNotificationName const UIApplicationProtectedDataWillBecomeUnavailable;
extern NSNotificationName const UIApplicationProtectedDataDidBecomeAvailable;
extern NSNotificationName const UISceneWillConnectNotification;
extern NSNotificationName const UISceneDidActivateNotification;
extern NSNotificationName const UISceneWillDeactivateNotification;
extern NSNotificationName const UISceneWillEnterForegroundNotification;
extern NSNotificationName const UISceneDidEnterBackgroundNotification;
extern NSNotificationName const UIWindowDidBecomeVisibleNotification;
extern NSNotificationName const UIWindowDidBecomeKeyNotification;
extern NSNotificationName const UITextFieldTextDidChangeNotification;
extern NSNotificationName const UITextViewTextDidChangeNotification;

void UIGraphicsPushContext(CGContextRef context);
void UIGraphicsPopContext(void);

NS_ASSUME_NONNULL_END
#endif
""",
    "frameworks/UIKit.framework/Headers/UIGestureRecognizerSubclass.h": r"""
#ifndef _UIGESTURERECOGNIZERSUBCLASS_H_
#define _UIGESTURERECOGNIZERSUBCLASS_H_
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface UIGestureRecognizer (UIGestureRecognizerProtected)
@property (nonatomic, readwrite) UIGestureRecognizerState state;
- (void)reset;
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event;
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event;
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event;
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event;
@end

NS_ASSUME_NONNULL_END
#endif
""",
}


UMBRELLA_EXPORTS: dict[str, set[str]] = {
    "Foundation": {"CoreFoundation"},
    "UIKit": {"Foundation", "CoreFoundation", "CoreGraphics", "QuartzCore"},
    "QuartzCore": {"Foundation", "CoreFoundation", "CoreGraphics"},
    "ImageIO": {"CoreFoundation", "CoreGraphics"},
    "VideoToolbox": {"CoreFoundation", "CoreMedia", "CoreVideo"},
    "CoreMedia": {"CoreFoundation", "CoreVideo"},
    "CoreVideo": {"CoreFoundation"},
    "Security": {"CoreFoundation"},
    "IOSurface": {"CoreFoundation"},
}


def materialize_mock_sdk(root: Path) -> tuple[Path, Path]:
    inc_dir = root / "include"
    fw_dir = root / "frameworks"
    for rel, content in MOCK_HEADERS.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content.lstrip("\n"), encoding="utf-8")
    return inc_dir, fw_dir


def parse_build_native_ios_targets() -> list[dict]:
    """Extracts the iOS clang build commands from scripts/build-native.sh."""
    text = BUILD_NATIVE_SH.read_text(encoding="utf-8")
    joined = re.sub(r"\\\n\s*", " ", text)
    targets = []
    for line in joined.splitlines():
        s = line.strip()
        if not s.startswith("clang ") or "native/ios/" not in s:
            continue
        out_m = re.search(r'-o\s+"\$ROOT/work/runtime/([^"]+)"', s)
        out_name = out_m.group(1).removesuffix(".new") if out_m else "unknown"
        frameworks = re.findall(r"-framework\s+([A-Za-z0-9_]+)", s)
        sources = re.findall(r'"\$ROOT/(native/ios/[^"]+\.[cm])"', s)
        target_m = re.search(r"-target\s+(\S+)", s)
        targets.append({
            "name": out_name,
            "frameworks": frameworks,
            "sources": sources,
            "target": target_m.group(1) if target_m else "arm64-apple-macos15.0",
            "platform": "simulator" if "-simulator" in s else "catalyst" if "macabi" in s else "macos",
            "defines": re.findall(r"\s(-D\w+(?:=\w+)?)", s),
        })
    return targets


def check_target_frameworks(targets: list[dict]) -> list[str]:
    """Checks every #import <Framework/...> in each target's sources is linked."""
    errors: list[str] = []
    known_fws = {
        "Foundation", "CoreFoundation", "CoreGraphics", "ImageIO",
        "IOSurface", "VideoToolbox", "CoreMedia", "CoreVideo",
        "Security", "UIKit", "QuartzCore", "AppKit", "Cocoa",
        "UniformTypeIdentifiers", "CoreServices", "Accelerate", "Metal",
    }
    for t in targets:
        linked = set(t["frameworks"])
        effective = set(linked)
        for fw in list(linked):
            effective |= UMBRELLA_EXPORTS.get(fw, set())
        for src in t["sources"]:
            p = REPO_ROOT / src
            if not p.exists():
                errors.append(f"[{t['name']}] missing source file: {src}")
                continue
            code = p.read_text(encoding="utf-8")
            for imp in re.findall(r'^\s*#(?:import|include)\s+<([A-Za-z0-9_]+)/', code, re.M):
                if imp in known_fws and imp not in linked:
                    if imp in effective:
                        if imp == "CoreFoundation" and re.search(r'\bCF[A-Z][A-Za-z0-9_]+\s*\(', code):
                            errors.append(
                                f"[{t['name']}] {src} calls CoreFoundation C functions directly "
                                f"but build-native.sh omits `-framework CoreFoundation` (only has {sorted(linked)})"
                            )
                    else:
                        errors.append(
                            f"[{t['name']}] {src} imports <{imp}/...> but build-native.sh "
                            f"does not pass `-framework {imp}`"
                        )
            # Also check direct CF* C API calls in targets lacking -framework CoreFoundation
            if "CoreFoundation" not in linked and re.search(r'\bCF(?:Release|Retain|Dictionary|Array|String|Data|Number|URL|Error)[A-Za-z0-9_]*\s*\(', code):
                errors.append(
                    f"[{t['name']}] {src} calls CoreFoundation C functions directly "
                    f"(e.g. CFRelease/CFDictionary...) but build-native.sh omits `-framework CoreFoundation`"
                )
    return errors


def check_all_sources_in_build_native(targets: list[dict]) -> list[str]:
    built = {src for t in targets for src in t["sources"]}
    actual = sorted(
        str(p.relative_to(REPO_ROOT))
        for p in NATIVE_IOS_DIR.rglob("*")
        if p.suffix in {".c", ".m"} and not p.name.endswith(("_test.c", "_linux.c"))
    )
    errors = []
    for src in actual:
        if src not in built:
            errors.append(f"Source file not listed in scripts/build-native.sh: {src}")
    return errors


def check_e2e_builds_the_same(targets: list[dict]) -> list[str]:
    """ios-macos-e2e-check.py compiles the targets itself (no JDK, -Werror): the same sources as build-native.sh."""
    text = (REPO_ROOT / "scripts" / "ios-macos-e2e-check.py").read_text(encoding="utf-8")
    builds = {}
    for block in re.findall(r'run\(\[\s*"clang",(.*?)\n    \]\)', text, re.S):
        out = re.search(r'"-o", out_dir / "([^"]+)"', block)
        if out:
            builds[out.group(1)] = {f"native/ios/{d}/{f}" for d, f in re.findall(r'\b(\w+) / "([^"]+\.[cm])"', block)}
    return [
        f"scripts/ios-macos-e2e-check.py builds {t['name']} from other sources than build-native.sh: "
        f"{sorted(builds.get(t['name'], set()) ^ set(t['sources']))}"
        for t in targets if builds.get(t["name"]) != set(t["sources"])
    ]


def check_c_prototypes() -> list[str]:
    """Verifies every exported C function prototype in native/ios/**/*.h has a matching definition."""
    errors: list[str] = []
    header_files = sorted(NATIVE_IOS_DIR.rglob("*.h"))
    src_files = sorted(
        p for p in NATIVE_IOS_DIR.rglob("*")
        if p.suffix in {".c", ".m"} and not p.name.endswith(("_test.c", "_linux.c"))
    )

    def clean_code(s: str) -> str:
        s = re.sub(r"//[^\n]*", "", s)
        s = re.sub(r"/\*.*?\*/", "", s, flags=re.S)
        s = re.sub(r"\bNS_ASSUME_NONNULL_(?:BEGIN|END)\b", "", s)
        s = re.sub(r"\b(?:_Nullable|_Nonnull|_Null_unspecified|__nullable|__nonnull)\b", "", s)
        return s

    def norm_ws(s: str) -> str:
        s = re.sub(r"\s+", " ", s).strip()
        s = re.sub(r"\s*\*\s*", " *", s)
        s = re.sub(r"\s+", " ", s).strip()
        return s

    def extract_param_types(params_str: str) -> list[str]:
        p = norm_ws(params_str)
        if not p or p == "void":
            return []
        parts = []
        depth = 0
        cur = []
        for ch in p:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            if ch == "," and depth == 0:
                parts.append("".join(cur).strip())
                cur = []
            else:
                cur.append(ch)
        if cur:
            parts.append("".join(cur).strip())
        out = []
        for part in parts:
            part = norm_ws(part)
            if part == "...":
                out.append("...")
                continue
            if "(" not in part:
                m = re.match(r"^(.*?)(\s*\*?\s*[A-Za-z_][A-Za-z0-9_]*)(\[[^\]]*\])?$", part)
                if m and m.group(1).strip():
                    prefix = m.group(1).strip()
                    stars = "*" * m.group(2).count("*")
                    arr = "[]" if m.group(3) else ""
                    part = norm_ws(f"{prefix} {stars}{arr}")
            out.append(part)
        return out

    defs: dict[str, list[tuple[Path, str, list[str]]]] = {}
    def_re = re.compile(
        r"(?:^|\n)([A-Za-z_][A-Za-z0-9_\s\*<>]*?(?:\s+|\*))((?:apksim|sim)_[A-Za-z0-9_]+)\s*\(([^;{}]*)\)\s*\{",
        re.S,
    )
    for sf in src_files:
        txt = clean_code(sf.read_text(encoding="utf-8"))
        for m in def_re.finditer(txt):
            ret = norm_ws(m.group(1))
            if ret.startswith("static ") or " static " in ret:
                continue
            name = m.group(2)
            params = extract_param_types(m.group(3))
            defs.setdefault(name, []).append((sf, ret, params))

    decl_re = re.compile(
        r"(?:^|\n)([A-Za-z_][A-Za-z0-9_\s\*<>]*?(?:\s+|\*))((?:apksim|sim)_[A-Za-z0-9_]+)\s*\(([^;{}]*)\)\s*;",
        re.S,
    )
    for hf in header_files:
        txt = clean_code(hf.read_text(encoding="utf-8"))
        txt = re.sub(r"@interface\b.*?@end", "", txt, flags=re.S)
        for m in decl_re.finditer(txt):
            ret = norm_ws(re.sub(r"\bextern\b", "", m.group(1)))
            name = m.group(2)
            params = extract_param_types(m.group(3))
            if name not in defs:
                errors.append(
                    f"Prototype mismatch: {hf.relative_to(REPO_ROOT)} declares `{ret} {name}(...)` "
                    f"but no non-static definition was found in native/ios/"
                )
                continue
            if len(defs[name]) > 1:
                locs = ", ".join(str(d[0].relative_to(REPO_ROOT)) for d in defs[name])
                errors.append(f"Duplicate definition of `{name}` in: {locs}")
            sf, dret, dparams = defs[name][0]
            if ret != dret or params != dparams:
                errors.append(
                    f"Prototype mismatch for `{name}`:\n"
                    f"  header ({hf.relative_to(REPO_ROOT)}): {ret} ({', '.join(params)})\n"
                    f"  source ({sf.relative_to(REPO_ROOT)}): {dret} ({', '.join(dparams)})"
                )
    return errors


def check_darwin_int64_format_traps() -> list[str]:
    """Detects `int64_t`/`uint64_t` passed to `%ld`/`%lu` without an explicit cast."""
    warnings: list[str] = []
    for p in sorted(NATIVE_IOS_DIR.rglob("*")):
        if p.suffix not in {".c", ".m"} or p.name.endswith(("_test.c", "_linux.c")):
            continue
        lines = p.read_text(encoding="utf-8").splitlines()
        for idx, line in enumerate(lines, 1):
            if re.search(r'\b(snprintf|fprintf|printf|NSLog|stringWithFormat:|appendFormat:)\b', line):
                if re.search(r'%(?:0?\d*)l[dux]', line) and re.search(r'\b(?:int64_t|uint64_t)\b', line):
                    warnings.append(f"{p.relative_to(REPO_ROOT)}:{idx}: possible int64_t with %ld/%lu: {line.strip()}")
    return warnings


def run_clang_checks(inc_dir: Path, fw_dir: Path, targets: list[dict], verbose: bool) -> list[str]:
    clang = shutil.which("clang")
    if not clang:
        return ["clang not found on PATH"]

    errors: list[str] = []
    symbols: dict[tuple[str, str], tuple[set[str], set[str]]] = {}  # (source, platform) -> defined, called

    for t in targets:
        platform = t["platform"]
        failed = len(errors)
        defined: set[str] = set()
        called: set[str] = set()
        for src in t["sources"]:
            key = (src, platform)
            if key in symbols:
                defined |= symbols[key][0]
                called |= symbols[key][1]
                continue

            src_path = REPO_ROOT / src
            is_objc = src_path.suffix == ".m"
            cmd = [clang]
            if is_objc:
                cmd += [
                    "-x", "objective-c",
                    "-fobjc-arc",
                    "-fobjc-runtime=macosx-15.0",
                    "-fblocks",
                    "-fobjc-weak",
                    "-Warc-retain-cycles",
                    "-Warc-repeated-use-of-weak",
                    "-Wimplicit-retain-self",
                    "-Wobjc-missing-super-calls",
                ]
            else:
                cmd += ["-x", "c", "-std=gnu11"]

            cmd += [
                "-S", "-emit-llvm", "-O0", "-o", "-",
                "-Wall",
                "-Wextra",
                "-Werror",
                # Newer clangs have this in -Wextra. Every method_setImplementation needs such a cast to and from IMP.
                "-Wno-unknown-warning-option", "-Wno-cast-function-type-mismatch",
                "-Wstrict-prototypes",
                "-Wformat=2",
                "-Wno-format-nonliteral",
                "-I", str(NATIVE_IOS_DIR / "common"),
                "-I", str(src_path.parent),
                "-isystem", str(inc_dir),
                "-iframework", str(fw_dir),
                "-D__APPLE__=1",
                "-DTARGET_OS_MAC=1",
            ]
            if platform == "simulator":
                cmd += ["-DTARGET_OS_SIMULATOR=1", "-DTARGET_OS_MACCATALYST=0", "-DTARGET_OS_IPHONE=1", "-DTARGET_OS_OSX=0"]
            elif platform == "catalyst":
                cmd += ["-DTARGET_OS_MACCATALYST=1", "-DTARGET_OS_IPHONE=1", "-DTARGET_OS_OSX=0"]
            else:
                cmd += ["-DTARGET_OS_OSX=1", "-DTARGET_OS_MACCATALYST=0", "-DTARGET_OS_IPHONE=0"]

            cmd += t["defines"]
            cmd.append(str(src_path))
            proc = subprocess.run(cmd, capture_output=True, text=True)
            if proc.returncode != 0:
                errors.append(f"=== {src} [{platform}] ===\n{proc.stderr.strip()}")
            elif verbose:
                print(f"OK  {src} [{platform}]")
            symbols[key] = (
                set(re.findall(r"^define (?!internal ).*?@((?:apksim|sim)_\w+)\(", proc.stdout, re.M)),
                set(re.findall(r"^declare .*?@((?:apksim|sim)_\w+)\(", proc.stdout, re.M)),
            )
            defined |= symbols[key][0]
            called |= symbols[key][1]
        # The link needs the Mac's SDK; a function of ours that no source of this target defines fails it all the same.
        for name in sorted(called - defined) if len(errors) == failed else ():
            errors.append(f"{t['name']}: `{name}` is called but no source of this target in build-native.sh defines it")

    return errors


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("-v", "--verbose", action="store_true", help="Print each passing file")
    args = ap.parse_args()

    targets = parse_build_native_ios_targets()
    if len(targets) != 4:
        print(f"FAIL: expected 4 iOS targets in scripts/build-native.sh, found {len(targets)}", file=sys.stderr)
        return 1

    all_errors: list[str] = []

    all_errors.extend(check_all_sources_in_build_native(targets))
    all_errors.extend(check_e2e_builds_the_same(targets))
    all_errors.extend(check_target_frameworks(targets))
    all_errors.extend(check_c_prototypes())
    all_errors.extend(check_darwin_int64_format_traps())

    with tempfile.TemporaryDirectory(prefix="apksim-ios-mock-sdk-") as td:
        inc_dir, fw_dir = materialize_mock_sdk(Path(td))
        all_errors.extend(run_clang_checks(inc_dir, fw_dir, targets, verbose=args.verbose))

    if all_errors:
        for e in all_errors:
            print(e, file=sys.stderr)
        print(f"\nFAIL: {len(all_errors)} issue(s) found.", file=sys.stderr)
        return 1

    print(
        f"PASS: all {len({s for t in targets for s in t['sources']})} native/ios/ source files "
        f"passed clang -Wall -Wextra -Werror -fobjc-arc, prototype, and framework checks."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
