// Libraries whose C interface is the same on both systems, and the parts of libSystem that need little or nothing: zlib, SQLite,
// the rest of <math.h>, <search.h>, glob, Mach semaphores.
#include "host.h"

#include <complex.h>
#undef I
#include <dlfcn.h>
#include <ctype.h>
#include <errno.h>
#include <fenv.h>
#include <dirent.h>
#include <fnmatch.h>
#include <getopt.h>
#include <glob.h>
#include <math.h>
#include <search.h>
#include <semaphore.h>
#include <signal.h>
#include <sys/ipc.h>
#include <sys/shm.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <utime.h>
#include <wchar.h>
#include <zlib.h>

// ---- SQLite: the system's own library, opened by the first app that asks for it (apx_sqlite is for macho.c) ----
// Those that need nothing more, for build.py:
// SYMBOLS-BEGIN
// X(sqlite3_aggregate_context) X(sqlite3_aggregate_count) X(sqlite3_auto_extension) X(sqlite3_autovacuum_pages)
// X(sqlite3_backup_finish) X(sqlite3_backup_init) X(sqlite3_backup_pagecount) X(sqlite3_backup_remaining) X(sqlite3_backup_step)
// X(sqlite3_bind_blob) X(sqlite3_bind_blob64) X(sqlite3_bind_double) X(sqlite3_bind_int) X(sqlite3_bind_int64) X(sqlite3_bind_null)
// X(sqlite3_bind_parameter_count) X(sqlite3_bind_parameter_index) X(sqlite3_bind_parameter_name) X(sqlite3_bind_pointer)
// X(sqlite3_bind_text) X(sqlite3_bind_text16) X(sqlite3_bind_text64) X(sqlite3_bind_value) X(sqlite3_bind_zeroblob)
// X(sqlite3_bind_zeroblob64) X(sqlite3_blob_bytes) X(sqlite3_blob_close) X(sqlite3_blob_open) X(sqlite3_blob_read)
// X(sqlite3_blob_reopen) X(sqlite3_blob_write) X(sqlite3_busy_handler) X(sqlite3_busy_timeout) X(sqlite3_cancel_auto_extension)
// X(sqlite3_changes) X(sqlite3_changes64) X(sqlite3_clear_bindings) X(sqlite3_close) X(sqlite3_close_v2)
// X(sqlite3_collation_needed) X(sqlite3_collation_needed16) X(sqlite3_column_blob) X(sqlite3_column_bytes)
// X(sqlite3_column_bytes16) X(sqlite3_column_count) X(sqlite3_column_database_name) X(sqlite3_column_database_name16)
// X(sqlite3_column_decltype) X(sqlite3_column_decltype16) X(sqlite3_column_double) X(sqlite3_column_int) X(sqlite3_column_int64)
// X(sqlite3_column_name) X(sqlite3_column_name16) X(sqlite3_column_origin_name) X(sqlite3_column_origin_name16)
// X(sqlite3_column_table_name) X(sqlite3_column_table_name16) X(sqlite3_column_text) X(sqlite3_column_text16)
// X(sqlite3_column_type) X(sqlite3_column_value) X(sqlite3_commit_hook) X(sqlite3_compileoption_get) X(sqlite3_compileoption_used)
// X(sqlite3_complete) X(sqlite3_complete16) X(sqlite3_context_db_handle) X(sqlite3_create_collation) X(sqlite3_create_collation16)
// X(sqlite3_create_collation_v2) X(sqlite3_create_filename) X(sqlite3_create_function) X(sqlite3_create_function16)
// X(sqlite3_create_function_v2) X(sqlite3_create_module) X(sqlite3_create_module_v2) X(sqlite3_create_window_function)
// X(sqlite3_data_count) X(sqlite3_data_directory) X(sqlite3_database_file_object) X(sqlite3_db_cacheflush) X(sqlite3_db_filename)
// X(sqlite3_db_handle) X(sqlite3_db_mutex) X(sqlite3_db_name) X(sqlite3_db_readonly) X(sqlite3_db_release_memory)
// X(sqlite3_db_status) X(sqlite3_declare_vtab) X(sqlite3_deserialize) X(sqlite3_drop_modules) X(sqlite3_enable_load_extension)
// X(sqlite3_enable_shared_cache) X(sqlite3_errcode) X(sqlite3_errmsg) X(sqlite3_errmsg16) X(sqlite3_error_offset) X(sqlite3_errstr)
// X(sqlite3_exec) X(sqlite3_expanded_sql) X(sqlite3_expired) X(sqlite3_extended_errcode) X(sqlite3_extended_result_codes)
// X(sqlite3_file_control) X(sqlite3_filename_database) X(sqlite3_filename_journal) X(sqlite3_filename_wal) X(sqlite3_finalize)
// X(sqlite3_free) X(sqlite3_free_filename) X(sqlite3_free_table) X(sqlite3_get_autocommit) X(sqlite3_get_auxdata)
// X(sqlite3_get_clientdata) X(sqlite3_get_table) X(sqlite3_global_recover) X(sqlite3_hard_heap_limit64) X(sqlite3_initialize)
// X(sqlite3_interrupt) X(sqlite3_is_interrupted) X(sqlite3_keyword_check) X(sqlite3_keyword_count) X(sqlite3_keyword_name)
// X(sqlite3_last_insert_rowid) X(sqlite3_libversion) X(sqlite3_libversion_number) X(sqlite3_limit) X(sqlite3_load_extension)
// X(sqlite3_malloc) X(sqlite3_malloc64) X(sqlite3_memory_alarm) X(sqlite3_memory_highwater) X(sqlite3_memory_used) X(sqlite3_msize)
// X(sqlite3_mutex_alloc) X(sqlite3_mutex_enter) X(sqlite3_mutex_free) X(sqlite3_mutex_leave) X(sqlite3_mutex_try)
// X(sqlite3_next_stmt) X(sqlite3_os_end) X(sqlite3_os_init)
// X(sqlite3_overload_function) X(sqlite3_prepare) X(sqlite3_prepare16) X(sqlite3_prepare16_v2) X(sqlite3_prepare16_v3)
// X(sqlite3_prepare_v2) X(sqlite3_prepare_v3) X(sqlite3_preupdate_blobwrite) X(sqlite3_preupdate_count) X(sqlite3_preupdate_depth)
// X(sqlite3_preupdate_hook) X(sqlite3_preupdate_new) X(sqlite3_preupdate_old) X(sqlite3_profile) X(sqlite3_progress_handler)
// X(sqlite3_randomness) X(sqlite3_realloc) X(sqlite3_realloc64) X(sqlite3_release_memory) X(sqlite3_reset)
// X(sqlite3_reset_auto_extension) X(sqlite3_result_blob) X(sqlite3_result_blob64) X(sqlite3_result_double) X(sqlite3_result_error)
// X(sqlite3_result_error16) X(sqlite3_result_error_code) X(sqlite3_result_error_nomem) X(sqlite3_result_error_toobig)
// X(sqlite3_result_int) X(sqlite3_result_int64) X(sqlite3_result_null) X(sqlite3_result_pointer) X(sqlite3_result_subtype)
// X(sqlite3_result_text) X(sqlite3_result_text16) X(sqlite3_result_text16be) X(sqlite3_result_text16le) X(sqlite3_result_text64)
// X(sqlite3_result_value) X(sqlite3_result_zeroblob) X(sqlite3_result_zeroblob64) X(sqlite3_rollback_hook)
// X(sqlite3_rtree_geometry_callback) X(sqlite3_rtree_query_callback) X(sqlite3_serialize) X(sqlite3_set_authorizer)
// X(sqlite3_set_auxdata) X(sqlite3_set_clientdata) X(sqlite3_set_last_insert_rowid) X(sqlite3_shutdown) X(sqlite3_sleep)
// X(sqlite3_soft_heap_limit) X(sqlite3_soft_heap_limit64) X(sqlite3_sourceid) X(sqlite3_sql) X(sqlite3_status) X(sqlite3_status64)
// X(sqlite3_step) X(sqlite3_stmt_busy) X(sqlite3_stmt_explain) X(sqlite3_stmt_isexplain) X(sqlite3_stmt_readonly)
// X(sqlite3_stmt_status) X(sqlite3_str_append) X(sqlite3_str_appendall) X(sqlite3_str_appendchar) X(sqlite3_str_errcode)
// X(sqlite3_str_finish) X(sqlite3_str_length) X(sqlite3_str_new) X(sqlite3_str_reset) X(sqlite3_str_value) X(sqlite3_strglob)
// X(sqlite3_stricmp) X(sqlite3_strlike) X(sqlite3_strnicmp) X(sqlite3_system_errno) X(sqlite3_table_column_metadata)
// X(sqlite3_temp_directory) X(sqlite3_thread_cleanup) X(sqlite3_threadsafe) X(sqlite3_total_changes) X(sqlite3_total_changes64)
// X(sqlite3_trace) X(sqlite3_trace_v2) X(sqlite3_transfer_bindings) X(sqlite3_txn_state) X(sqlite3_unlock_notify)
// X(sqlite3_update_hook) X(sqlite3_uri_boolean) X(sqlite3_uri_int64) X(sqlite3_uri_key) X(sqlite3_uri_parameter)
// X(sqlite3_user_data) X(sqlite3_value_blob) X(sqlite3_value_bytes) X(sqlite3_value_bytes16) X(sqlite3_value_double)
// X(sqlite3_value_dup) X(sqlite3_value_encoding) X(sqlite3_value_free) X(sqlite3_value_frombind) X(sqlite3_value_int)
// X(sqlite3_value_int64) X(sqlite3_value_nochange) X(sqlite3_value_numeric_type) X(sqlite3_value_pointer) X(sqlite3_value_subtype)
// X(sqlite3_value_text) X(sqlite3_value_text16) X(sqlite3_value_text16be) X(sqlite3_value_text16le) X(sqlite3_value_type)
// X(sqlite3_version) X(sqlite3_vfs_find) X(sqlite3_vfs_register) X(sqlite3_vfs_unregister) X(sqlite3_vtab_collation)
// X(sqlite3_vtab_distinct) X(sqlite3_vtab_in) X(sqlite3_vtab_in_first) X(sqlite3_vtab_in_next) X(sqlite3_vtab_nochange)
// X(sqlite3_vtab_on_conflict) X(sqlite3_vtab_rhs_value) X(sqlite3_wal_autocheckpoint) X(sqlite3_wal_checkpoint)
// X(sqlite3_wal_checkpoint_v2) X(sqlite3_wal_hook)
// SYMBOLS-END
void *apx_sqlite(const char *name) {
  static void *lib;
  if (!lib) {
    lib = dlopen("libsqlite3.so.0", RTLD_NOW | RTLD_LOCAL);
    if (!lib) { apx_gap("libsqlite3 (libsqlite3.so.0 is not installed)"); return NULL; }
  }
  return dlsym(lib, name);
}
#define SQL(result, name, ...) ((result (*)(__VA_ARGS__))apx_sqlite(#name))
char *sh_sqlite3_mprintf(const char *f, char *ap) { va_list l; apx_to_va(&l, ap); return SQL(char *, sqlite3_vmprintf, const char *, va_list)(f, l); }
char *sh_sqlite3_snprintf(int n, char *to, const char *f, char *ap) {
  va_list l;
  apx_to_va(&l, ap);
  return SQL(char *, sqlite3_vsnprintf, int, char *, const char *, va_list)(n, to, f, l);
}
void sh_sqlite3_str_appendf(void *s, const char *f, char *ap) { va_list l; apx_to_va(&l, ap); SQL(void, sqlite3_str_vappendf, void *, const char *, va_list)(s, f, l); }
void sh_sqlite3_log(int code, const char *f, char *ap) {
  char *text = sh_sqlite3_mprintf(f, ap);
  SQL(void, sqlite3_log, int, const char *, ...)(code, "%s", text);
  SQL(void, sqlite3_free, void *)(text);
}
// Their further arguments are integers and pointers, at most three.
int sh_sqlite3_config(int op, long *a) { return SQL(int, sqlite3_config, int, ...)(op, a[0], a[1], a[2]); }
int sh_sqlite3_db_config(void *db, int op, long *a) { return SQL(int, sqlite3_db_config, void *, int, ...)(db, op, a[0], a[1], a[2]); }
int sh_sqlite3_vtab_config(void *db, int op, long *a) { return SQL(int, sqlite3_vtab_config, void *, int, ...)(db, op, a[0], a[1], a[2]); }
extern void apx_va_sqlite3_mprintf(), apx_va_sqlite3_snprintf(), apx_va_sqlite3_str_appendf(), apx_va_sqlite3_log(), apx_va_sqlite3_config(),
    apx_va_sqlite3_db_config(), apx_va_sqlite3_vtab_config();

// 'now' in a statement asks the file system layer for the date. What is set here is the default layer's own table, which an app that brings its own
// calls through; the library has it only from when it was initialised, before which an app may configure it.
typedef struct Vfs {  // sqlite3_vfs
  int version, file_size, longest;
  struct Vfs *next;
  const char *name;
  void *data, *open, *delete, *access, *full, *dl_open, *dl_error, *dl_sym, *dl_close, *randomness, *sleep;
  int (*days)(struct Vfs *, double *);
  void *last_error;
  int (*ms)(struct Vfs *, int64_t *);
} Vfs;
static int julian_ms(Vfs *v, int64_t *out) { (void)v; *out = apx_wall_ns() / 1000000 + 210866760000000; return 0; }
static int julian_days(Vfs *v, double *out) { int64_t ms; julian_ms(v, &ms); *out = (double)ms / 86400000; return 0; }
static void use_clock(void) {
  for (Vfs *v = SQL(Vfs *, sqlite3_vfs_find, const char *)(NULL); v; v = v->next) {
    if (strncmp(v->name, "unix", 4)) continue;
    v->days = julian_days;
    if (v->version >= 2) v->ms = julian_ms;
  }
}
static int opened(int r) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  if (!r) pthread_once(&once, use_clock);
  return r;
}
int sh_sqlite3_open(const char *file, void **db) { return opened(SQL(int, sqlite3_open, const char *, void **)(file, db)); }
int sh_sqlite3_open16(const void *file, void **db) { return opened(SQL(int, sqlite3_open16, const void *, void **)(file, db)); }
int sh_sqlite3_open_v2(const char *file, void **db, int flags, const char *vfs) {
  return opened(SQL(int, sqlite3_open_v2, const char *, void **, int, const char *)(file, db, flags, vfs));
}

// ---- The floating-point environment: the same bits, kept in 8 bytes for each register instead of 4 ----
typedef struct { uint64_t fpsr, fpcr; } DarwinFenv;
static DarwinFenv default_env;
static int sh_fegetenv(DarwinFenv *d) { fenv_t e; fegetenv(&e); *d = (DarwinFenv){e.__fpsr, e.__fpcr}; return 0; }
static int sh_fesetenv(const DarwinFenv *d) { fenv_t e = {.__fpsr = (unsigned)d->fpsr, .__fpcr = (unsigned)d->fpcr}; return fesetenv(&e); }
static int sh_feholdexcept(DarwinFenv *d) { sh_fegetenv(d); feclearexcept(FE_ALL_EXCEPT); return 0; }
static int sh_feupdateenv(const DarwinFenv *d) { int raised = fetestexcept(FE_ALL_EXCEPT); sh_fesetenv(d); return feraiseexcept(raised); }

// ---- Patterns ----
static int sh_fnmatch(const char *pattern, const char *s, int f) {
  return fnmatch(pattern, s, (f & 1 ? FNM_NOESCAPE : 0) | (f & 2 ? FNM_PATHNAME : 0) | (f & 0x1c));
}
typedef struct { size_t count; int matches; size_t offs; int flags; char **paths; void *functions[6]; } DarwinGlob;
// The app's own functions for folders. They have its own structures, and here those of this system are made of them.
static _Thread_local const DarwinGlob *asked;
static void alt_close(void *dir) { ((void (*)(void *))asked->functions[1])(dir); }
static struct dirent *alt_read(void *dir) {
  static _Thread_local struct dirent e;
  const DarwinDirent *d = ((const DarwinDirent *(*)(void *))asked->functions[2])(dir);
  if (!d) return NULL;
  e = (struct dirent){.d_ino = d->ino, .d_type = d->type, .d_reclen = sizeof e};
  snprintf(e.d_name, sizeof e.d_name, "%.*s", (int)d->namlen, d->name);
  return &e;
}
static void *alt_open(const char *path) { return ((void *(*)(const char *))asked->functions[3])(path); }
static int alt_status(int which, const char *path, struct stat *s) {
  DarwinStat d = {0};
  int r = ((int (*)(const char *, DarwinStat *))asked->functions[which])(path, &d);
  *s = (struct stat){.st_mode = d.mode, .st_ino = d.ino, .st_dev = (dev_t)d.dev, .st_nlink = d.nlink};
  return r;
}
static int alt_lstat(const char *path, struct stat *s) { return alt_status(4, path, s); }
static int alt_stat(const char *path, struct stat *s) { return alt_status(5, path, s); }
static int sh_glob(const char *pattern, int f, int (*failed)(const char *, int), DarwinGlob *d) {
  glob_t g = {.gl_offs = f & 2 ? d->offs : 0};
  bool own = f & 0x40 && d->functions[1] && d->functions[2] && d->functions[3] && d->functions[4] && d->functions[5];
  if (f & 1) g.gl_pathc = d->count, g.gl_pathv = d->paths;  // GLOB_APPEND
  if (own) g.gl_closedir = alt_close, g.gl_readdir = alt_read, g.gl_opendir = alt_open, g.gl_lstat = alt_lstat, g.gl_stat = alt_stat;
  size_t had = g.gl_pathc;
  const DarwinGlob *before = asked, now = *d;
  asked = &now;
  int r = glob(pattern, (f & 1 ? GLOB_APPEND : 0) | (f & 2 ? GLOB_DOOFFS : 0) | (own ? GLOB_ALTDIRFUNC : 0) |
                            (f & 4 ? GLOB_ERR : 0) | (f & 8 ? GLOB_MARK : 0) | (f & 0x10 ? GLOB_NOCHECK : 0) | (f & 0x20 ? GLOB_NOSORT : 0) | (f & 0x80 ? GLOB_BRACE : 0) |
                            (f & 0x200 ? GLOB_NOMAGIC : 0) | (f & 0x800 ? GLOB_TILDE : 0) | (f & 0x2000 ? GLOB_NOESCAPE : 0), failed, &g);
  asked = before;
  d->count = g.gl_pathc, d->matches = (int)(g.gl_pathc - had), d->flags = f, d->paths = g.gl_pathv;
  return r == GLOB_NOSPACE ? -1 : r == GLOB_ABORTED ? -2 : r == GLOB_NOMATCH ? -3 : r;
}
static void sh_globfree(DarwinGlob *d) {
  glob_t g = {.gl_pathc = d->count, .gl_pathv = d->paths, .gl_offs = d->flags & 2 ? d->offs : 0, .gl_flags = d->flags & 2 ? GLOB_DOOFFS : 0};
  if (g.gl_pathv) globfree(&g);
  d->paths = NULL;
  d->count = 0;
}

// ---- Mach semaphores: a port name is 0x5e000000 and an index ----
enum { SEMAPHORES = 4096, SEM_NAME = 0x5e000000, KERN_OK = 0, KERN_INVALID_NAME = 15, KERN_SHORTAGE = 6, KERN_TIMED_OUT = 49, KERN_ABORTED = 14 };
static struct { sem_t sem; _Atomic int used; } *semaphores;
static pthread_mutex_t sem_lock = PTHREAD_MUTEX_INITIALIZER;
static sem_t *sem_of(unsigned name) { unsigned i = name - SEM_NAME; return semaphores && i < SEMAPHORES && semaphores[i].used ? &semaphores[i].sem : NULL; }
static int semaphore_create(unsigned task, unsigned *out, int policy, int value) {
  (void)task, (void)policy;
  int r = KERN_SHORTAGE;
  pthread_mutex_lock(&sem_lock);
  if (!semaphores) semaphores = calloc(SEMAPHORES, sizeof *semaphores);
  for (unsigned i = 0; semaphores && i < SEMAPHORES && r; i++)
    if (!semaphores[i].used) { sem_init(&semaphores[i].sem, 0, value < 0 ? 0 : (unsigned)value); semaphores[i].used = 1; *out = SEM_NAME + i; r = KERN_OK; }
  pthread_mutex_unlock(&sem_lock);
  return r;
}
static int semaphore_destroy(unsigned task, unsigned name) {
  (void)task;
  sem_t *s = sem_of(name);
  if (!s) return KERN_INVALID_NAME;
  semaphores[name - SEM_NAME].used = 0;
  return KERN_OK;
}
static int semaphore_signal(unsigned name) { sem_t *s = sem_of(name); return !s ? KERN_INVALID_NAME : sem_post(s) ? KERN_ABORTED : KERN_OK; }
static int semaphore_wait(unsigned name) { sem_t *s = sem_of(name); return !s ? KERN_INVALID_NAME : sem_wait(s) ? KERN_ABORTED : KERN_OK; }
typedef struct { unsigned sec; int nsec; } MachTime;
static int semaphore_timedwait(unsigned name, MachTime t) {
  sem_t *s = sem_of(name);
  if (!s) return KERN_INVALID_NAME;
  struct timespec at;
  clock_gettime(CLOCK_MONOTONIC, &at);
  at.tv_nsec += t.nsec;
  at.tv_sec += t.sec + at.tv_nsec / 1000000000;
  at.tv_nsec %= 1000000000;
  return !sem_clockwait(s, CLOCK_MONOTONIC, &at) ? KERN_OK : errno == ETIMEDOUT ? KERN_TIMED_OUT : KERN_ABORTED;
}

// ---- The rest ----
static void srandomdev(void) { srandom(arc4random()); }
static uint32_t swap32(uint32_t v) { return __builtin_bswap32(v); }
static uint32_t swap16(uint32_t v) { return __builtin_bswap16((uint16_t)v); }

#define AS(name, fn) {name, (void *)fn}
const ApxSym apx_syms_libs[] = {
    // SYMBOLS-BEGIN
    X(adler32) X(adler32_combine) X(adler32_z) X(crc32) X(crc32_combine) X(crc32_z) X(get_crc_table) X(zlibVersion) X(zError) X(zlibCompileFlags)
    X(compress) X(compress2) X(compressBound) X(uncompress) X(uncompress2) X(deflateInit_) X(deflateInit2_) X(deflate) X(deflateEnd) X(deflateReset)
    X(deflateResetKeep) X(deflateBound) X(deflateCopy) X(deflateParams) X(deflatePrime) X(deflatePending) X(deflateSetDictionary) X(deflateGetDictionary)
    X(deflateSetHeader) X(deflateTune) X(inflateInit_) X(inflateInit2_) X(inflate) X(inflateEnd) X(inflateReset) X(inflateReset2) X(inflateResetKeep) X(inflateSync)
    X(inflateCopy) X(inflateMark) X(inflatePrime) X(inflateSetDictionary) X(inflateGetDictionary) X(inflateGetHeader) X(inflateBackInit_) X(inflateBack)
    X(inflateBackEnd) X(gzopen) X(gzdopen) X(gzbuffer) X(gzread) X(gzfread) X(gzwrite) X(gzfwrite) X(gzclose) X(gzclose_r) X(gzclose_w) X(gzeof) X(gzerror)
    X(gzclearerr) X(gzflush) X(gzgetc) X(gzgetc_) X(gzgets) X(gzputc) X(gzputs) X(gzungetc) X(gzseek) X(gztell) X(gzoffset) X(gzrewind) X(gzdirect) X(gzsetparams)
    AS("_sqlite3_mprintf", apx_va_sqlite3_mprintf), AS("_sqlite3_vmprintf", sh_sqlite3_mprintf), AS("_sqlite3_snprintf", apx_va_sqlite3_snprintf),
    AS("_sqlite3_vsnprintf", sh_sqlite3_snprintf), AS("_sqlite3_str_appendf", apx_va_sqlite3_str_appendf), AS("_sqlite3_str_vappendf", sh_sqlite3_str_appendf),
    AS("_sqlite3_log", apx_va_sqlite3_log), AS("_sqlite3_config", apx_va_sqlite3_config), AS("_sqlite3_db_config", apx_va_sqlite3_db_config),
    AS("_sqlite3_vtab_config", apx_va_sqlite3_vtab_config),
    AS("_sqlite3_open", sh_sqlite3_open), AS("_sqlite3_open16", sh_sqlite3_open16), AS("_sqlite3_open_v2", sh_sqlite3_open_v2),
    // A long double is a double on iOS.
    AS("_acosl", acos), AS("_asinl", asin), AS("_atanl", atan), AS("_atan2l", atan2), AS("_cosl", cos), AS("_coshl", cosh),
    AS("_exp2l", exp2), AS("_expm1l", expm1), AS("_frexpl", frexp), AS("_hypotl", hypot), AS("_ldexpl", ldexp),
    AS("_log10l", log10), AS("_log1pl", log1p), AS("_log2l", log2), AS("_logbl", logb), AS("_modfl", modf), AS("_rintl", rint),
    AS("_sinl", sin), AS("_sinhl", sinh), AS("_tanl", tan), AS("_tanhl", tanh), AS("_truncl", trunc), AS("_acoshl", acosh),
    AS("_asinhl", asinh), AS("_atanhl", atanh), AS("_cbrtl", cbrt), AS("_copysignl", copysign), AS("_erfl", erf),
    AS("_erfcl", erfc), AS("_fdiml", fdim), AS("_fmal", fma), AS("_ilogbl", ilogb), AS("_lgammal", lgamma), AS("_llrintl", llrint),
    AS("_llroundl", llround), AS("_lrintl", lrint), AS("_lroundl", lround), AS("_nanl", nan), AS("_nearbyintl", nearbyint),
    AS("_nextafterl", nextafter), AS("_nexttowardl", nextafter), AS("_remainderl", remainder), AS("_remquol", remquo),
    AS("_scalblnl", scalbln), AS("_scalbnl", scalbn), AS("_tgammal", tgamma),
    X(nan) X(nanf) X(scalbln) X(scalblnf) AS("_nexttoward", nextafter), X(j0) X(j1) X(jn) X(y0) X(y1) X(yn) X(scalb) X(significand) X(drem)
    X(cabs) X(cabsf) X(carg) X(cargf) X(conj) X(conjf) X(cexp) X(cexpf) X(clog) X(clogf) X(cpow) X(cpowf) X(csqrt) X(csqrtf) X(csin) X(csinf) X(ccos) X(ccosf)
    X(ctan) X(ctanf) X(csinh) X(csinhf) X(ccosh) X(ccoshf) X(ctanh) X(ctanhf) X(creal) X(crealf) X(cimag) X(cimagf)
    X(feclearexcept) X(feraiseexcept) X(fetestexcept) X(fegetround) X(fesetround) AS("_fegetenv", sh_fegetenv), AS("_fesetenv", sh_fesetenv),
    AS("_feholdexcept", sh_feholdexcept), AS("_feupdateenv", sh_feupdateenv), {"__FE_DFL_ENV", &default_env},
    X(tsearch) X(tfind) X(tdelete) X(twalk) X(hcreate) X(hdestroy) X(hsearch) X(lfind) X(lsearch) X(insque) X(remque)
    AS("_fnmatch", sh_fnmatch), AS("_glob", sh_glob), AS("_glob$INODE64", sh_glob), AS("_globfree", sh_globfree),
    X(semaphore_create) X(semaphore_destroy) X(semaphore_signal) X(semaphore_wait) X(semaphore_timedwait)
    X(srandomdev) X(jrand48) X(seed48) X(lcong48) X(ecvt) X(fcvt) X(gcvt) X(toascii) X(putenv) X(getloadavg) X(nice) X(tempnam) X(tmpnam) X(mktemp)
    X(mkfifo) X(ttyname) X(ftok) X(shmget) X(shmat) X(shmdt) X(utime) X(setbuffer) X(getdtablesize) X(ftrylockfile)
    X(getopt) X(getopt_long) X(getopt_long_only) X(wcwidth) X(wcswidth) {"_optarg", &optarg}, {"_optind", &optind}, {"_opterr", &opterr}, {"_optopt", &optopt},
    X(wait) X(waitpid) X(wait3) X(wait4) X(setuid) X(setgid) X(seteuid) X(setegid) X(setpgid) X(setsid) X(getlogin) X(getlogin_r)
    AS("_htonl", swap32), AS("_ntohl", swap32), AS("_htons", swap16), AS("_ntohs", swap16),
    // SYMBOLS-END
    {NULL, NULL}};
