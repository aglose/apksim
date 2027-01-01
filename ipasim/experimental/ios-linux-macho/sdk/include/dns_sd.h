#ifndef APX_DNS_SD_H
#define APX_DNS_SD_H
#include <stdint.h>
#include <sys/cdefs.h>
// Bonjour is not there: a call fails, and the runner reports a gap.
typedef struct _DNSServiceRef_t *DNSServiceRef;
typedef uint32_t DNSServiceFlags, DNSServiceProtocol;
typedef int32_t DNSServiceErrorType;
enum { kDNSServiceErr_NoError = 0, kDNSServiceErr_Unknown = -65537, kDNSServiceErr_BadReference = -65541, kDNSServiceErr_Unsupported = -65544, kDNSServiceErr_DoubleNAT = -65558 };
enum { kDNSServiceProtocol_IPv4 = 0x01, kDNSServiceProtocol_IPv6 = 0x02, kDNSServiceProtocol_UDP = 0x10, kDNSServiceProtocol_TCP = 0x20 };
typedef void (*DNSServiceNATPortMappingReply)(DNSServiceRef, DNSServiceFlags, uint32_t interfaceIndex, DNSServiceErrorType, uint32_t externalAddress, DNSServiceProtocol,
                                              uint16_t internalPort, uint16_t externalPort, uint32_t ttl, void *context);
__BEGIN_DECLS
DNSServiceErrorType DNSServiceNATPortMappingCreate(DNSServiceRef *, DNSServiceFlags, uint32_t interfaceIndex, DNSServiceProtocol, uint16_t internalPort, uint16_t externalPort,
                                                   uint32_t ttl, DNSServiceNATPortMappingReply, void *context);
int DNSServiceRefSockFD(DNSServiceRef);
DNSServiceErrorType DNSServiceProcessResult(DNSServiceRef);
void DNSServiceRefDeallocate(DNSServiceRef);
__END_DECLS
#endif
