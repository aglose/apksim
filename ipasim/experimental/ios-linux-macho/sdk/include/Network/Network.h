#ifndef APX_NETWORK_H
#define APX_NETWORK_H
// The path monitor and what it hands out. Connections and listeners (nw_connection, nw_listener, nw_parameters) are not
// here: an app that needs them does not compile, and one that was built elsewhere is told which symbol is missing.
#include <dispatch/dispatch.h>
#include <stdbool.h>
#include <stdint.h>
#ifdef __OBJC__
#import <Foundation/Foundation.h>
@protocol OS_sec_protocol_options <NSObject>
@end
typedef id<OS_sec_protocol_options> sec_protocol_options_t;
@protocol OS_sec_protocol_metadata <NSObject>
@end
typedef id<OS_sec_protocol_metadata> sec_protocol_metadata_t;
#define APX_NW_DECL(name) \
  @protocol OS_##name <NSObject> \
  @end \
  typedef NSObject<OS_##name> *name##_t
#else
#define APX_NW_DECL(name) typedef struct name *name##_t
#endif
APX_NW_DECL(nw_path);
APX_NW_DECL(nw_interface);
APX_NW_DECL(nw_path_monitor);
typedef enum {
  nw_path_status_invalid = 0,
  nw_path_status_satisfied = 1,
  nw_path_status_unsatisfied = 2,
  nw_path_status_satisfiable = 3,
} nw_path_status_t;
typedef enum {
  nw_path_unsatisfied_reason_not_available = 0,
  nw_path_unsatisfied_reason_cellular_denied = 1,
  nw_path_unsatisfied_reason_wifi_denied = 2,
  nw_path_unsatisfied_reason_local_network_denied = 3,
} nw_path_unsatisfied_reason_t;
typedef enum {
  nw_interface_type_other = 0,
  nw_interface_type_wifi = 1,
  nw_interface_type_cellular = 2,
  nw_interface_type_wired = 3,
  nw_interface_type_loopback = 4,
} nw_interface_type_t;
typedef void (^nw_path_monitor_update_handler_t)(nw_path_t path);
typedef void (^nw_path_monitor_cancel_handler_t)(void);
typedef bool (^nw_path_enumerate_interfaces_block_t)(nw_interface_t interface);
#ifdef __cplusplus
extern "C" {
#endif
__attribute__((ns_returns_retained)) nw_path_monitor_t nw_path_monitor_create(void);
__attribute__((ns_returns_retained)) nw_path_monitor_t nw_path_monitor_create_with_type(nw_interface_type_t required);
void nw_path_monitor_prohibit_interface_type(nw_path_monitor_t monitor, nw_interface_type_t type);
void nw_path_monitor_set_queue(nw_path_monitor_t monitor, dispatch_queue_t queue);
void nw_path_monitor_set_update_handler(nw_path_monitor_t monitor, nw_path_monitor_update_handler_t handler);
void nw_path_monitor_set_cancel_handler(nw_path_monitor_t monitor, nw_path_monitor_cancel_handler_t handler);
void nw_path_monitor_start(nw_path_monitor_t monitor);
void nw_path_monitor_cancel(nw_path_monitor_t monitor);
nw_path_status_t nw_path_get_status(nw_path_t path);
nw_path_unsatisfied_reason_t nw_path_get_unsatisfied_reason(nw_path_t path);
void nw_path_enumerate_interfaces(nw_path_t path, nw_path_enumerate_interfaces_block_t block);
bool nw_path_is_equal(nw_path_t path, nw_path_t other);
bool nw_path_is_expensive(nw_path_t path);
bool nw_path_is_constrained(nw_path_t path);
bool nw_path_has_ipv4(nw_path_t path);
bool nw_path_has_ipv6(nw_path_t path);
bool nw_path_has_dns(nw_path_t path);
bool nw_path_uses_interface_type(nw_path_t path, nw_interface_type_t type);
nw_interface_type_t nw_interface_get_type(nw_interface_t interface);
const char *nw_interface_get_name(nw_interface_t interface);
uint32_t nw_interface_get_index(nw_interface_t interface);
void *nw_retain(void *object);
void nw_release(void *object);
#ifdef __cplusplus
}
#endif
#if !defined(__OBJC__)
#define nw_retain(o) ((__typeof__(o))(nw_retain)((void *)(o)))
#define nw_release(o) (nw_release)((void *)(o))
#elif !__has_feature(objc_arc)
#define nw_retain(o) [(o) retain]
#define nw_release(o) [(o) release]
#endif
#endif
