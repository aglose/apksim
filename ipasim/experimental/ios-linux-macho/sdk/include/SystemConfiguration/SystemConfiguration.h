#ifndef APX_SYSTEMCONFIGURATION_H
#define APX_SYSTEMCONFIGURATION_H
#include <SystemConfiguration/SCNetworkReachability.h>
enum {
  kSCStatusOK = 0,
  kSCStatusFailed = 1001,
  kSCStatusInvalidArgument = 1002,
  kSCStatusReachabilityUnknown = 5000,
};
CF_EXTERN_C_BEGIN
int SCError(void);
const char *_Nonnull SCErrorString(int status);
CF_EXTERN_C_END
#endif
