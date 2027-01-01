// One pointer per thread at a fixed distance from the thread pointer, for rawsyscalls.c's thunks (librawslot.so, opened
// by it). A library of its own because initial-exec reserves the static TLS of the whole library that has it, of which
// glibc keeps little for libraries opened late: in libelfloader.so, with its 9 KB of buffers, that library no
// longer loaded ("cannot allocate memory in static TLS block") once others had taken their share.
static __thread void *slot __attribute__((tls_model("initial-exec")));
void **apksim_raw_slot(void) { return &slot; }
