// SQLite's C interface (sqlite.org/c3ref), as the system library has it: 3.39 and later. It is in the public domain.
#ifndef APX_SQLITE3_H
#define APX_SQLITE3_H
#include <stdarg.h>
#ifdef __cplusplus
extern "C" {
#endif
#ifndef SQLITE_API
#define SQLITE_API
#endif
#define SQLITE_VERSION "3.39.0"
#define SQLITE_VERSION_NUMBER 3039000

typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
typedef struct sqlite3_value sqlite3_value;
typedef struct sqlite3_context sqlite3_context;
typedef struct sqlite3_blob sqlite3_blob;
typedef struct sqlite3_backup sqlite3_backup;
typedef struct sqlite3_mutex sqlite3_mutex;
typedef struct sqlite3_str sqlite3_str;
typedef struct sqlite3_vfs sqlite3_vfs;
typedef struct sqlite3_module sqlite3_module;
typedef long long int sqlite_int64, sqlite3_int64;
typedef unsigned long long int sqlite_uint64, sqlite3_uint64;
typedef const char *sqlite3_filename;
typedef void (*sqlite3_destructor_type)(void *);
typedef int (*sqlite3_callback)(void *, int, char **, char **);
#define SQLITE_STATIC ((sqlite3_destructor_type)0)
#define SQLITE_TRANSIENT ((sqlite3_destructor_type)-1)

// Results
#define SQLITE_OK 0
#define SQLITE_ERROR 1
#define SQLITE_INTERNAL 2
#define SQLITE_PERM 3
#define SQLITE_ABORT 4
#define SQLITE_BUSY 5
#define SQLITE_LOCKED 6
#define SQLITE_NOMEM 7
#define SQLITE_READONLY 8
#define SQLITE_INTERRUPT 9
#define SQLITE_IOERR 10
#define SQLITE_CORRUPT 11
#define SQLITE_NOTFOUND 12
#define SQLITE_FULL 13
#define SQLITE_CANTOPEN 14
#define SQLITE_PROTOCOL 15
#define SQLITE_EMPTY 16
#define SQLITE_SCHEMA 17
#define SQLITE_TOOBIG 18
#define SQLITE_CONSTRAINT 19
#define SQLITE_MISMATCH 20
#define SQLITE_MISUSE 21
#define SQLITE_NOLFS 22
#define SQLITE_AUTH 23
#define SQLITE_FORMAT 24
#define SQLITE_RANGE 25
#define SQLITE_NOTADB 26
#define SQLITE_NOTICE 27
#define SQLITE_WARNING 28
#define SQLITE_ROW 100
#define SQLITE_DONE 101
// Extended results
#define SQLITE_ERROR_MISSING_COLLSEQ (SQLITE_ERROR | (1 << 8))
#define SQLITE_ERROR_RETRY (SQLITE_ERROR | (2 << 8))
#define SQLITE_ERROR_SNAPSHOT (SQLITE_ERROR | (3 << 8))
#define SQLITE_IOERR_READ (SQLITE_IOERR | (1 << 8))
#define SQLITE_IOERR_SHORT_READ (SQLITE_IOERR | (2 << 8))
#define SQLITE_IOERR_WRITE (SQLITE_IOERR | (3 << 8))
#define SQLITE_IOERR_FSYNC (SQLITE_IOERR | (4 << 8))
#define SQLITE_IOERR_DELETE (SQLITE_IOERR | (10 << 8))
#define SQLITE_IOERR_NOMEM (SQLITE_IOERR | (12 << 8))
#define SQLITE_IOERR_ACCESS (SQLITE_IOERR | (13 << 8))
#define SQLITE_IOERR_LOCK (SQLITE_IOERR | (15 << 8))
#define SQLITE_LOCKED_SHAREDCACHE (SQLITE_LOCKED | (1 << 8))
#define SQLITE_BUSY_RECOVERY (SQLITE_BUSY | (1 << 8))
#define SQLITE_BUSY_SNAPSHOT (SQLITE_BUSY | (2 << 8))
#define SQLITE_BUSY_TIMEOUT (SQLITE_BUSY | (3 << 8))
#define SQLITE_CANTOPEN_NOTEMPDIR (SQLITE_CANTOPEN | (1 << 8))
#define SQLITE_CANTOPEN_ISDIR (SQLITE_CANTOPEN | (2 << 8))
#define SQLITE_CANTOPEN_FULLPATH (SQLITE_CANTOPEN | (3 << 8))
#define SQLITE_READONLY_RECOVERY (SQLITE_READONLY | (1 << 8))
#define SQLITE_READONLY_CANTLOCK (SQLITE_READONLY | (2 << 8))
#define SQLITE_READONLY_ROLLBACK (SQLITE_READONLY | (3 << 8))
#define SQLITE_READONLY_DBMOVED (SQLITE_READONLY | (4 << 8))
#define SQLITE_ABORT_ROLLBACK (SQLITE_ABORT | (2 << 8))
#define SQLITE_CONSTRAINT_CHECK (SQLITE_CONSTRAINT | (1 << 8))
#define SQLITE_CONSTRAINT_COMMITHOOK (SQLITE_CONSTRAINT | (2 << 8))
#define SQLITE_CONSTRAINT_FOREIGNKEY (SQLITE_CONSTRAINT | (3 << 8))
#define SQLITE_CONSTRAINT_FUNCTION (SQLITE_CONSTRAINT | (4 << 8))
#define SQLITE_CONSTRAINT_NOTNULL (SQLITE_CONSTRAINT | (5 << 8))
#define SQLITE_CONSTRAINT_PRIMARYKEY (SQLITE_CONSTRAINT | (6 << 8))
#define SQLITE_CONSTRAINT_TRIGGER (SQLITE_CONSTRAINT | (7 << 8))
#define SQLITE_CONSTRAINT_UNIQUE (SQLITE_CONSTRAINT | (8 << 8))
#define SQLITE_CONSTRAINT_VTAB (SQLITE_CONSTRAINT | (9 << 8))
#define SQLITE_CONSTRAINT_ROWID (SQLITE_CONSTRAINT | (10 << 8))

// sqlite3_open_v2
#define SQLITE_OPEN_READONLY 0x00000001
#define SQLITE_OPEN_READWRITE 0x00000002
#define SQLITE_OPEN_CREATE 0x00000004
#define SQLITE_OPEN_URI 0x00000040
#define SQLITE_OPEN_MEMORY 0x00000080
#define SQLITE_OPEN_NOMUTEX 0x00008000
#define SQLITE_OPEN_FULLMUTEX 0x00010000
#define SQLITE_OPEN_SHAREDCACHE 0x00020000
#define SQLITE_OPEN_PRIVATECACHE 0x00040000
#define SQLITE_OPEN_WAL 0x00080000
#define SQLITE_OPEN_FILEPROTECTION_COMPLETE 0x00100000  // iOS only; ignored here
#define SQLITE_OPEN_FILEPROTECTION_COMPLETEUNLESSOPEN 0x00200000
#define SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION 0x00300000
#define SQLITE_OPEN_FILEPROTECTION_NONE 0x00400000
#define SQLITE_OPEN_NOFOLLOW 0x01000000

#define SQLITE_INTEGER 1
#define SQLITE_FLOAT 2
#define SQLITE_TEXT 3
#define SQLITE3_TEXT 3
#define SQLITE_BLOB 4
#define SQLITE_NULL 5
#define SQLITE_UTF8 1
#define SQLITE_UTF16LE 2
#define SQLITE_UTF16BE 3
#define SQLITE_UTF16 4
#define SQLITE_ANY 5
#define SQLITE_UTF16_ALIGNED 8
#define SQLITE_DETERMINISTIC 0x000000800
#define SQLITE_DIRECTONLY 0x000080000
#define SQLITE_SUBTYPE 0x000100000
#define SQLITE_INNOCUOUS 0x000200000

#define SQLITE_CONFIG_SINGLETHREAD 1
#define SQLITE_CONFIG_MULTITHREAD 2
#define SQLITE_CONFIG_SERIALIZED 3
#define SQLITE_CONFIG_LOG 16
#define SQLITE_CONFIG_URI 17
#define SQLITE_DBCONFIG_ENABLE_FKEY 1002
#define SQLITE_DBCONFIG_ENABLE_TRIGGER 1003
#define SQLITE_DBCONFIG_ENABLE_FTS3_TOKENIZER 1004
#define SQLITE_DBCONFIG_DEFENSIVE 1010
#define SQLITE_PREPARE_PERSISTENT 0x01
#define SQLITE_PREPARE_NORMALIZE 0x02
#define SQLITE_PREPARE_NO_VTAB 0x04
#define SQLITE_CHECKPOINT_PASSIVE 0
#define SQLITE_CHECKPOINT_FULL 1
#define SQLITE_CHECKPOINT_RESTART 2
#define SQLITE_CHECKPOINT_TRUNCATE 3
#define SQLITE_TRACE_STMT 0x01
#define SQLITE_TRACE_PROFILE 0x02
#define SQLITE_TRACE_ROW 0x04
#define SQLITE_TRACE_CLOSE 0x08
#define SQLITE_TXN_NONE 0
#define SQLITE_TXN_READ 1
#define SQLITE_TXN_WRITE 2
#define SQLITE_LIMIT_LENGTH 0
#define SQLITE_LIMIT_SQL_LENGTH 1
#define SQLITE_LIMIT_COLUMN 2
#define SQLITE_LIMIT_EXPR_DEPTH 3
#define SQLITE_LIMIT_COMPOUND_SELECT 4
#define SQLITE_LIMIT_VDBE_OP 5
#define SQLITE_LIMIT_FUNCTION_ARG 6
#define SQLITE_LIMIT_ATTACHED 7
#define SQLITE_LIMIT_LIKE_PATTERN_LENGTH 8
#define SQLITE_LIMIT_VARIABLE_NUMBER 9
#define SQLITE_LIMIT_TRIGGER_DEPTH 10
#define SQLITE_LIMIT_WORKER_THREADS 11
#define SQLITE_FCNTL_LOCKSTATE 1
#define SQLITE_FCNTL_CHUNK_SIZE 6
#define SQLITE_FCNTL_PERSIST_WAL 10
#define SQLITE_FCNTL_POWERSAFE_OVERWRITE 13
#define SQLITE_FCNTL_DATA_VERSION 35
#define SQLITE_MUTEX_FAST 0
#define SQLITE_MUTEX_RECURSIVE 1

// Authorizer: actions, also the operations of sqlite3_update_hook
#define SQLITE_DENY 1
#define SQLITE_IGNORE 2
#define SQLITE_CREATE_INDEX 1
#define SQLITE_CREATE_TABLE 2
#define SQLITE_CREATE_TEMP_INDEX 3
#define SQLITE_CREATE_TEMP_TABLE 4
#define SQLITE_CREATE_TEMP_TRIGGER 5
#define SQLITE_CREATE_TEMP_VIEW 6
#define SQLITE_CREATE_TRIGGER 7
#define SQLITE_CREATE_VIEW 8
#define SQLITE_DELETE 9
#define SQLITE_DROP_INDEX 10
#define SQLITE_DROP_TABLE 11
#define SQLITE_DROP_TEMP_INDEX 12
#define SQLITE_DROP_TEMP_TABLE 13
#define SQLITE_DROP_TEMP_TRIGGER 14
#define SQLITE_DROP_TEMP_VIEW 15
#define SQLITE_DROP_TRIGGER 16
#define SQLITE_DROP_VIEW 17
#define SQLITE_INSERT 18
#define SQLITE_PRAGMA 19
#define SQLITE_READ 20
#define SQLITE_SELECT 21
#define SQLITE_TRANSACTION 22
#define SQLITE_UPDATE 23
#define SQLITE_ATTACH 24
#define SQLITE_DETACH 25
#define SQLITE_ALTER_TABLE 26
#define SQLITE_REINDEX 27
#define SQLITE_ANALYZE 28
#define SQLITE_CREATE_VTABLE 29
#define SQLITE_DROP_VTABLE 30
#define SQLITE_FUNCTION 31
#define SQLITE_SAVEPOINT 32
#define SQLITE_RECURSIVE 33

// The library
SQLITE_API extern const char sqlite3_version[];
SQLITE_API const char *sqlite3_libversion(void);
SQLITE_API const char *sqlite3_sourceid(void);
SQLITE_API int sqlite3_libversion_number(void);
SQLITE_API int sqlite3_compileoption_used(const char *name);
SQLITE_API const char *sqlite3_compileoption_get(int n);
SQLITE_API int sqlite3_threadsafe(void);
SQLITE_API int sqlite3_initialize(void);
SQLITE_API int sqlite3_shutdown(void);
SQLITE_API int sqlite3_config(int option, ...);
SQLITE_API void sqlite3_log(int code, const char *format, ...);
SQLITE_API void *sqlite3_malloc(int size);
SQLITE_API void *sqlite3_malloc64(sqlite3_uint64 size);
SQLITE_API void *sqlite3_realloc(void *memory, int size);
SQLITE_API void *sqlite3_realloc64(void *memory, sqlite3_uint64 size);
SQLITE_API void sqlite3_free(void *memory);
SQLITE_API sqlite3_uint64 sqlite3_msize(void *memory);
SQLITE_API sqlite3_int64 sqlite3_memory_used(void);
SQLITE_API sqlite3_int64 sqlite3_memory_highwater(int reset);
SQLITE_API int sqlite3_release_memory(int bytes);
SQLITE_API sqlite3_int64 sqlite3_soft_heap_limit64(sqlite3_int64 bytes);
SQLITE_API void sqlite3_randomness(int count, void *bytes);
SQLITE_API int sqlite3_sleep(int milliseconds);
SQLITE_API int sqlite3_complete(const char *sql);
SQLITE_API int sqlite3_complete16(const void *sql);
SQLITE_API int sqlite3_stricmp(const char *a, const char *b);
SQLITE_API int sqlite3_strnicmp(const char *a, const char *b, int count);
SQLITE_API int sqlite3_strglob(const char *glob, const char *text);
SQLITE_API int sqlite3_strlike(const char *like, const char *text, unsigned int escape);
SQLITE_API char *sqlite3_mprintf(const char *format, ...);
SQLITE_API char *sqlite3_vmprintf(const char *format, va_list args);
SQLITE_API char *sqlite3_snprintf(int size, char *to, const char *format, ...);
SQLITE_API char *sqlite3_vsnprintf(int size, char *to, const char *format, va_list args);
SQLITE_API sqlite3_str *sqlite3_str_new(sqlite3 *db);
SQLITE_API char *sqlite3_str_finish(sqlite3_str *s);
SQLITE_API void sqlite3_str_appendf(sqlite3_str *s, const char *format, ...);
SQLITE_API void sqlite3_str_append(sqlite3_str *s, const char *text, int count);
SQLITE_API void sqlite3_str_appendall(sqlite3_str *s, const char *text);
SQLITE_API void sqlite3_str_appendchar(sqlite3_str *s, int count, char c);
SQLITE_API void sqlite3_str_reset(sqlite3_str *s);
SQLITE_API int sqlite3_str_errcode(sqlite3_str *s);
SQLITE_API int sqlite3_str_length(sqlite3_str *s);
SQLITE_API char *sqlite3_str_value(sqlite3_str *s);
SQLITE_API sqlite3_mutex *sqlite3_mutex_alloc(int kind);
SQLITE_API void sqlite3_mutex_free(sqlite3_mutex *mutex);
SQLITE_API void sqlite3_mutex_enter(sqlite3_mutex *mutex);
SQLITE_API int sqlite3_mutex_try(sqlite3_mutex *mutex);
SQLITE_API void sqlite3_mutex_leave(sqlite3_mutex *mutex);
SQLITE_API sqlite3_vfs *sqlite3_vfs_find(const char *name);
SQLITE_API int sqlite3_enable_shared_cache(int on);
SQLITE_API int sqlite3_auto_extension(void (*entry)(void));
SQLITE_API int sqlite3_cancel_auto_extension(void (*entry)(void));
SQLITE_API void sqlite3_reset_auto_extension(void);

// Connections
SQLITE_API int sqlite3_open(const char *path, sqlite3 **db);
SQLITE_API int sqlite3_open16(const void *path, sqlite3 **db);
SQLITE_API int sqlite3_open_v2(const char *path, sqlite3 **db, int flags, const char *vfs);
SQLITE_API int sqlite3_close(sqlite3 *db);
SQLITE_API int sqlite3_close_v2(sqlite3 *db);
SQLITE_API int sqlite3_exec(sqlite3 *db, const char *sql, int (*row)(void *, int, char **, char **), void *context, char **error);
SQLITE_API int sqlite3_get_table(sqlite3 *db, const char *sql, char ***result, int *rows, int *columns, char **error);
SQLITE_API void sqlite3_free_table(char **result);
SQLITE_API int sqlite3_errcode(sqlite3 *db);
SQLITE_API int sqlite3_extended_errcode(sqlite3 *db);
SQLITE_API int sqlite3_extended_result_codes(sqlite3 *db, int on);
SQLITE_API const char *sqlite3_errmsg(sqlite3 *db);
SQLITE_API const void *sqlite3_errmsg16(sqlite3 *db);
SQLITE_API const char *sqlite3_errstr(int code);
SQLITE_API int sqlite3_error_offset(sqlite3 *db);
SQLITE_API int sqlite3_system_errno(sqlite3 *db);
SQLITE_API int sqlite3_db_config(sqlite3 *db, int option, ...);
SQLITE_API sqlite3_int64 sqlite3_last_insert_rowid(sqlite3 *db);
SQLITE_API void sqlite3_set_last_insert_rowid(sqlite3 *db, sqlite3_int64 row);
SQLITE_API int sqlite3_changes(sqlite3 *db);
SQLITE_API sqlite3_int64 sqlite3_changes64(sqlite3 *db);
SQLITE_API int sqlite3_total_changes(sqlite3 *db);
SQLITE_API sqlite3_int64 sqlite3_total_changes64(sqlite3 *db);
SQLITE_API void sqlite3_interrupt(sqlite3 *db);
SQLITE_API int sqlite3_busy_handler(sqlite3 *db, int (*handler)(void *, int), void *context);
SQLITE_API int sqlite3_busy_timeout(sqlite3 *db, int milliseconds);
SQLITE_API int sqlite3_limit(sqlite3 *db, int what, int value);
SQLITE_API int sqlite3_get_autocommit(sqlite3 *db);
SQLITE_API int sqlite3_txn_state(sqlite3 *db, const char *schema);
SQLITE_API const char *sqlite3_db_filename(sqlite3 *db, const char *schema);
SQLITE_API int sqlite3_db_readonly(sqlite3 *db, const char *schema);
SQLITE_API int sqlite3_db_release_memory(sqlite3 *db);
SQLITE_API int sqlite3_db_cacheflush(sqlite3 *db);
SQLITE_API int sqlite3_db_status(sqlite3 *db, int what, int *current, int *high, int reset);
SQLITE_API sqlite3_mutex *sqlite3_db_mutex(sqlite3 *db);
SQLITE_API int sqlite3_file_control(sqlite3 *db, const char *schema, int what, void *argument);
SQLITE_API int sqlite3_table_column_metadata(sqlite3 *db, const char *schema, const char *table, const char *column, char const **type,
                                             char const **collation, int *notNull, int *primaryKey, int *autoincrement);
SQLITE_API int sqlite3_wal_autocheckpoint(sqlite3 *db, int pages);
SQLITE_API int sqlite3_wal_checkpoint(sqlite3 *db, const char *schema);
SQLITE_API int sqlite3_wal_checkpoint_v2(sqlite3 *db, const char *schema, int mode, int *logFrames, int *checkpointed);
SQLITE_API unsigned char *sqlite3_serialize(sqlite3 *db, const char *schema, sqlite3_int64 *size, unsigned int flags);
SQLITE_API int sqlite3_deserialize(sqlite3 *db, const char *schema, unsigned char *data, sqlite3_int64 size, sqlite3_int64 room, unsigned flags);
SQLITE_API const char *sqlite3_uri_parameter(sqlite3_filename file, const char *name);

// Hooks
SQLITE_API int sqlite3_set_authorizer(sqlite3 *db, int (*allow)(void *, int, const char *, const char *, const char *, const char *), void *context);
SQLITE_API int sqlite3_trace_v2(sqlite3 *db, unsigned mask, int (*trace)(unsigned, void *, void *, void *), void *context);
SQLITE_API void *sqlite3_trace(sqlite3 *db, void (*trace)(void *, const char *), void *context);
SQLITE_API void *sqlite3_profile(sqlite3 *db, void (*profile)(void *, const char *, sqlite3_uint64), void *context);
SQLITE_API void sqlite3_progress_handler(sqlite3 *db, int operations, int (*stop)(void *), void *context);
SQLITE_API void *sqlite3_commit_hook(sqlite3 *db, int (*hook)(void *), void *context);
SQLITE_API void *sqlite3_rollback_hook(sqlite3 *db, void (*hook)(void *), void *context);
SQLITE_API void *sqlite3_update_hook(sqlite3 *db, void (*hook)(void *, int, char const *, char const *, sqlite3_int64), void *context);
SQLITE_API void *sqlite3_wal_hook(sqlite3 *db, int (*hook)(void *, sqlite3 *, const char *, int), void *context);
SQLITE_API int sqlite3_unlock_notify(sqlite3 *db, void (*notify)(void **contexts, int count), void *context);

// Statements
SQLITE_API int sqlite3_prepare(sqlite3 *db, const char *sql, int bytes, sqlite3_stmt **statement, const char **rest);
SQLITE_API int sqlite3_prepare_v2(sqlite3 *db, const char *sql, int bytes, sqlite3_stmt **statement, const char **rest);
SQLITE_API int sqlite3_prepare_v3(sqlite3 *db, const char *sql, int bytes, unsigned int flags, sqlite3_stmt **statement, const char **rest);
SQLITE_API int sqlite3_prepare16(sqlite3 *db, const void *sql, int bytes, sqlite3_stmt **statement, const void **rest);
SQLITE_API int sqlite3_prepare16_v2(sqlite3 *db, const void *sql, int bytes, sqlite3_stmt **statement, const void **rest);
SQLITE_API int sqlite3_prepare16_v3(sqlite3 *db, const void *sql, int bytes, unsigned int flags, sqlite3_stmt **statement, const void **rest);
SQLITE_API int sqlite3_step(sqlite3_stmt *statement);
SQLITE_API int sqlite3_reset(sqlite3_stmt *statement);
SQLITE_API int sqlite3_finalize(sqlite3_stmt *statement);
SQLITE_API const char *sqlite3_sql(sqlite3_stmt *statement);
SQLITE_API char *sqlite3_expanded_sql(sqlite3_stmt *statement);
SQLITE_API int sqlite3_stmt_readonly(sqlite3_stmt *statement);
SQLITE_API int sqlite3_stmt_busy(sqlite3_stmt *statement);
SQLITE_API int sqlite3_stmt_isexplain(sqlite3_stmt *statement);
SQLITE_API int sqlite3_stmt_status(sqlite3_stmt *statement, int what, int reset);
SQLITE_API sqlite3 *sqlite3_db_handle(sqlite3_stmt *statement);
SQLITE_API sqlite3_stmt *sqlite3_next_stmt(sqlite3 *db, sqlite3_stmt *after);
SQLITE_API int sqlite3_bind_blob(sqlite3_stmt *statement, int index, const void *bytes, int count, void (*destroy)(void *));
SQLITE_API int sqlite3_bind_blob64(sqlite3_stmt *statement, int index, const void *bytes, sqlite3_uint64 count, void (*destroy)(void *));
SQLITE_API int sqlite3_bind_double(sqlite3_stmt *statement, int index, double value);
SQLITE_API int sqlite3_bind_int(sqlite3_stmt *statement, int index, int value);
SQLITE_API int sqlite3_bind_int64(sqlite3_stmt *statement, int index, sqlite3_int64 value);
SQLITE_API int sqlite3_bind_null(sqlite3_stmt *statement, int index);
SQLITE_API int sqlite3_bind_text(sqlite3_stmt *statement, int index, const char *text, int bytes, void (*destroy)(void *));
SQLITE_API int sqlite3_bind_text16(sqlite3_stmt *statement, int index, const void *text, int bytes, void (*destroy)(void *));
SQLITE_API int sqlite3_bind_text64(sqlite3_stmt *statement, int index, const char *text, sqlite3_uint64 bytes, void (*destroy)(void *),
                                   unsigned char encoding);
SQLITE_API int sqlite3_bind_value(sqlite3_stmt *statement, int index, const sqlite3_value *value);
SQLITE_API int sqlite3_bind_pointer(sqlite3_stmt *statement, int index, void *pointer, const char *type, void (*destroy)(void *));
SQLITE_API int sqlite3_bind_zeroblob(sqlite3_stmt *statement, int index, int count);
SQLITE_API int sqlite3_bind_zeroblob64(sqlite3_stmt *statement, int index, sqlite3_uint64 count);
SQLITE_API int sqlite3_bind_parameter_count(sqlite3_stmt *statement);
SQLITE_API const char *sqlite3_bind_parameter_name(sqlite3_stmt *statement, int index);
SQLITE_API int sqlite3_bind_parameter_index(sqlite3_stmt *statement, const char *name);
SQLITE_API int sqlite3_clear_bindings(sqlite3_stmt *statement);
SQLITE_API int sqlite3_column_count(sqlite3_stmt *statement);
SQLITE_API int sqlite3_data_count(sqlite3_stmt *statement);
SQLITE_API const char *sqlite3_column_name(sqlite3_stmt *statement, int column);
SQLITE_API const void *sqlite3_column_name16(sqlite3_stmt *statement, int column);
SQLITE_API const char *sqlite3_column_database_name(sqlite3_stmt *statement, int column);
SQLITE_API const char *sqlite3_column_table_name(sqlite3_stmt *statement, int column);
SQLITE_API const char *sqlite3_column_origin_name(sqlite3_stmt *statement, int column);
SQLITE_API const char *sqlite3_column_decltype(sqlite3_stmt *statement, int column);
SQLITE_API const void *sqlite3_column_blob(sqlite3_stmt *statement, int column);
SQLITE_API double sqlite3_column_double(sqlite3_stmt *statement, int column);
SQLITE_API int sqlite3_column_int(sqlite3_stmt *statement, int column);
SQLITE_API sqlite3_int64 sqlite3_column_int64(sqlite3_stmt *statement, int column);
SQLITE_API const unsigned char *sqlite3_column_text(sqlite3_stmt *statement, int column);
SQLITE_API const void *sqlite3_column_text16(sqlite3_stmt *statement, int column);
SQLITE_API sqlite3_value *sqlite3_column_value(sqlite3_stmt *statement, int column);
SQLITE_API int sqlite3_column_bytes(sqlite3_stmt *statement, int column);
SQLITE_API int sqlite3_column_bytes16(sqlite3_stmt *statement, int column);
SQLITE_API int sqlite3_column_type(sqlite3_stmt *statement, int column);

// Functions and collations of the app's own
SQLITE_API int sqlite3_create_function(sqlite3 *db, const char *name, int arguments, int flags, void *context,
                                       void (*call)(sqlite3_context *, int, sqlite3_value **),
                                       void (*step)(sqlite3_context *, int, sqlite3_value **), void (*final)(sqlite3_context *));
SQLITE_API int sqlite3_create_function16(sqlite3 *db, const void *name, int arguments, int flags, void *context,
                                         void (*call)(sqlite3_context *, int, sqlite3_value **),
                                         void (*step)(sqlite3_context *, int, sqlite3_value **), void (*final)(sqlite3_context *));
SQLITE_API int sqlite3_create_function_v2(sqlite3 *db, const char *name, int arguments, int flags, void *context,
                                          void (*call)(sqlite3_context *, int, sqlite3_value **),
                                          void (*step)(sqlite3_context *, int, sqlite3_value **), void (*final)(sqlite3_context *),
                                          void (*destroy)(void *));
SQLITE_API int sqlite3_create_window_function(sqlite3 *db, const char *name, int arguments, int flags, void *context,
                                              void (*step)(sqlite3_context *, int, sqlite3_value **), void (*final)(sqlite3_context *),
                                              void (*value)(sqlite3_context *), void (*inverse)(sqlite3_context *, int, sqlite3_value **),
                                              void (*destroy)(void *));
SQLITE_API int sqlite3_create_collation(sqlite3 *db, const char *name, int encoding, void *context,
                                        int (*compare)(void *, int, const void *, int, const void *));
SQLITE_API int sqlite3_create_collation_v2(sqlite3 *db, const char *name, int encoding, void *context,
                                           int (*compare)(void *, int, const void *, int, const void *), void (*destroy)(void *));
SQLITE_API int sqlite3_collation_needed(sqlite3 *db, void *context, void (*needed)(void *, sqlite3 *, int encoding, const char *));
SQLITE_API const void *sqlite3_value_blob(sqlite3_value *value);
SQLITE_API double sqlite3_value_double(sqlite3_value *value);
SQLITE_API int sqlite3_value_int(sqlite3_value *value);
SQLITE_API sqlite3_int64 sqlite3_value_int64(sqlite3_value *value);
SQLITE_API void *sqlite3_value_pointer(sqlite3_value *value, const char *type);
SQLITE_API const unsigned char *sqlite3_value_text(sqlite3_value *value);
SQLITE_API const void *sqlite3_value_text16(sqlite3_value *value);
SQLITE_API int sqlite3_value_bytes(sqlite3_value *value);
SQLITE_API int sqlite3_value_bytes16(sqlite3_value *value);
SQLITE_API int sqlite3_value_type(sqlite3_value *value);
SQLITE_API int sqlite3_value_numeric_type(sqlite3_value *value);
SQLITE_API unsigned int sqlite3_value_subtype(sqlite3_value *value);
SQLITE_API sqlite3_value *sqlite3_value_dup(const sqlite3_value *value);
SQLITE_API void sqlite3_value_free(sqlite3_value *value);
SQLITE_API void *sqlite3_aggregate_context(sqlite3_context *context, int bytes);
SQLITE_API void *sqlite3_user_data(sqlite3_context *context);
SQLITE_API sqlite3 *sqlite3_context_db_handle(sqlite3_context *context);
SQLITE_API void *sqlite3_get_auxdata(sqlite3_context *context, int argument);
SQLITE_API void sqlite3_set_auxdata(sqlite3_context *context, int argument, void *data, void (*destroy)(void *));
SQLITE_API void sqlite3_result_blob(sqlite3_context *context, const void *bytes, int count, void (*destroy)(void *));
SQLITE_API void sqlite3_result_blob64(sqlite3_context *context, const void *bytes, sqlite3_uint64 count, void (*destroy)(void *));
SQLITE_API void sqlite3_result_double(sqlite3_context *context, double value);
SQLITE_API void sqlite3_result_error(sqlite3_context *context, const char *message, int bytes);
SQLITE_API void sqlite3_result_error16(sqlite3_context *context, const void *message, int bytes);
SQLITE_API void sqlite3_result_error_code(sqlite3_context *context, int code);
SQLITE_API void sqlite3_result_error_nomem(sqlite3_context *context);
SQLITE_API void sqlite3_result_error_toobig(sqlite3_context *context);
SQLITE_API void sqlite3_result_int(sqlite3_context *context, int value);
SQLITE_API void sqlite3_result_int64(sqlite3_context *context, sqlite3_int64 value);
SQLITE_API void sqlite3_result_null(sqlite3_context *context);
SQLITE_API void sqlite3_result_text(sqlite3_context *context, const char *text, int bytes, void (*destroy)(void *));
SQLITE_API void sqlite3_result_text16(sqlite3_context *context, const void *text, int bytes, void (*destroy)(void *));
SQLITE_API void sqlite3_result_value(sqlite3_context *context, sqlite3_value *value);
SQLITE_API void sqlite3_result_pointer(sqlite3_context *context, void *pointer, const char *type, void (*destroy)(void *));
SQLITE_API void sqlite3_result_zeroblob(sqlite3_context *context, int count);
SQLITE_API void sqlite3_result_subtype(sqlite3_context *context, unsigned int subtype);
SQLITE_API int sqlite3_create_module_v2(sqlite3 *db, const char *name, const sqlite3_module *module, void *context, void (*destroy)(void *));

// Blobs in pieces, and copies of a database in use
SQLITE_API int sqlite3_blob_open(sqlite3 *db, const char *schema, const char *table, const char *column, sqlite3_int64 row, int writable,
                                 sqlite3_blob **blob);
SQLITE_API int sqlite3_blob_reopen(sqlite3_blob *blob, sqlite3_int64 row);
SQLITE_API int sqlite3_blob_close(sqlite3_blob *blob);
SQLITE_API int sqlite3_blob_bytes(sqlite3_blob *blob);
SQLITE_API int sqlite3_blob_read(sqlite3_blob *blob, void *to, int count, int offset);
SQLITE_API int sqlite3_blob_write(sqlite3_blob *blob, const void *from, int count, int offset);
SQLITE_API sqlite3_backup *sqlite3_backup_init(sqlite3 *to, const char *toSchema, sqlite3 *from, const char *fromSchema);
SQLITE_API int sqlite3_backup_step(sqlite3_backup *backup, int pages);
SQLITE_API int sqlite3_backup_finish(sqlite3_backup *backup);
SQLITE_API int sqlite3_backup_remaining(sqlite3_backup *backup);
SQLITE_API int sqlite3_backup_pagecount(sqlite3_backup *backup);
// File systems and virtual tables, whose functions the library calls
typedef struct sqlite3_file sqlite3_file;
typedef void (*sqlite3_syscall_ptr)(void);
typedef struct sqlite3_io_methods sqlite3_io_methods;
typedef struct sqlite3_vtab sqlite3_vtab;
typedef struct sqlite3_index_info sqlite3_index_info;
typedef struct sqlite3_vtab_cursor sqlite3_vtab_cursor;
struct sqlite3_file {
  const struct sqlite3_io_methods *pMethods;
};
struct sqlite3_io_methods {
  int iVersion;
  int (*xClose)(sqlite3_file*);
  int (*xRead)(sqlite3_file*, void*, int iAmt, sqlite3_int64 iOfst);
  int (*xWrite)(sqlite3_file*, const void*, int iAmt, sqlite3_int64 iOfst);
  int (*xTruncate)(sqlite3_file*, sqlite3_int64 size);
  int (*xSync)(sqlite3_file*, int flags);
  int (*xFileSize)(sqlite3_file*, sqlite3_int64 *pSize);
  int (*xLock)(sqlite3_file*, int);
  int (*xUnlock)(sqlite3_file*, int);
  int (*xCheckReservedLock)(sqlite3_file*, int *pResOut);
  int (*xFileControl)(sqlite3_file*, int op, void *pArg);
  int (*xSectorSize)(sqlite3_file*);
  int (*xDeviceCharacteristics)(sqlite3_file*);
  int (*xShmMap)(sqlite3_file*, int iPg, int pgsz, int, void volatile**);
  int (*xShmLock)(sqlite3_file*, int offset, int n, int flags);
  void (*xShmBarrier)(sqlite3_file*);
  int (*xShmUnmap)(sqlite3_file*, int deleteFlag);
  int (*xFetch)(sqlite3_file*, sqlite3_int64 iOfst, int iAmt, void **pp);
  int (*xUnfetch)(sqlite3_file*, sqlite3_int64 iOfst, void *p);
};
struct sqlite3_vfs {
  int iVersion;
  int szOsFile;
  int mxPathname;
  sqlite3_vfs *pNext;
  const char *zName;
  void *pAppData;
  int (*xOpen)(sqlite3_vfs*, sqlite3_filename zName, sqlite3_file*,
               int flags, int *pOutFlags);
  int (*xDelete)(sqlite3_vfs*, const char *zName, int syncDir);
  int (*xAccess)(sqlite3_vfs*, const char *zName, int flags, int *pResOut);
  int (*xFullPathname)(sqlite3_vfs*, const char *zName, int nOut, char *zOut);
  void *(*xDlOpen)(sqlite3_vfs*, const char *zFilename);
  void (*xDlError)(sqlite3_vfs*, int nByte, char *zErrMsg);
  void (*(*xDlSym)(sqlite3_vfs*,void*, const char *zSymbol))(void);
  void (*xDlClose)(sqlite3_vfs*, void*);
  int (*xRandomness)(sqlite3_vfs*, int nByte, char *zOut);
  int (*xSleep)(sqlite3_vfs*, int microseconds);
  int (*xCurrentTime)(sqlite3_vfs*, double*);
  int (*xGetLastError)(sqlite3_vfs*, int, char *);
  int (*xCurrentTimeInt64)(sqlite3_vfs*, sqlite3_int64*);
  int (*xSetSystemCall)(sqlite3_vfs*, const char *zName, sqlite3_syscall_ptr);
  sqlite3_syscall_ptr (*xGetSystemCall)(sqlite3_vfs*, const char *zName);
  const char *(*xNextSystemCall)(sqlite3_vfs*, const char *zName);
};
struct sqlite3_module {
  int iVersion;
  int (*xCreate)(sqlite3*, void *pAux,
               int argc, const char *const*argv,
               sqlite3_vtab **ppVTab, char**);
  int (*xConnect)(sqlite3*, void *pAux,
               int argc, const char *const*argv,
               sqlite3_vtab **ppVTab, char**);
  int (*xBestIndex)(sqlite3_vtab *pVTab, sqlite3_index_info*);
  int (*xDisconnect)(sqlite3_vtab *pVTab);
  int (*xDestroy)(sqlite3_vtab *pVTab);
  int (*xOpen)(sqlite3_vtab *pVTab, sqlite3_vtab_cursor **ppCursor);
  int (*xClose)(sqlite3_vtab_cursor*);
  int (*xFilter)(sqlite3_vtab_cursor*, int idxNum, const char *idxStr,
                int argc, sqlite3_value **argv);
  int (*xNext)(sqlite3_vtab_cursor*);
  int (*xEof)(sqlite3_vtab_cursor*);
  int (*xColumn)(sqlite3_vtab_cursor*, sqlite3_context*, int);
  int (*xRowid)(sqlite3_vtab_cursor*, sqlite3_int64 *pRowid);
  int (*xUpdate)(sqlite3_vtab *, int, sqlite3_value **, sqlite3_int64 *);
  int (*xBegin)(sqlite3_vtab *pVTab);
  int (*xSync)(sqlite3_vtab *pVTab);
  int (*xCommit)(sqlite3_vtab *pVTab);
  int (*xRollback)(sqlite3_vtab *pVTab);
  int (*xFindFunction)(sqlite3_vtab *pVtab, int nArg, const char *zName,
                       void (**pxFunc)(sqlite3_context*,int,sqlite3_value**),
                       void **ppArg);
  int (*xRename)(sqlite3_vtab *pVtab, const char *zNew);
  int (*xSavepoint)(sqlite3_vtab *pVTab, int);
  int (*xRelease)(sqlite3_vtab *pVTab, int);
  int (*xRollbackTo)(sqlite3_vtab *pVTab, int);
  int (*xShadowName)(const char*);
  int (*xIntegrity)(sqlite3_vtab *pVTab, const char *zSchema,
                    const char *zTabName, int mFlags, char **pzErr);
};
struct sqlite3_index_info {
  int nConstraint;
  struct sqlite3_index_constraint {
     int iColumn;
     unsigned char op;
     unsigned char usable;
     int iTermOffset;
  } *aConstraint;
  int nOrderBy;
  struct sqlite3_index_orderby {
     int iColumn;
     unsigned char desc;
  } *aOrderBy;
  struct sqlite3_index_constraint_usage {
    int argvIndex;
    unsigned char omit;
  } *aConstraintUsage;
  int idxNum;
  char *idxStr;
  int needToFreeIdxStr;
  int orderByConsumed;
  double estimatedCost;
  sqlite3_int64 estimatedRows;
  int idxFlags;
  sqlite3_uint64 colUsed;
};
struct sqlite3_vtab {
  const sqlite3_module *pModule;
  int nRef;
  char *zErrMsg;
};
struct sqlite3_vtab_cursor {
  sqlite3_vtab *pVtab;
};
SQLITE_API int sqlite3_vfs_register(sqlite3_vfs*, int makeDflt);
SQLITE_API int sqlite3_vfs_unregister(sqlite3_vfs*);
SQLITE_API int sqlite3_create_module( sqlite3 *db, const char *zName, const sqlite3_module *p, void *pClientData );
SQLITE_API int sqlite3_drop_modules( sqlite3 *db, const char **azKeep );
SQLITE_API int sqlite3_declare_vtab(sqlite3*, const char *zSQL);
SQLITE_API int sqlite3_overload_function(sqlite3*, const char *zFuncName, int nArg);
SQLITE_API int sqlite3_vtab_config(sqlite3*, int op, ...);
SQLITE_API int sqlite3_vtab_on_conflict(sqlite3 *);
SQLITE_API int sqlite3_vtab_nochange(sqlite3_context*);
SQLITE_API const char *sqlite3_vtab_collation(sqlite3_index_info*,int);
SQLITE_API int sqlite3_vtab_distinct(sqlite3_index_info*);
SQLITE_API int sqlite3_uri_boolean(sqlite3_filename z, const char *zParam, int bDefault);
SQLITE_API sqlite3_int64 sqlite3_uri_int64(sqlite3_filename, const char*, sqlite3_int64);
SQLITE_API const char *sqlite3_uri_key(sqlite3_filename z, int N);
SQLITE_API int sqlite3_keyword_count(void);
SQLITE_API int sqlite3_keyword_name(int,const char**,int*);
SQLITE_API int sqlite3_keyword_check(const char*,int);
SQLITE_API int sqlite3_status(int op, int *pCurrent, int *pHighwater, int resetFlag);
SQLITE_API int sqlite3_status64( int op, sqlite3_int64 *pCurrent, sqlite3_int64 *pHighwater, int resetFlag );
SQLITE_API int sqlite3_value_frombind(sqlite3_value*);
SQLITE_API int sqlite3_value_nochange(sqlite3_value*);
SQLITE_API int sqlite3_value_encoding(sqlite3_value*);
SQLITE_API void sqlite3_result_text64(sqlite3_context*, const char*,sqlite3_uint64, void(*)(void*), unsigned char encoding);
SQLITE_API int sqlite3_result_zeroblob64(sqlite3_context*, sqlite3_uint64 n);
SQLITE_API int sqlite3_collation_needed16( sqlite3*, void*, void(*)(void*,sqlite3*,int eTextRep,const void*) );
SQLITE_API int sqlite3_create_collation16( sqlite3*, const void *zName, int eTextRep, void *pArg, int(*xCompare)(void*,int,const void*,int,const void*) );
SQLITE_API const void *sqlite3_column_decltype16(sqlite3_stmt*,int);
SQLITE_API const char *sqlite3_filename_database(sqlite3_filename);
SQLITE_API const char *sqlite3_filename_journal(sqlite3_filename);
SQLITE_API const char *sqlite3_filename_wal(sqlite3_filename);
SQLITE_API sqlite3_int64 sqlite3_hard_heap_limit64(sqlite3_int64 N);
SQLITE_API void sqlite3_str_vappendf(sqlite3_str*, const char *zFormat, va_list);
#define SQLITE_IOCAP_ATOMIC 0x00000001
#define SQLITE_IOCAP_ATOMIC512 0x00000002
#define SQLITE_IOCAP_ATOMIC1K 0x00000004
#define SQLITE_IOCAP_ATOMIC2K 0x00000008
#define SQLITE_IOCAP_ATOMIC4K 0x00000010
#define SQLITE_IOCAP_ATOMIC8K 0x00000020
#define SQLITE_IOCAP_ATOMIC16K 0x00000040
#define SQLITE_IOCAP_ATOMIC32K 0x00000080
#define SQLITE_IOCAP_ATOMIC64K 0x00000100
#define SQLITE_IOCAP_SAFE_APPEND 0x00000200
#define SQLITE_IOCAP_SEQUENTIAL 0x00000400
#define SQLITE_IOCAP_UNDELETABLE_WHEN_OPEN 0x00000800
#define SQLITE_IOCAP_POWERSAFE_OVERWRITE 0x00001000
#define SQLITE_IOCAP_IMMUTABLE 0x00002000
#define SQLITE_IOCAP_BATCH_ATOMIC 0x00004000
#define SQLITE_LOCK_NONE 0
#define SQLITE_LOCK_SHARED 1
#define SQLITE_LOCK_RESERVED 2
#define SQLITE_LOCK_PENDING 3
#define SQLITE_LOCK_EXCLUSIVE 4
#define SQLITE_SYNC_NORMAL 0x00002
#define SQLITE_SYNC_FULL 0x00003
#define SQLITE_SYNC_DATAONLY 0x00010
#define SQLITE_FCNTL_GET_LOCKPROXYFILE 2
#define SQLITE_FCNTL_SET_LOCKPROXYFILE 3
#define SQLITE_FCNTL_LAST_ERRNO 4
#define SQLITE_FCNTL_SIZE_HINT 5
#define SQLITE_FCNTL_FILE_POINTER 7
#define SQLITE_FCNTL_SYNC_OMITTED 8
#define SQLITE_FCNTL_WIN32_AV_RETRY 9
#define SQLITE_FCNTL_OVERWRITE 11
#define SQLITE_FCNTL_VFSNAME 12
#define SQLITE_FCNTL_PRAGMA 14
#define SQLITE_FCNTL_BUSYHANDLER 15
#define SQLITE_FCNTL_TEMPFILENAME 16
#define SQLITE_FCNTL_MMAP_SIZE 18
#define SQLITE_FCNTL_TRACE 19
#define SQLITE_FCNTL_HAS_MOVED 20
#define SQLITE_FCNTL_SYNC 21
#define SQLITE_FCNTL_COMMIT_PHASETWO 22
#define SQLITE_FCNTL_WIN32_SET_HANDLE 23
#define SQLITE_FCNTL_WAL_BLOCK 24
#define SQLITE_FCNTL_ZIPVFS 25
#define SQLITE_FCNTL_RBU 26
#define SQLITE_FCNTL_VFS_POINTER 27
#define SQLITE_FCNTL_JOURNAL_POINTER 28
#define SQLITE_FCNTL_WIN32_GET_HANDLE 29
#define SQLITE_FCNTL_PDB 30
#define SQLITE_FCNTL_BEGIN_ATOMIC_WRITE 31
#define SQLITE_FCNTL_COMMIT_ATOMIC_WRITE 32
#define SQLITE_FCNTL_ROLLBACK_ATOMIC_WRITE 33
#define SQLITE_FCNTL_LOCK_TIMEOUT 34
#define SQLITE_FCNTL_SIZE_LIMIT 36
#define SQLITE_FCNTL_CKPT_DONE 37
#define SQLITE_FCNTL_RESERVE_BYTES 38
#define SQLITE_FCNTL_CKPT_START 39
#define SQLITE_FCNTL_EXTERNAL_READER 40
#define SQLITE_FCNTL_CKSM_FILE 41
#define SQLITE_FCNTL_RESET_CACHE 42
#define SQLITE_ACCESS_EXISTS 0
#define SQLITE_ACCESS_READWRITE 1
#define SQLITE_ACCESS_READ 2
#define SQLITE_SHM_UNLOCK 1
#define SQLITE_SHM_LOCK 2
#define SQLITE_SHM_SHARED 4
#define SQLITE_SHM_EXCLUSIVE 8
#define SQLITE_SHM_NLOCK 8
#define SQLITE_INDEX_SCAN_UNIQUE 1
#define SQLITE_INDEX_CONSTRAINT_EQ 2
#define SQLITE_INDEX_CONSTRAINT_GT 4
#define SQLITE_INDEX_CONSTRAINT_LE 8
#define SQLITE_INDEX_CONSTRAINT_LT 16
#define SQLITE_INDEX_CONSTRAINT_GE 32
#define SQLITE_INDEX_CONSTRAINT_MATCH 64
#define SQLITE_INDEX_CONSTRAINT_LIKE 65
#define SQLITE_INDEX_CONSTRAINT_GLOB 66
#define SQLITE_INDEX_CONSTRAINT_REGEXP 67
#define SQLITE_INDEX_CONSTRAINT_NE 68
#define SQLITE_INDEX_CONSTRAINT_ISNOT 69
#define SQLITE_INDEX_CONSTRAINT_ISNOTNULL 70
#define SQLITE_INDEX_CONSTRAINT_ISNULL 71
#define SQLITE_INDEX_CONSTRAINT_IS 72
#define SQLITE_INDEX_CONSTRAINT_LIMIT 73
#define SQLITE_INDEX_CONSTRAINT_OFFSET 74
#define SQLITE_INDEX_CONSTRAINT_FUNCTION 150
#define SQLITE_STATUS_MEMORY_USED 0
#define SQLITE_STATUS_PAGECACHE_USED 1
#define SQLITE_STATUS_PAGECACHE_OVERFLOW 2
#define SQLITE_STATUS_SCRATCH_USED 3
#define SQLITE_STATUS_SCRATCH_OVERFLOW 4
#define SQLITE_STATUS_MALLOC_SIZE 5
#define SQLITE_STATUS_PARSER_STACK 6
#define SQLITE_STATUS_PAGECACHE_SIZE 7
#define SQLITE_STATUS_SCRATCH_SIZE 8
#define SQLITE_STATUS_MALLOC_COUNT 9
#define SQLITE_VTAB_CONSTRAINT_SUPPORT 1
#define SQLITE_VTAB_INNOCUOUS 2
#define SQLITE_VTAB_DIRECTONLY 3
#define SQLITE_VTAB_USES_ALL_SCHEMAS 4
#ifdef __cplusplus
}
#endif
#endif
