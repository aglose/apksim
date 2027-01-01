#ifndef APX_MACH_MACH_TYPES_H
#define APX_MACH_MACH_TYPES_H
#include <stdint.h>
#include <sys/types.h>
typedef int kern_return_t, integer_t, boolean_t, vm_prot_t, cpu_type_t, cpu_subtype_t;
typedef unsigned natural_t, mach_msg_type_number_t, mach_port_name_t;
typedef natural_t mach_port_t, task_t, thread_t, host_t, vm_map_t, task_name_t, thread_act_t, processor_flavor_t, task_flavor_t, thread_flavor_t;
typedef uintptr_t vm_size_t, vm_address_t, vm_offset_t;
typedef uint64_t mach_vm_address_t, mach_vm_size_t;
typedef struct { vm_address_t address; vm_size_t size; } vm_range_t;
typedef integer_t *task_info_t, *thread_info_t, *host_info_t, *host_info64_t, *processor_info_array_t;
typedef thread_t *thread_act_array_t, *thread_array_t;
typedef integer_t task_info_data_t[1024], thread_info_data_t[32];
typedef mach_port_t processor_t, processor_set_t, semaphore_t, mach_port_right_t;
typedef struct { integer_t seconds, microseconds; } time_value_t;
#define KERN_SUCCESS 0
#define KERN_INVALID_ADDRESS 1
#define KERN_PROTECTION_FAILURE 2
#define KERN_NO_SPACE 3
#define KERN_INVALID_ARGUMENT 4
#define KERN_FAILURE 5
#define KERN_RESOURCE_SHORTAGE 6
#define KERN_NO_ACCESS 8
#define KERN_MEMORY_FAILURE 9
#define KERN_MEMORY_ERROR 10
#define MACH_PORT_NULL 0
#define TASK_NULL ((task_t)0)
#define VM_PROT_READ 1
#define VM_PROT_WRITE 2
#define VM_PROT_EXECUTE 4
#define VM_FLAGS_FIXED 0
#define VM_FLAGS_ANYWHERE 1
#endif
