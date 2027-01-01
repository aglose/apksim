#ifndef APX_CFNETSERVICES_H
#define APX_CFNETSERVICES_H
#include <CoreFoundation/CoreFoundation.h>
// Local Bonjour registry shared by the apps in a device state folder.
CF_ASSUME_NONNULL_BEGIN  // and no CF_IMPLICIT_BRIDGING: Swift code takes an Unmanaged of these
typedef struct CF_BRIDGED_MUTABLE_TYPE(id) __CFNetService *CFNetServiceRef;
typedef struct {
  CFIndex version;
  void *_Nullable info;
  const void *_Nullable (*_Nullable retain)(const void *_Nullable info);
  void (*_Nullable release)(const void *_Nullable info);
  CFStringRef _Nullable (*_Nullable copyDescription)(const void *_Nullable info);
} CFNetServiceClientContext;
typedef void (*CFNetServiceClientCallBack)(CFNetServiceRef theService, CFStreamError *_Nullable error, void *_Nullable info);
typedef CF_ENUM(int, CFNetServicesError) {
  kCFNetServicesErrorUnknown = -72000, kCFNetServicesErrorCollision = -72001, kCFNetServicesErrorNotFound = -72002, kCFNetServicesErrorInProgress = -72003,
  kCFNetServicesErrorBadArgument = -72004, kCFNetServicesErrorCancel = -72005, kCFNetServicesErrorInvalid = -72006, kCFNetServicesErrorTimeout = -72007,
  kCFNetServicesErrorMissingRequiredConfiguration = -72008
};
typedef CF_OPTIONS(CFOptionFlags, CFNetServiceRegisterFlags) { kCFNetServiceFlagNoAutoRename = 1 };
CF_EXTERN_C_BEGIN
CFTypeID CFNetServiceGetTypeID(void);
CFNetServiceRef _Nullable CFNetServiceCreate(CFAllocatorRef _Nullable alloc, CFStringRef domain, CFStringRef serviceType, CFStringRef name, SInt32 port);
CFNetServiceRef _Nullable CFNetServiceCreateCopy(CFAllocatorRef _Nullable alloc, CFNetServiceRef service);
CFStringRef CFNetServiceGetDomain(CFNetServiceRef theService);
CFStringRef CFNetServiceGetType(CFNetServiceRef theService);
CFStringRef CFNetServiceGetName(CFNetServiceRef theService);
CFStringRef _Nullable CFNetServiceGetTargetHost(CFNetServiceRef theService);
SInt32 CFNetServiceGetPortNumber(CFNetServiceRef theService);
CFArrayRef _Nullable CFNetServiceGetAddressing(CFNetServiceRef theService);
CFDataRef _Nullable CFNetServiceGetTXTData(CFNetServiceRef theService);
CFDictionaryRef _Nullable CFNetServiceCreateDictionaryWithTXTData(CFAllocatorRef _Nullable alloc, CFDataRef txtRecord);
CFDataRef _Nullable CFNetServiceCreateTXTDataWithDictionary(CFAllocatorRef _Nullable alloc, CFDictionaryRef keyValuePairs);
Boolean CFNetServiceSetTXTData(CFNetServiceRef theService, CFDataRef txtRecord);
Boolean CFNetServiceRegisterWithOptions(CFNetServiceRef theService, CFOptionFlags options, CFStreamError *_Nullable error);
Boolean CFNetServiceResolveWithTimeout(CFNetServiceRef theService, CFTimeInterval timeout, CFStreamError *_Nullable error);
void CFNetServiceCancel(CFNetServiceRef theService);
Boolean CFNetServiceSetClient(CFNetServiceRef theService, CFNetServiceClientCallBack _Nullable clientCB, CFNetServiceClientContext *_Nullable clientContext);
void CFNetServiceScheduleWithRunLoop(CFNetServiceRef theService, CFRunLoopRef runLoop, CFStringRef runLoopMode);
void CFNetServiceUnscheduleFromRunLoop(CFNetServiceRef theService, CFRunLoopRef runLoop, CFStringRef runLoopMode);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
