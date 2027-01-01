// The old system log, deprecated since iOS 10 and still there.
#ifndef APX_ASL_H
#define APX_ASL_H
#include <stdarg.h>
#include <stdint.h>
#include <sys/cdefs.h>
#include <sys/types.h>
typedef struct __asl_object_s *asl_object_t;
typedef asl_object_t aslclient, aslmsg, aslresponse;
#define ASL_LEVEL_EMERG 0
#define ASL_LEVEL_ALERT 1
#define ASL_LEVEL_CRIT 2
#define ASL_LEVEL_ERR 3
#define ASL_LEVEL_WARNING 4
#define ASL_LEVEL_NOTICE 5
#define ASL_LEVEL_INFO 6
#define ASL_LEVEL_DEBUG 7
#define ASL_STRING_EMERG "Emergency"
#define ASL_STRING_ALERT "Alert"
#define ASL_STRING_CRIT "Critical"
#define ASL_STRING_ERR "Error"
#define ASL_STRING_WARNING "Warning"
#define ASL_STRING_NOTICE "Notice"
#define ASL_STRING_INFO "Info"
#define ASL_STRING_DEBUG "Debug"
#define ASL_TYPE_MSG 0
#define ASL_TYPE_QUERY 1
#define ASL_TYPE_LIST 2
#define ASL_KEY_TIME "Time"
#define ASL_KEY_TIME_NSEC "TimeNanoSec"
#define ASL_KEY_HOST "Host"
#define ASL_KEY_SENDER "Sender"
#define ASL_KEY_FACILITY "Facility"
#define ASL_KEY_PID "PID"
#define ASL_KEY_UID "UID"
#define ASL_KEY_GID "GID"
#define ASL_KEY_LEVEL "Level"
#define ASL_KEY_MSG "Message"
#define ASL_KEY_READ_UID "ReadUID"
#define ASL_KEY_READ_GID "ReadGID"
#define ASL_KEY_SESSION "Session"
#define ASL_KEY_MSG_ID "ASLMessageID"
#define ASL_KEY_EXPIRE_TIME "ASLExpireTime"
#define ASL_KEY_OPTION "ASLOption"
#define ASL_QUERY_OP_CASEFOLD 0x0010
#define ASL_QUERY_OP_PREFIX 0x0020
#define ASL_QUERY_OP_SUFFIX 0x0040
#define ASL_QUERY_OP_SUBSTRING 0x0060
#define ASL_QUERY_OP_NUMERIC 0x0080
#define ASL_QUERY_OP_REGEX 0x0100
#define ASL_QUERY_OP_EQUAL 0x0001
#define ASL_QUERY_OP_GREATER 0x0002
#define ASL_QUERY_OP_GREATER_EQUAL 0x0003
#define ASL_QUERY_OP_LESS 0x0004
#define ASL_QUERY_OP_LESS_EQUAL 0x0005
#define ASL_QUERY_OP_NOT_EQUAL 0x0006
#define ASL_QUERY_OP_TRUE 0x0007
#define ASL_OPT_STDERR 0x00000001
#define ASL_OPT_NO_DELAY 0x00000002
#define ASL_OPT_NO_REMOTE 0x00000004
#define ASL_FILTER_MASK(level) (1 << (level))
#define ASL_FILTER_MASK_UPTO(level) ((1 << ((level) + 1)) - 1)
__BEGIN_DECLS
asl_object_t asl_open(const char *ident, const char *facility, uint32_t options);
void asl_close(asl_object_t object), asl_free(asl_object_t object), asl_release(asl_object_t object);
asl_object_t asl_new(uint32_t type), asl_retain(asl_object_t object);
int asl_set(asl_object_t object, const char *key, const char *value), asl_unset(asl_object_t object, const char *key);
int asl_set_query(asl_object_t object, const char *key, const char *value, uint32_t operation);
const char *asl_get(asl_object_t object, const char *key), *asl_key(asl_object_t object, uint32_t index);
int asl_log(asl_object_t client, asl_object_t message, int level, const char *format, ...) __attribute__((format(printf, 4, 5)));
int asl_vlog(asl_object_t client, asl_object_t message, int level, const char *format, va_list args) __attribute__((format(printf, 4, 0)));
int asl_send(asl_object_t client, asl_object_t message);
int asl_set_filter(asl_object_t client, int filter), asl_add_log_file(asl_object_t client, int descriptor);
asl_object_t asl_search(asl_object_t client, asl_object_t query);
asl_object_t asl_next(asl_object_t list);
size_t asl_count(asl_object_t object);
#define aslresponse_next(list) asl_next(list)
#define aslresponse_free(list) asl_release(list)
__END_DECLS
#endif
