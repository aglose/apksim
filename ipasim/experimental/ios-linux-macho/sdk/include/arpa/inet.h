#ifndef APX_ARPA_INET_H
#define APX_ARPA_INET_H
#include <netinet/in.h>
__BEGIN_DECLS
in_addr_t inet_addr(const char *), inet_network(const char *);
char *inet_ntoa(struct in_addr);
int inet_aton(const char *, struct in_addr *), inet_pton(int, const char *, void *);
const char *inet_ntop(int, const void *, char *, socklen_t);
__END_DECLS
#endif
