#ifndef APX_MALLOC_MALLOC_H
#define APX_MALLOC_MALLOC_H
#include <sys/cdefs.h>
#include <sys/types.h>
#include <mach/mach_types.h>
typedef struct { unsigned blocks_in_use; size_t size_in_use, max_size_in_use, size_allocated; } malloc_statistics_t;
typedef kern_return_t memory_reader_t(task_t remote_task, vm_address_t remote_address, vm_size_t size, void **local_memory);
typedef void vm_range_recorder_t(task_t, void *context, unsigned type, vm_range_t *, unsigned count);
struct _malloc_zone_t;
typedef struct malloc_introspection_t {
  kern_return_t (*enumerator)(task_t, void *context, unsigned type_mask, vm_address_t zone, memory_reader_t reader, vm_range_recorder_t recorder);
  size_t (*good_size)(struct _malloc_zone_t *, size_t);
  boolean_t (*check)(struct _malloc_zone_t *);
  void (*print)(struct _malloc_zone_t *, boolean_t verbose);
  void (*log)(struct _malloc_zone_t *, void *address);
  void (*force_lock)(struct _malloc_zone_t *);
  void (*force_unlock)(struct _malloc_zone_t *);
  void (*statistics)(struct _malloc_zone_t *, malloc_statistics_t *);
  boolean_t (*zone_locked)(struct _malloc_zone_t *);
} malloc_introspection_t;
typedef struct _malloc_zone_t {
  void *reserved1, *reserved2;
  size_t (*size)(struct _malloc_zone_t *, const void *);
  void *(*malloc)(struct _malloc_zone_t *, size_t);
  void *(*calloc)(struct _malloc_zone_t *, size_t, size_t);
  void *(*valloc)(struct _malloc_zone_t *, size_t);
  void (*free)(struct _malloc_zone_t *, void *);
  void *(*realloc)(struct _malloc_zone_t *, void *, size_t);
  void (*destroy)(struct _malloc_zone_t *);
  const char *zone_name;
  unsigned (*batch_malloc)(struct _malloc_zone_t *, size_t, void **, unsigned);
  void (*batch_free)(struct _malloc_zone_t *, void **, unsigned);
  struct malloc_introspection_t *introspect;
  unsigned version;
} malloc_zone_t;
#define MALLOC_PTR_IN_USE_RANGE_TYPE 1
#define MALLOC_PTR_REGION_RANGE_TYPE 2
__BEGIN_DECLS
malloc_zone_t *malloc_default_zone(void), *malloc_create_zone(vm_size_t, unsigned), *malloc_zone_from_ptr(const void *);
void malloc_destroy_zone(malloc_zone_t *), malloc_zone_free(malloc_zone_t *, void *), malloc_set_zone_name(malloc_zone_t *, const char *), malloc_zone_statistics(malloc_zone_t *, malloc_statistics_t *);
void *malloc_zone_malloc(malloc_zone_t *, size_t), *malloc_zone_calloc(malloc_zone_t *, size_t, size_t), *malloc_zone_valloc(malloc_zone_t *, size_t), *malloc_zone_realloc(malloc_zone_t *, void *, size_t), *malloc_zone_memalign(malloc_zone_t *, size_t, size_t);
kern_return_t malloc_get_all_zones(task_t, memory_reader_t, vm_address_t **addresses, unsigned *count);
size_t malloc_size(const void *), malloc_good_size(size_t), malloc_zone_pressure_relief(malloc_zone_t *, size_t);
__END_DECLS
#endif
