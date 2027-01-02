#ifndef APX_CFNETWORKERRORS_H
#define APX_CFNETWORKERRORS_H
#include <CoreFoundation/CoreFoundation.h>
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
extern const CFStringRef kCFErrorDomainCFNetwork;
extern const SInt32 kCFStreamErrorDomainNetDB, kCFStreamErrorDomainSystemConfiguration, kCFStreamErrorDomainNetServices, kCFStreamErrorDomainHTTP;
CF_EXTERN_C_END
typedef CF_ENUM(int, CFNetworkErrors) {
  kCFHostErrorHostNotFound = 1,
  kCFHostErrorUnknown = 2,
  kCFErrorHTTPParseFailure = 303,
  kCFURLErrorUnknown = -998,
  kCFURLErrorCancelled = -999,
  kCFURLErrorTimedOut = -1001,
  kCFURLErrorCannotFindHost = -1003,
  kCFURLErrorCannotConnectToHost = -1004,
  kCFURLErrorNetworkConnectionLost = -1005,
  kCFURLErrorNotConnectedToInternet = -1009,
  kCFURLErrorSecureConnectionFailed = -1200,
  kCFURLErrorServerCertificateUntrusted = -1202
};
CF_ASSUME_NONNULL_END
#endif
