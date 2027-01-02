// What os_log() and os_signpost() of the overlay call. Its arguments become the buffer that the compiler makes for C's os_log, with
// _os_log_encode of the Swift project (format.m), and go the same way. Nothing here records signposts.
#include <errno.h>
#include <os/log.h>
#include <os/signpost.h>
#include <stdio.h>
#include "format.h"

void *_swift_os_log_return_address(void) { return __builtin_return_address(1); }

void _swift_os_log(const void *dso, const void *ra, os_log_t log, os_log_type_t type, const char *format, va_list args) {
  char buf[OS_LOG_FMT_BUF_SIZE];
  os_trace_blob_s blob = {.ob_s = buf, .ob_size = sizeof buf, .ob_binary = true};
  if (_os_log_encode(buf, format, args, errno, &blob)) _os_log_impl((void *)dso, log, type, format, (uint8_t *)buf, blob.ob_len);
}

void _swift_os_log_reportError(uint32_t flags, const char *message) { fprintf(stderr, "%s\n", message); }

void _swift_os_signpost_with_format(const void *dso, const void *ra, os_log_t log, os_signpost_type_t type, const char *name,
                                    os_signpost_id_t id, const char *format, va_list args) {}
void _swift_os_signpost(const void *dso, const void *ra, os_log_t log, os_signpost_type_t type, const char *name, os_signpost_id_t id) {}
