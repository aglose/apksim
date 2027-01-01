#ifndef APX_SECURETRANSPORT_H
#define APX_SECURETRANSPORT_H
#include <Security/SecBase.h>
#include <Security/SecProtocolTypes.h>
#include <Security/SecTrust.h>
// TLS over an app's own reads and writes is not there: SSLCreateContext returns NULL, and the runner reports a gap.
typedef struct CF_BRIDGED_TYPE(id) SSLContext *SSLContextRef;
typedef const void *SSLConnectionRef;
typedef CF_ENUM(int, SSLSessionOption) {
  kSSLSessionOptionBreakOnServerAuth = 0, kSSLSessionOptionBreakOnCertRequested = 1, kSSLSessionOptionBreakOnClientAuth = 2, kSSLSessionOptionFalseStart = 3,
  kSSLSessionOptionSendOneByteRecord = 4, kSSLSessionOptionAllowServerIdentityChange = 5, kSSLSessionOptionFallback = 6, kSSLSessionOptionBreakOnClientHello = 7,
  kSSLSessionOptionAllowRenegotiation = 8, kSSLSessionOptionEnableSessionTickets = 9
};
typedef CF_ENUM(int, SSLSessionState) { kSSLIdle, kSSLHandshake, kSSLConnected, kSSLClosed, kSSLAborted };
typedef CF_ENUM(int, SSLProtocolSide) { kSSLServerSide, kSSLClientSide };
typedef CF_ENUM(int, SSLConnectionType) { kSSLStreamType, kSSLDatagramType };
typedef OSStatus (*SSLReadFunc)(SSLConnectionRef connection, void *data, size_t *dataLength);
typedef OSStatus (*SSLWriteFunc)(SSLConnectionRef connection, const void *data, size_t *dataLength);
enum {
  errSSLProtocol = -9800, errSSLNegotiation = -9801, errSSLFatalAlert = -9802, errSSLWouldBlock = -9803, errSSLSessionNotFound = -9804,
  errSSLClosedGraceful = -9805, errSSLClosedAbort = -9806, errSSLXCertChainInvalid = -9807, errSSLBadCert = -9808, errSSLCrypto = -9809,
  errSSLInternal = -9810, errSSLModuleAttach = -9811, errSSLUnknownRootCert = -9812, errSSLNoRootCert = -9813, errSSLCertExpired = -9814,
  errSSLCertNotYetValid = -9815, errSSLClosedNoNotify = -9816, errSSLBufferOverflow = -9817, errSSLBadCipherSuite = -9818, errSSLPeerUnexpectedMsg = -9819,
  errSSLPeerBadCert = -9825, errSSLPeerUnsupportedCert = -9826, errSSLPeerCertRevoked = -9827, errSSLPeerCertExpired = -9828, errSSLPeerCertUnknown = -9829,
  errSSLPeerUnknownCA = -9831, errSSLPeerAccessDenied = -9832, errSSLPeerHandshakeFail = -9824, errSSLConnectionRefused = -9844, errSSLHostNameMismatch = -9843,
  errSSLPeerAuthCompleted = -9841, errSSLServerAuthCompleted = -9841, errSSLClientCertRequested = -9842, errSSLIllegalParam = -9830
};
CF_EXTERN_C_BEGIN
CFTypeID SSLContextGetTypeID(void);
SSLContextRef SSLCreateContext(CFAllocatorRef alloc, SSLProtocolSide protocolSide, SSLConnectionType connectionType) CF_RETURNS_RETAINED;
OSStatus SSLSetIOFuncs(SSLContextRef context, SSLReadFunc readFunc, SSLWriteFunc writeFunc);
OSStatus SSLSetConnection(SSLContextRef context, SSLConnectionRef connection);
OSStatus SSLSetSessionOption(SSLContextRef context, SSLSessionOption option, Boolean value);
OSStatus SSLSetPeerDomainName(SSLContextRef context, const char *peerName, size_t peerNameLen);
OSStatus SSLSetCertificate(SSLContextRef context, CFArrayRef certRefs);
OSStatus SSLSetPeerID(SSLContextRef context, const void *peerID, size_t peerIDLen);
OSStatus SSLSetProtocolVersionMin(SSLContextRef context, SSLProtocol minVersion);
OSStatus SSLSetProtocolVersionMax(SSLContextRef context, SSLProtocol maxVersion);
OSStatus SSLSetEnabledCiphers(SSLContextRef context, const SSLCipherSuite *ciphers, size_t numCiphers);
OSStatus SSLSetALPNProtocols(SSLContextRef context, CFArrayRef protocols);
OSStatus SSLHandshake(SSLContextRef context);
OSStatus SSLWrite(SSLContextRef context, const void *data, size_t dataLength, size_t *processed);
OSStatus SSLRead(SSLContextRef context, void *data, size_t dataLength, size_t *processed);
OSStatus SSLGetBufferedReadSize(SSLContextRef context, size_t *bufferSize);
OSStatus SSLCopyPeerTrust(SSLContextRef context, SecTrustRef *trust);
OSStatus SSLClose(SSLContextRef context);
CF_EXTERN_C_END
#endif
