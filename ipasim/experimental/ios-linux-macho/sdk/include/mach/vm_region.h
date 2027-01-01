#ifndef APX_MACH_VM_REGION_H
#define APX_MACH_VM_REGION_H
#include <mach/mach_types.h>
typedef int *vm_region_info_t, *vm_region_info_64_t, vm_region_flavor_t;
typedef mach_port_t memory_object_name_t;
typedef unsigned vm_inherit_t;
typedef int vm_behavior_t;
struct vm_region_basic_info_64 {
  vm_prot_t protection, max_protection;
  vm_inherit_t inheritance;
  boolean_t shared, reserved;
  unsigned long long offset __attribute__((packed, aligned(4)));
  vm_behavior_t behavior;
  unsigned short user_wired_count;
};
struct vm_region_basic_info {
  vm_prot_t protection, max_protection;
  vm_inherit_t inheritance;
  boolean_t shared, reserved;
  uint32_t offset;
  vm_behavior_t behavior;
  unsigned short user_wired_count;
};
typedef struct vm_region_basic_info_64 *vm_region_basic_info_64_t, vm_region_basic_info_data_64_t;
typedef struct vm_region_basic_info *vm_region_basic_info_t, vm_region_basic_info_data_t;
#define VM_REGION_BASIC_INFO_64 9
#define VM_REGION_BASIC_INFO 10
#define VM_REGION_BASIC_INFO_COUNT_64 ((mach_msg_type_number_t)(sizeof(vm_region_basic_info_data_64_t) / sizeof(int)))
#define VM_REGION_BASIC_INFO_COUNT ((mach_msg_type_number_t)(sizeof(vm_region_basic_info_data_t) / sizeof(int)))
#endif
