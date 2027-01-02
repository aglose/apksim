#ifndef APX_MACH_VM_MAP_H
#define APX_MACH_VM_MAP_H
#include <mach/mach_types.h>
#include <mach/vm_region.h>
#include <sys/cdefs.h>
__BEGIN_DECLS
kern_return_t vm_region_64(vm_map_t, vm_address_t *, vm_size_t *, vm_region_flavor_t, vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);
kern_return_t vm_allocate(vm_map_t, vm_address_t *, vm_size_t, int), vm_deallocate(vm_map_t, vm_address_t, vm_size_t), vm_protect(vm_map_t, vm_address_t, vm_size_t, boolean_t, vm_prot_t), vm_read_overwrite(vm_map_t, vm_address_t, vm_size_t, vm_address_t, vm_size_t *);
kern_return_t vm_map(vm_map_t, vm_address_t *, vm_size_t, vm_address_t mask, int flags, mach_port_t object, vm_address_t offset, boolean_t copy, vm_prot_t, vm_prot_t maximum, unsigned inheritance);
kern_return_t vm_remap(vm_map_t, vm_address_t *, vm_size_t, vm_address_t mask, int flags, vm_map_t from, vm_address_t at, boolean_t copy, vm_prot_t *, vm_prot_t *maximum, unsigned inheritance);
__END_DECLS
#endif
