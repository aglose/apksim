#ifndef APX_OS_SIGNPOST_H
#define APX_OS_SIGNPOST_H
#include <os/log.h>
typedef uint64_t os_signpost_id_t;
typedef enum : uint8_t {
  OS_SIGNPOST_EVENT = 0x00,
  OS_SIGNPOST_INTERVAL_BEGIN = 0x01,
  OS_SIGNPOST_INTERVAL_END = 0x02,
} os_signpost_type_t;
#define OS_SIGNPOST_ID_NULL 0ull
#define OS_SIGNPOST_ID_INVALID (~0ull)
#define OS_SIGNPOST_ID_EXCLUSIVE 0xEEEEB0B5B2B2EEEEull
// Nothing here records signposts.
#define os_signpost_interval_begin(log, id, name, ...) ((void)(log), (void)(id))
#define os_signpost_interval_end(log, id, name, ...) ((void)(log), (void)(id))
#define os_signpost_event_emit(log, id, name, ...) ((void)(log), (void)(id))
__BEGIN_DECLS
os_signpost_id_t os_signpost_id_generate(os_log_t _Nonnull log);
os_signpost_id_t os_signpost_id_make_with_pointer(os_log_t _Nonnull log, const void *_Nullable ptr);
bool os_signpost_enabled(os_log_t _Nonnull log);
__END_DECLS
#endif
