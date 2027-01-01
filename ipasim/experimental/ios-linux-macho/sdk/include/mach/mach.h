#ifndef APX_MACH_MACH_H
#define APX_MACH_MACH_H
#include <sys/cdefs.h>
#include <mach/mach_types.h>
#include <mach/clock.h>
#include <mach/vm_map.h>
struct mach_task_basic_info { mach_vm_size_t virtual_size, resident_size, resident_size_max; time_value_t user_time, system_time; int policy, suspend_count; };
typedef struct mach_task_basic_info mach_task_basic_info_data_t, *mach_task_basic_info_t;
#pragma pack(push, 4)
struct task_basic_info {
  integer_t suspend_count;
  vm_size_t virtual_size, resident_size;
  time_value_t user_time, system_time;
  int policy;
};
#pragma pack(pop)
typedef struct task_basic_info task_basic_info_data_t, *task_basic_info_t;
struct task_vm_info {
  mach_vm_size_t virtual_size; integer_t region_count, page_size;
  mach_vm_size_t resident_size, resident_size_peak, device, device_peak, internal, internal_peak, external, external_peak, reusable, reusable_peak, purgeable_volatile_pmap, purgeable_volatile_resident, purgeable_volatile_virtual, compressed, compressed_peak, compressed_lifetime, phys_footprint;
  mach_vm_address_t min_address, max_address;
};
typedef struct task_vm_info task_vm_info_data_t, *task_vm_info_t;
struct task_thread_times_info { time_value_t user_time, system_time; };
typedef struct task_thread_times_info task_thread_times_info_data_t, *task_thread_times_info_t;
struct thread_basic_info { time_value_t user_time, system_time; integer_t cpu_usage, policy, run_state, flags, suspend_count, sleep_time; };
typedef struct thread_basic_info thread_basic_info_data_t, *thread_basic_info_t;
struct processor_cpu_load_info { unsigned cpu_ticks[4]; };
struct host_cpu_load_info { natural_t cpu_ticks[4]; };
typedef struct processor_cpu_load_info processor_cpu_load_info_data_t, *processor_cpu_load_info_t;
typedef struct host_cpu_load_info host_cpu_load_info_data_t, *host_cpu_load_info_t;
typedef struct __attribute__((aligned(8))) {
  natural_t free_count, active_count, inactive_count, wire_count;
  uint64_t zero_fill_count, reactivations, pageins, pageouts, faults, cow_faults, lookups, hits, purges;
  natural_t purgeable_count, speculative_count;
  uint64_t decompressions, compressions, swapins, swapouts;
  natural_t compressor_page_count, throttled_count, external_page_count, internal_page_count;
  uint64_t total_uncompressed_pages_in_compressor;
} vm_statistics64_data_t;
struct vm_statistics {
  natural_t free_count, active_count, inactive_count, wire_count, zero_fill_count, reactivations, pageins, pageouts, faults, cow_faults, lookups, hits,
      purgeable_count, purges, speculative_count;
};
typedef struct vm_statistics vm_statistics_data_t;
typedef struct vm_statistics *vm_statistics_t;
#define MACH_TASK_BASIC_INFO 20
#define MACH_TASK_BASIC_INFO_COUNT (sizeof(mach_task_basic_info_data_t) / sizeof(natural_t))
#define TASK_INFO_MAX 1024
#define TASK_BASIC_INFO 18
#define TASK_BASIC_INFO_COUNT (sizeof(task_basic_info_data_t) / sizeof(natural_t))
#define TASK_THREAD_TIMES_INFO 3
#define TASK_THREAD_TIMES_INFO_COUNT \
  ((mach_msg_type_number_t)(sizeof(task_thread_times_info_data_t) / sizeof(natural_t)))
#define TASK_VM_INFO 22
#define TASK_VM_INFO_COUNT ((mach_msg_type_number_t)(sizeof(task_vm_info_data_t) / sizeof(natural_t)))
#define THREAD_BASIC_INFO 3
#define THREAD_BASIC_INFO_COUNT (sizeof(thread_basic_info_data_t) / sizeof(natural_t))
#define THREAD_INFO_MAX 32
#define TH_USAGE_SCALE 1000
#define TH_STATE_RUNNING 1
#define TH_STATE_STOPPED 2
#define TH_STATE_WAITING 3
#define TH_STATE_UNINTERRUPTIBLE 4
#define TH_STATE_HALTED 5
#define TH_FLAGS_SWAPPED 1
#define TH_FLAGS_IDLE 2
#define CPU_STATE_USER 0
#define CPU_STATE_SYSTEM 1
#define CPU_STATE_IDLE 2
#define CPU_STATE_NICE 3
#define CPU_STATE_MAX 4
#define PROCESSOR_CPU_LOAD_INFO 2
#define PROCESSOR_CPU_LOAD_INFO_COUNT \
  ((mach_msg_type_number_t)(sizeof(processor_cpu_load_info_data_t) / sizeof(natural_t)))
#define HOST_CPU_LOAD_INFO 3
#define HOST_CPU_LOAD_INFO_COUNT ((mach_msg_type_number_t)(sizeof(host_cpu_load_info_data_t) / sizeof(integer_t)))
#define HOST_VM_INFO 2
#define HOST_VM_INFO_COUNT ((mach_msg_type_number_t)(sizeof(vm_statistics_data_t) / sizeof(integer_t)))
#define HOST_VM_INFO64 4
#define HOST_VM_INFO64_COUNT ((mach_msg_type_number_t)(sizeof(vm_statistics64_data_t) / sizeof(integer_t)))
__BEGIN_DECLS
extern mach_port_t mach_task_self_;
extern vm_size_t vm_page_size;
#define mach_task_self() mach_task_self_
mach_port_t mach_host_self(void), mach_thread_self(void);
kern_return_t task_info(task_name_t, task_flavor_t, task_info_t, mach_msg_type_number_t *), thread_info(thread_act_t, thread_flavor_t, thread_info_t, mach_msg_type_number_t *), task_threads(task_t, thread_act_array_t *, mach_msg_type_number_t *);
kern_return_t host_statistics64(host_t, int, host_info64_t, mach_msg_type_number_t *),
    host_statistics(host_t, int, host_info_t, mach_msg_type_number_t *), host_page_size(host_t, vm_size_t *),
    host_processor_info(host_t, processor_flavor_t, natural_t *, processor_info_array_t *, mach_msg_type_number_t *),
    mach_port_deallocate(mach_port_t, mach_port_name_t);
char *mach_error_string(kern_return_t);
__END_DECLS
#endif
