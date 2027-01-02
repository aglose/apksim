#ifndef APX_CFSOCKET_H
#define APX_CFSOCKET_H
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFRunLoop.h>
typedef struct CF_BRIDGED_MUTABLE_TYPE(id) __CFSocket *CFSocketRef;
typedef int CFSocketNativeHandle;
typedef CF_ENUM(CFIndex, CFSocketError) { kCFSocketSuccess = 0, kCFSocketError = -1, kCFSocketTimeout = -2 };
typedef CF_OPTIONS(CFOptionFlags, CFSocketCallBackType) {
  kCFSocketNoCallBack = 0, kCFSocketReadCallBack = 1, kCFSocketAcceptCallBack = 2, kCFSocketDataCallBack = 3, kCFSocketConnectCallBack = 4, kCFSocketWriteCallBack = 8
};
enum {
  kCFSocketAutomaticallyReenableReadCallBack = 1, kCFSocketAutomaticallyReenableAcceptCallBack = 2, kCFSocketAutomaticallyReenableDataCallBack = 3,
  kCFSocketAutomaticallyReenableWriteCallBack = 8, kCFSocketLeaveErrors = 64, kCFSocketCloseOnInvalidate = 128
};
typedef struct { SInt32 protocolFamily, socketType, protocol; CFDataRef address; } CFSocketSignature;
typedef struct {
  CFIndex version;
  void *info;
  const void *(*retain)(const void *info);
  void (*release)(const void *info);
  CFStringRef (*copyDescription)(const void *info);
} CFSocketContext;
typedef void (*CFSocketCallBack)(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info);
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
CFTypeID CFSocketGetTypeID(void);
CFSocketRef CFSocketCreate(CFAllocatorRef allocator, SInt32 protocolFamily, SInt32 socketType, SInt32 protocol, CFOptionFlags callBackTypes, CFSocketCallBack callout,
                           const CFSocketContext *context);
CFSocketRef CFSocketCreateWithNative(CFAllocatorRef allocator, CFSocketNativeHandle sock, CFOptionFlags callBackTypes, CFSocketCallBack callout, const CFSocketContext *context);
CFSocketError CFSocketSetAddress(CFSocketRef s, CFDataRef address);
CFSocketError CFSocketConnectToAddress(CFSocketRef s, CFDataRef address, CFTimeInterval timeout);
void CFSocketInvalidate(CFSocketRef s);
Boolean CFSocketIsValid(CFSocketRef s);
CFDataRef CFSocketCopyAddress(CFSocketRef s);
CFDataRef CFSocketCopyPeerAddress(CFSocketRef s);
void CFSocketGetContext(CFSocketRef s, CFSocketContext *context);
CFSocketNativeHandle CFSocketGetNative(CFSocketRef s);
CFRunLoopSourceRef CFSocketCreateRunLoopSource(CFAllocatorRef allocator, CFSocketRef s, CFIndex order);
CFOptionFlags CFSocketGetSocketFlags(CFSocketRef s);
void CFSocketSetSocketFlags(CFSocketRef s, CFOptionFlags flags);
void CFSocketDisableCallBacks(CFSocketRef s, CFOptionFlags callBackTypes);
void CFSocketEnableCallBacks(CFSocketRef s, CFOptionFlags callBackTypes);
CFSocketError CFSocketSendData(CFSocketRef s, CFDataRef address, CFDataRef data, CFTimeInterval timeout);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
