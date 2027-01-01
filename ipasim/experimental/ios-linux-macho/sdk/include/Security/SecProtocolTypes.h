#ifndef APX_SECPROTOCOLTYPES_H
#define APX_SECPROTOCOLTYPES_H
#include <Security/SecBase.h>
typedef uint16_t SSLCipherSuite;
typedef CF_ENUM(int, SSLProtocol) {
  kSSLProtocolUnknown = 0, kSSLProtocol2 = 1, kSSLProtocol3 = 2, kSSLProtocol3Only = 3, kTLSProtocol1 = 4, kTLSProtocol1Only = 5, kSSLProtocolAll = 6,
  kTLSProtocol11 = 7, kTLSProtocol12 = 8, kDTLSProtocol1 = 9, kTLSProtocol13 = 10, kDTLSProtocol12 = 11, kTLSProtocolMaxSupported = 999
};
#endif
