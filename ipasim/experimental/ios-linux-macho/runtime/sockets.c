// BSD sockets and name lookups with Darwin's structures and numbers: an address begins with its length and a one-byte family,
// AF_INET6 is 30, and the options, flags and error codes have other values.
#include "host.h"

#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <linux/tcp.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

int apx_to_darwin(int e);  // libc.c

enum { D_INET6 = 30, D_LINK = 18, D_SOL_SOCKET = 0xffff };
static int family_in(int f) { return f == D_INET6 ? AF_INET6 : f == AF_INET6 ? AF_MAX : f; }  // 10 is no family that iOS has
static int family_out(int f) { return f == AF_INET6 ? D_INET6 : f; }

// ---- Addresses ----
typedef struct { uint8_t len, family; uint8_t rest[126]; } DarwinAddr;
typedef union { struct sockaddr a; struct sockaddr_storage s; struct sockaddr_un u; struct sockaddr_in in; struct sockaddr_in6 in6; } Addr;

// iOS always has IPv6, if only to itself. On a kernel without it, or in a container that has no ::1, an IPv6 socket is a Unix one, and its address the name
// APX6 port (abstract, so of this network namespace as the loopback is): from it the calls below know such a socket again.
// What is not there: IPv4 connections to a socket on ::, and other machines.
#define APX6 "apksim.ipv6."
static bool no_ipv6;
static socklen_t ipv6_name(Addr *a, unsigned port) {
  memset(a, 0, sizeof *a);
  a->a.sa_family = AF_UNIX;
  return (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1 + (size_t)snprintf(a->u.sun_path + 1, 40, APX6 "%u", port));
}
static bool is_ipv6_name(const Addr *a, socklen_t len) {
  return no_ipv6 && len > offsetof(struct sockaddr_un, sun_path) + sizeof APX6 && a->a.sa_family == AF_UNIX && !memcmp(a->u.sun_path + 1, APX6, sizeof APX6 - 1);
}
static bool is_unix(int fd) { int d = 0; socklen_t n = sizeof d; return no_ipv6 && !getsockopt(fd, SOL_SOCKET, SO_DOMAIN, &d, &n) && d == AF_UNIX; }
static int bind_ipv6(int fd, unsigned port) {
  Addr a;
  if (port) return bind(fd, &a.a, ipv6_name(&a, port));
  for (int i = 0; i < 100; i++) {
    unsigned any = 49152 + arc4random_uniform(16384);
    if (!bind(fd, &a.a, ipv6_name(&a, any))) return 0;
    if (errno != EADDRINUSE) return -1;
  }
  return -1;
}
// Before a call that names a peer: the socket gets a port of its own, as such a call gives one.
static bool peer_ipv6(int fd, Addr *a, socklen_t *len) {
  if (a->a.sa_family != AF_INET6 || !is_unix(fd)) return true;
  if (!IN6_IS_ADDR_LOOPBACK(&a->in6.sin6_addr) && !IN6_IS_ADDR_UNSPECIFIED(&a->in6.sin6_addr)) { errno = ENETUNREACH; return false; }
  unsigned port = ntohs(a->in6.sin6_port);
  Addr own;
  socklen_t n = sizeof own;
  if (!getsockname(fd, &own.a, &n) && !is_ipv6_name(&own, n) && bind_ipv6(fd, 0)) return false;
  *len = ipv6_name(a, port);
  return true;
}

static socklen_t addr_in(Addr *to, const DarwinAddr *d, socklen_t len) {
  if (!d || len < 2) return 0;
  memset(to, 0, sizeof *to);
  if (len > sizeof *to) len = sizeof *to;
  memcpy(to, d, len);
  to->a.sa_family = (sa_family_t)family_in(d->family);
  // Darwin takes a path of the full length without a 0; the rest of a longer structure is noise.
  if (to->a.sa_family == AF_UNIX) len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + strnlen(to->u.sun_path, sizeof to->u.sun_path - 1) + 1);
  return len;
}
static socklen_t addr_size(const struct sockaddr *a, socklen_t len) {
  return a->sa_family == AF_INET ? sizeof(struct sockaddr_in) : a->sa_family == AF_INET6 ? sizeof(struct sockaddr_in6) : len;
}
static void addr_out(void *to, socklen_t *cap, const Addr *from, socklen_t len) {
  if (!to || !cap) return;
  Addr six;
  if (is_ipv6_name(from, len)) {
    char port[8] = {0};
    size_t n = len - offsetof(struct sockaddr_un, sun_path) - sizeof APX6;
    memcpy(port, from->u.sun_path + sizeof APX6, n < 7 ? n : 7);
    memset(&six, 0, sizeof six);
    six.in6.sin6_family = AF_INET6, six.in6.sin6_port = htons((uint16_t)atoi(port)), six.in6.sin6_addr = in6addr_loopback;
    from = &six, len = sizeof six.in6;
  }
  DarwinAddr d = {0};
  if (len > sizeof d) len = sizeof d;
  memcpy(&d, from, len);
  if (len < 2) len = 2, d.family = AF_UNIX;  // a Unix socket without a name
  else d.family = (uint8_t)family_out(from->a.sa_family);
  d.len = (uint8_t)len;
  memcpy(to, &d, len < *cap ? len : *cap);
  *cap = len;
}

// ---- Without a network (--no-network) only this machine can be reached ----
static bool offline(void) { const char *v = apx_param("noNetwork"); return v && *v == '1'; }
static bool reachable(const Addr *a) {
  if (!offline() || a->a.sa_family == AF_UNIX) return true;
  if (a->a.sa_family == AF_INET) return ntohl(a->in.sin_addr.s_addr) >> 24 == 127 || !a->in.sin_addr.s_addr;
  if (a->a.sa_family == AF_INET6) return IN6_IS_ADDR_LOOPBACK(&a->in6.sin6_addr) || IN6_IS_ADDR_UNSPECIFIED(&a->in6.sin6_addr);
  return true;
}

// ---- Calls. Descriptors are closed when the runner restarts itself (main.c); an app cannot run another program ----
// A datagram of more than the send buffer (9216 bytes when the app does not say) cannot be sent on iOS.
enum { DATAGRAM = 9216 };
static _Atomic unsigned datagram_limit[1024];  // of the UDP sockets, by descriptor
static int remember(int fd, unsigned limit) { if (fd >= 0 && fd < 1024) datagram_limit[fd] = limit; return fd; }
int apx_socket_copied(int fd, int copy) {
  return remember(copy, fd >= 0 && fd < 1024 ? datagram_limit[fd] : 0);
}
static bool fits(int fd, size_t n) {
  if (fd < 0 || fd >= 1024 || !datagram_limit[fd] || n <= datagram_limit[fd]) return true;
  errno = EMSGSIZE;
  return false;
}
// All sockets go one way: a real one cannot reach one that stands in.
static void look_for_ipv6(void) {
  struct sockaddr_in6 own = {.sin6_family = AF_INET6, .sin6_addr = IN6ADDR_LOOPBACK_INIT};
  int fd = socket(AF_INET6, SOCK_STREAM | SOCK_CLOEXEC, 0);
  no_ipv6 = fd < 0 ? errno == EAFNOSUPPORT : bind(fd, (struct sockaddr *)&own, sizeof own) && errno == EADDRNOTAVAIL;
  if (fd >= 0) close(fd);
}
static int sh_socket(int family, int type, int protocol) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  if (family == D_INET6) {
    pthread_once(&once, look_for_ipv6);
    if (no_ipv6 && (type == SOCK_STREAM || type == SOCK_DGRAM))
      return remember(socket(AF_UNIX, type | SOCK_CLOEXEC, 0), type == SOCK_DGRAM ? DATAGRAM : 0);
  }
  return remember(socket(family_in(family), type | SOCK_CLOEXEC, protocol), type == SOCK_DGRAM && family != AF_UNIX ? DATAGRAM : 0);
}
static int sh_socketpair(int family, int type, int protocol, int *two) {
  if (socketpair(family_in(family), type | SOCK_CLOEXEC, protocol, two)) return -1;
  remember(two[0], 0), remember(two[1], 0);
  return 0;
}
static int sh_bind(int fd, const void *a, socklen_t len) {
  Addr l;
  len = addr_in(&l, a, len);
  bool six = len && l.a.sa_family == AF_INET6;
  if (six && is_unix(fd)) return bind_ipv6(fd, ntohs(l.in6.sin6_port));
  int r = bind(fd, &l.a, len), reuse = 0, only = 1;
  if (!r || errno != EADDRINUSE || !six || !IN6_IS_ADDR_UNSPECIFIED(&l.in6.sin6_addr)) return r;
  // With SO_REUSEADDR iOS lets :: have the port of an IPv4 socket, which keeps the IPv4 connections. Linux does when the
  // new one takes none. (The other way round, IPv4 after ::, Linux does not.)
  socklen_t n = sizeof reuse;
  if (!getsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, &n) && reuse && !setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &only, sizeof only))
    return bind(fd, &l.a, len);
  errno = EADDRINUSE;
  return -1;
}
static int sh_connect(int fd, const void *a, socklen_t len) {
  Addr l;
  len = addr_in(&l, a, len);
  if (!reachable(&l)) { errno = ENETUNREACH; return -1; }
  int r = !len || peer_ipv6(fd, &l, &len) ? connect(fd, &l.a, len) : -1;
  apx_watch_again();
  return r;
}
static int sh_listen(int fd, int backlog) {
  int r = listen(fd, backlog);
  apx_watch_again();
  return r;
}
static int sh_accept(int fd, void *a, socklen_t *cap) {
  Addr l;
  socklen_t len = sizeof l;
  int r = remember(accept4(fd, &l.a, &len, SOCK_CLOEXEC), 0);
  if (r >= 0) addr_out(a, cap, &l, len);
  return r;
}
static int sh_getsockname(int fd, void *a, socklen_t *cap) {
  Addr l;
  socklen_t len = sizeof l;
  int r = getsockname(fd, &l.a, &len);
  if (!r) addr_out(a, cap, &l, len);
  return r;
}
static int sh_getpeername(int fd, void *a, socklen_t *cap) {
  Addr l;
  socklen_t len = sizeof l;
  int r = getpeername(fd, &l.a, &len);
  if (!r) addr_out(a, cap, &l, len);
  return r;
}
static const struct { int darwin, linux_; } message_flags[] = {{1, MSG_OOB}, {2, MSG_PEEK}, {4, MSG_DONTROUTE}, {8, MSG_EOR},
    {0x10, MSG_TRUNC}, {0x20, MSG_CTRUNC}, {0x40, MSG_WAITALL}, {0x80, MSG_DONTWAIT}};
static int flags_in(int f) { int r = 0; for (int i = 0; i < 8; i++) if (f & message_flags[i].darwin) r |= message_flags[i].linux_; return r; }
static int flags_out(int f) { int r = 0; for (int i = 0; i < 8; i++) if (f & message_flags[i].linux_) r |= message_flags[i].darwin; return r; }
static ssize_t sh_send(int fd, const void *p, size_t n, int flags) { return fits(fd, n) ? send(fd, p, n, flags_in(flags) | MSG_NOSIGNAL) : -1; }
static ssize_t sh_recv(int fd, void *p, size_t n, int flags) { return recv(fd, p, n, flags_in(flags)); }
static ssize_t sh_sendto(int fd, const void *p, size_t n, int flags, const void *a, socklen_t len) {
  Addr l;
  len = addr_in(&l, a, len);
  if (len && !reachable(&l)) { errno = ENETUNREACH; return -1; }
  if (!fits(fd, n) || (len && !peer_ipv6(fd, &l, &len))) return -1;
  return sendto(fd, p, n, flags_in(flags) | MSG_NOSIGNAL, len ? &l.a : NULL, len);
}
static ssize_t sh_recvfrom(int fd, void *p, size_t n, int flags, void *a, socklen_t *cap) {
  Addr l;
  l.a.sa_family = 0;
  socklen_t len = sizeof l;
  ssize_t r = recvfrom(fd, p, n, flags_in(flags), &l.a, &len);
  if (r >= 0 && a && cap) { if (len) addr_out(a, cap, &l, len); else *cap = 0; }
  return r;
}
typedef struct { void *name; socklen_t namelen; struct iovec *iov; int iovlen; void *control; socklen_t controllen; int flags; } DarwinMsg;
static ssize_t sh_sendmsg(int fd, const DarwinMsg *d, int flags) {
  Addr l;
  socklen_t len = addr_in(&l, d->name, d->namelen);
  if (len && !reachable(&l)) { errno = ENETUNREACH; return -1; }
  size_t n = 0;
  for (int i = 0; i < d->iovlen; i++) n += d->iov[i].iov_len;
  if (!fits(fd, n) || (len && !peer_ipv6(fd, &l, &len))) return -1;
  if (d->control && d->controllen) apx_gap("sendmsg with control data, which is not sent");
  struct msghdr m = {.msg_name = len ? &l : NULL, .msg_namelen = len, .msg_iov = d->iov, .msg_iovlen = (size_t)d->iovlen};
  return sendmsg(fd, &m, flags_in(flags) | MSG_NOSIGNAL);
}
// The file from `at` on, `*len` bytes of it or (0) all; the headers count for `*len`, the trailers do not. What has gone out is told also
// when it ends with an error, so that the app can go on from there. The kernel's own sendfile would raise SIGPIPE.
typedef struct { struct iovec *headers; int header_count; struct iovec *trailers; int trailer_count; } DarwinParts;
static bool send_all(int to, const void *p, size_t n, off_t *sent) {
  while (n) {
    ssize_t k = send(to, p, n, MSG_NOSIGNAL);
    if (k < 0) return false;
    p = (const char *)p + k; n -= (size_t)k; *sent += k;
  }
  return true;
}
static int sh_sendfile(int fd, int to, off_t at, off_t *len, const DarwinParts *parts, int flags) {
  struct stat st;
  int type;
  socklen_t size = sizeof type;
  if (fstat(fd, &st) || getsockopt(to, SOL_SOCKET, SO_TYPE, &type, &size)) return -1;
  if (!S_ISREG(st.st_mode)) { errno = EOPNOTSUPP; return -1; }
  if (type != SOCK_STREAM || at < 0 || !len || *len < 0 || flags) { errno = EINVAL; return -1; }
  off_t most = *len ? *len : INT64_MAX, sent = 0;
  bool ok = true;
  for (int i = 0; ok && parts && i < parts->header_count; i++) {
    off_t n = (off_t)parts->headers[i].iov_len;
    ok = send_all(to, parts->headers[i].iov_base, (size_t)(n < most - sent ? n : most - sent), &sent);
  }
  char part[65536];
  while (ok && sent < most) {
    ssize_t n = pread(fd, part, (size_t)(most - sent < (off_t)sizeof part ? most - sent : (off_t)sizeof part), at);
    if (n <= 0) { ok = !n; break; }
    ok = send_all(to, part, (size_t)n, &sent);
    at += n;
  }
  for (int i = 0; ok && parts && i < parts->trailer_count; i++) ok = send_all(to, parts->trailers[i].iov_base, parts->trailers[i].iov_len, &sent);
  *len = sent;
  return ok ? 0 : -1;
}
static ssize_t sh_recvmsg(int fd, DarwinMsg *d, int flags) {
  Addr l;
  l.a.sa_family = 0;
  struct msghdr m = {.msg_name = &l, .msg_namelen = sizeof l, .msg_iov = d->iov, .msg_iovlen = (size_t)d->iovlen};
  ssize_t r = recvmsg(fd, &m, flags_in(flags));
  if (r < 0) return r;
  if (d->name && m.msg_namelen) addr_out(d->name, &d->namelen, &l, m.msg_namelen);
  else d->namelen = 0;
  d->controllen = 0;
  d->flags = flags_out(m.msg_flags);
  return r;
}

// ---- Options ----
enum { IGNORED = -1, TIMEOUT = 1, LINGER = 2, ERROR_CODE = 3 };
typedef struct { int level, name, to_level, to, kind; } Option;
static const Option options[] = {
    {D_SOL_SOCKET, 1, SOL_SOCKET, SO_DEBUG, 0}, {D_SOL_SOCKET, 2, SOL_SOCKET, SO_ACCEPTCONN, 0}, {D_SOL_SOCKET, 4, SOL_SOCKET, SO_REUSEADDR, 0},
    {D_SOL_SOCKET, 8, SOL_SOCKET, SO_KEEPALIVE, 0}, {D_SOL_SOCKET, 0x10, SOL_SOCKET, SO_DONTROUTE, 0}, {D_SOL_SOCKET, 0x20, SOL_SOCKET, SO_BROADCAST, 0},
    {D_SOL_SOCKET, 0x80, SOL_SOCKET, SO_LINGER, LINGER}, {D_SOL_SOCKET, 0x1080, SOL_SOCKET, SO_LINGER, 0}, {D_SOL_SOCKET, 0x100, SOL_SOCKET, SO_OOBINLINE, 0},
    {D_SOL_SOCKET, 0x200, SOL_SOCKET, SO_REUSEPORT, 0}, {D_SOL_SOCKET, 0x1001, SOL_SOCKET, SO_SNDBUF, 0}, {D_SOL_SOCKET, 0x1002, SOL_SOCKET, SO_RCVBUF, 0},
    {D_SOL_SOCKET, 0x1003, SOL_SOCKET, SO_SNDLOWAT, IGNORED}, {D_SOL_SOCKET, 0x1004, SOL_SOCKET, SO_RCVLOWAT, 0},
    {D_SOL_SOCKET, 0x1005, SOL_SOCKET, SO_SNDTIMEO, TIMEOUT}, {D_SOL_SOCKET, 0x1006, SOL_SOCKET, SO_RCVTIMEO, TIMEOUT},
    {D_SOL_SOCKET, 0x1007, SOL_SOCKET, SO_ERROR, ERROR_CODE}, {D_SOL_SOCKET, 0x1008, SOL_SOCKET, SO_TYPE, 0},
    {D_SOL_SOCKET, 0x1022, 0, 0, IGNORED} /* SO_NOSIGPIPE: always so */, {D_SOL_SOCKET, 0x1116, 0, 0, IGNORED} /* SO_NET_SERVICE_TYPE */,
    {D_SOL_SOCKET, 0x400, SOL_SOCKET, SO_TIMESTAMP, 0},
    {0, 3, 0, IP_TOS, 0}, {0, 4, 0, IP_TTL, 0}, {0, 9, 0, IP_MULTICAST_IF, 0}, {0, 10, 0, IP_MULTICAST_TTL, 0}, {0, 11, 0, IP_MULTICAST_LOOP, 0},
    {0, 12, 0, IP_ADD_MEMBERSHIP, 0}, {0, 13, 0, IP_DROP_MEMBERSHIP, 0}, {0, 25, 0, 0, IGNORED} /* IP_BOUND_IF */,
    {41, 4, 41, IPV6_UNICAST_HOPS, 0}, {41, 9, 41, IPV6_MULTICAST_IF, 0}, {41, 10, 41, IPV6_MULTICAST_HOPS, 0}, {41, 11, 41, IPV6_MULTICAST_LOOP, 0},
    {41, 12, 41, IPV6_ADD_MEMBERSHIP, 0}, {41, 13, 41, IPV6_DROP_MEMBERSHIP, 0}, {41, 27, 41, IPV6_V6ONLY, 0}, {41, 36, 41, IPV6_TCLASS, 0},
    {41, 125, 0, 0, IGNORED} /* IPV6_BOUND_IF */,
    {6, 1, 6, TCP_NODELAY, 0}, {6, 2, 6, TCP_MAXSEG, 0}, {6, 0x10, 6, TCP_KEEPIDLE, 0}, {6, 0x101, 6, TCP_KEEPINTVL, 0}, {6, 0x102, 6, TCP_KEEPCNT, 0},
    {6, 0x20, 0, 0, IGNORED} /* TCP_CONNECTIONTIMEOUT */, {6, 0x105, 0, 0, IGNORED} /* TCP_FASTOPEN */};
static const Option *option(int level, int name) {
  for (size_t i = 0; i < sizeof options / sizeof *options; i++) if (options[i].level == level && options[i].name == name) return &options[i];
  errno = ENOPROTOOPT;
  return NULL;
}
typedef struct { int64_t sec; int32_t usec, pad; } DarwinTime;
static int sh_setsockopt(int fd, int level, int name, const void *v, socklen_t len) {
  const Option *o = option(level, name);
  if (!o) return -1;
  if (o->kind == IGNORED || ((level == 41 || level == 6) && is_unix(fd))) return 0;
  if (o->kind == TIMEOUT) {
    if (!v || len < 12) { errno = EINVAL; return -1; }
    const DarwinTime *d = v;
    struct timeval t = {.tv_sec = d->sec, .tv_usec = d->usec};
    return setsockopt(fd, o->to_level, o->to, &t, sizeof t);
  }
  int r = setsockopt(fd, o->to_level, o->to, v, len);
  if (!r && o->to == SO_SNDBUF && level == D_SOL_SOCKET && len >= 4 && fd < 1024 && datagram_limit[fd]) datagram_limit[fd] = *(const unsigned *)v;
  return r;
}
static int sh_getsockopt(int fd, int level, int name, void *v, socklen_t *len) {
  if (level == D_SOL_SOCKET && (name == 0x1020 || name == 0x1024) && v && len && *len >= 4) {  // SO_NREAD, SO_NWRITE
    *len = 4;
    return ioctl(fd, name == 0x1020 ? FIONREAD : TIOCOUTQ, v);
  }
  const Option *o = option(level, name);
  if (!o) return -1;
  if (o->kind == IGNORED || ((level == 41 || level == 6) && is_unix(fd))) { if (v && len && *len >= 4) { *(int *)v = name == 0x1022; *len = 4; } return 0; }
  if (o->kind == TIMEOUT) {
    struct timeval t;
    socklen_t n = sizeof t;
    if (getsockopt(fd, o->to_level, o->to, &t, &n)) return -1;
    DarwinTime d = {.sec = t.tv_sec, .usec = (int32_t)t.tv_usec};
    if (*len > sizeof d) *len = sizeof d;
    memcpy(v, &d, *len);
    return 0;
  }
  if (o->to == SO_SNDBUF && level == D_SOL_SOCKET && fd >= 0 && fd < 1024 && datagram_limit[fd] && len && *len >= 4) {
    *(unsigned *)v = datagram_limit[fd], *len = 4;
    return 0;
  }
  int r = getsockopt(fd, o->to_level, o->to, v, len);
  if (!r && o->kind == ERROR_CODE && *len >= 4) *(int *)v = apx_to_darwin(*(int *)v);
  if (!r && level == D_SOL_SOCKET && (name == 0x1001 || name == 0x1002) && *len >= 4) *(int *)v /= 2;  // Linux doubles what was set
  return r;
}

// ---- Waiting ----
static int sh_select(int n, void *r, void *w, void *e, const DarwinTime *t) {
  struct timeval tv;
  if (t) tv = (struct timeval){.tv_sec = t->sec, .tv_usec = t->usec};
  return select(n, r, w, e, t ? &tv : NULL);
}
static int sh_pselect(int n, void *r, void *w, void *e, const struct timespec *t, const void *mask) { (void)mask; return pselect(n, r, w, e, t, NULL); }
static int sh_poll(struct pollfd *p, unsigned n, int ms) { return poll(p, n, ms); }
static int fd_set_fits(int fd, const void *set, int unlimited) { (void)set, (void)unlimited; return fd >= 0 && fd < 1024; }

// ---- Names ----
typedef struct DarwinInfo { int flags, family, type, protocol; socklen_t len; char *canon; DarwinAddr *addr; struct DarwinInfo *next; } DarwinInfo;
static int lookup_error(int e) {
  switch (e) {
    case 0: return 0;
    case EAI_BADFLAGS: return 3;
    case EAI_NONAME: return 8;
    case EAI_AGAIN: return 2;
    case EAI_FAIL: return 4;
    case EAI_FAMILY: return 5;
    case EAI_SOCKTYPE: return 10;
    case EAI_SERVICE: return 9;
    case EAI_MEMORY: return 6;
    case EAI_SYSTEM: return 11;
    case EAI_OVERFLOW: return 14;
    default: return 8;  // no address of that kind either
  }
}
static void sh_freeaddrinfo(DarwinInfo *i) {
  for (DarwinInfo *next; i; i = next) { next = i->next; free(i->canon); free(i); }
}
static int sh_getaddrinfo(const char *host, const char *service, const DarwinInfo *hints, DarwinInfo **out) {
  struct addrinfo h = {0}, *found;
  *out = NULL;
  if (hints) {
    int f = hints->flags;
    h.ai_flags = (f & 7) | (f & 0x1000 ? AI_NUMERICSERV : 0) | (f & 0x100 ? AI_ALL : 0) | (f & 0x400 ? AI_ADDRCONFIG : 0) | (f & 0x800 ? AI_V4MAPPED : 0);
    h.ai_family = family_in(hints->family);
    h.ai_socktype = hints->type;
    h.ai_protocol = hints->protocol;
  }
  if (offline() && host && strcmp(host, "localhost")) h.ai_flags |= AI_NUMERICHOST;
  int e = getaddrinfo(host, service, &h, &found);
  if (e) return lookup_error(e);
  for (struct addrinfo *a = found; a; a = a->ai_next) {
    DarwinInfo *i = calloc(1, sizeof *i + sizeof(DarwinAddr));
    if (!i) { freeaddrinfo(found); sh_freeaddrinfo(*out); *out = NULL; return 6; }
    *i = (DarwinInfo){hints ? hints->flags : 0, family_out(a->ai_family), a->ai_socktype, a->ai_protocol, sizeof(DarwinAddr), a->ai_canonname ? strdup(a->ai_canonname) : NULL, (DarwinAddr *)(i + 1), NULL};
    addr_out(i->addr, &i->len, (const Addr *)(const void *)a->ai_addr, a->ai_addrlen);
    *out = i;
    out = &i->next;
  }
  freeaddrinfo(found);
  return 0;
}
static const char *sh_gai_strerror(int e) {
  static const char *const text[] = {"Unknown error", "Address family for hostname not supported", "Temporary failure in name resolution",
      "Invalid value for ai_flags", "Non-recoverable failure in name resolution", "ai_family not supported", "Memory allocation failure",
      "No address associated with hostname", "nodename nor servname provided, or not known", "servname not supported for ai_socktype",
      "ai_socktype not supported", "System error returned in errno", "Invalid value for hints", "Resolved protocol is unknown", "Argument buffer overflow"};
  return text[e > 0 && e < 15 ? e : 0];
}
static int sh_getnameinfo(const void *a, socklen_t len, char *host, socklen_t hostlen, char *serv, socklen_t servlen, int f) {
  Addr l;
  len = addr_in(&l, a, len);
  int flags = (f & 1 ? NI_NOFQDN : 0) | (f & 2 || offline() ? NI_NUMERICHOST : 0) | (f & 4 ? NI_NAMEREQD : 0) | (f & 8 ? NI_NUMERICSERV : 0) | (f & 16 ? NI_DGRAM : 0);
  return lookup_error(getnameinfo(&l.a, addr_size(&l.a, len), host, hostlen, serv, servlen, flags));
}
static int host_error;
static struct hostent *host_result(struct hostent *h) {
  host_error = h ? 0 : h_errno;
  if (h) h->h_addrtype = family_out(h->h_addrtype);
  return h;
}
static struct hostent *no_host(void) { host_error = HOST_NOT_FOUND; return NULL; }
static bool numeric(const char *s) { uint8_t b[16]; return inet_pton(AF_INET, s, b) == 1 || inet_pton(AF_INET6, s, b) == 1 || !strcmp(s, "localhost"); }
static struct hostent *sh_gethostbyname2(const char *name, int f) { return offline() && !numeric(name) ? no_host() : host_result(gethostbyname2(name, family_in(f))); }
static struct hostent *sh_gethostbyname(const char *name) { return offline() && !numeric(name) ? no_host() : host_result(gethostbyname(name)); }
static struct hostent *sh_gethostbyaddr(const void *a, socklen_t len, int f) { return offline() ? no_host() : host_result(gethostbyaddr(a, len, family_in(f))); }
static const char *sh_hstrerror(int e) { return hstrerror(e); }
static const char *sh_inet_ntop(int f, const void *a, char *out, socklen_t n) { return inet_ntop(family_in(f), a, out, n); }
static int sh_inet_pton(int f, const char *s, void *out) { return inet_pton(family_in(f), s, out); }

// ---- Interfaces: named as a phone's, since apps look for the address of "en0" (Wi-Fi) ----
static unsigned first_interface(void) {
  static unsigned index;
  if (index) return index;
  struct if_nameindex *all = if_nameindex();
  for (struct if_nameindex *i = all; i && i->if_index; i++) if (strcmp(i->if_name, "lo") && !index) index = i->if_index;
  if (all) if_freenameindex(all);
  return index;
}
static void phone_name(char *out, const char *name) {
  snprintf(out, IF_NAMESIZE, "%s", !strcmp(name, "lo") ? "lo0" : if_nametoindex(name) == first_interface() ? "en0" : name);
}
static unsigned sh_if_nametoindex(const char *name) {
  return !strcmp(name, "lo0") ? if_nametoindex("lo") : !strcmp(name, "en0") ? first_interface() : if_nametoindex(name);
}
static char *sh_if_indextoname(unsigned i, char *out) {
  char name[IF_NAMESIZE];
  if (!if_indextoname(i, name)) return NULL;
  phone_name(out, name);
  return out;
}
typedef struct Interface { struct Interface *next; char *name; unsigned flags; void *addr, *mask, *dest, *data; } Interface;
typedef struct { Interface i; char name[IF_NAMESIZE]; DarwinAddr addr, mask, dest; uint8_t data[128]; } InterfaceBlock;
static void sh_freeifaddrs(Interface *i) { for (Interface *next; i; i = next) { next = i->next; free(i); } }
static void *copy_addr(DarwinAddr *to, const struct sockaddr *a) {
  if (!a) return NULL;
  socklen_t len = sizeof *to;
  addr_out(to, &len, (const Addr *)(const void *)a, addr_size(a, 16));
  return to;
}
static int sh_getifaddrs(Interface **out) {
  struct ifaddrs *all;
  *out = NULL;
  if (getifaddrs(&all)) return -1;
  for (struct ifaddrs *a = all; a; a = a->ifa_next) {
    if (!a->ifa_addr) continue;
    int f = a->ifa_addr->sa_family;
    if (f != AF_INET && f != AF_INET6 && f != AF_PACKET) continue;
    InterfaceBlock *b = calloc(1, sizeof *b);
    if (!b) break;
    phone_name(b->name, a->ifa_name);
    b->i = (Interface){NULL, b->name, (a->ifa_flags & 0x3ff) | (a->ifa_flags & IFF_MULTICAST ? 0x8000 : 0), &b->addr, NULL, NULL, NULL};
    if (f == AF_PACKET) {  // the link's address, which iOS hides, and its counters
      uint16_t index = (uint16_t)if_nametoindex(a->ifa_name);
      uint8_t n = (uint8_t)strlen(b->name);
      b->addr = (DarwinAddr){20, D_LINK, {(uint8_t)index, (uint8_t)(index >> 8), a->ifa_flags & IFF_LOOPBACK ? 24 : 6, n, 6, 0}};
      memcpy(b->addr.rest + 6, b->name, n);
      b->addr.rest[6 + n] = 2;
      b->i.data = b->data;
    } else {
      copy_addr(&b->addr, a->ifa_addr);
      b->i.mask = copy_addr(&b->mask, a->ifa_netmask);
      b->i.dest = copy_addr(&b->dest, a->ifa_dstaddr);
    }
    *out = &b->i;
    out = &b->i.next;
  }
  freeifaddrs(all);
  return 0;
}

// Keep Linux's versioned TCP_INFO layout on the host side. Zero-fill fields
// absent on older kernels. The overlay samples these only for reports.
static int tcp_stats(int fd, uint64_t out[6]) {
  struct tcp_info t = {0};
  socklen_t n = sizeof t;
  if (getsockopt(fd, IPPROTO_TCP, TCP_INFO, &t, &n)) return -1;
  out[0] = t.tcpi_segs_in;
  out[1] = t.tcpi_segs_out;
  out[2] = t.tcpi_bytes_retrans;
  out[3] = t.tcpi_min_rtt;
  out[4] = t.tcpi_rtt;
  out[5] = t.tcpi_rttvar;
  return 0;
}

#define AS(name, fn) {name, (void *)fn}
const ApxSym apx_syms_sockets[] = {
    // SYMBOLS-BEGIN
    AS("_apx_nw_tcp_stats", tcp_stats),
    AS("_socket", sh_socket), AS("_socketpair", sh_socketpair), AS("_bind", sh_bind), AS("_connect", sh_connect),
    AS("_listen", sh_listen), X(shutdown)
    AS("_accept", sh_accept), AS("_getsockname", sh_getsockname), AS("_getpeername", sh_getpeername), AS("_send", sh_send), AS("_recv", sh_recv),
    AS("_sendto", sh_sendto), AS("_recvfrom", sh_recvfrom), AS("_sendmsg", sh_sendmsg), AS("_sendfile", sh_sendfile), AS("_recvmsg", sh_recvmsg),
    AS("_setsockopt", sh_setsockopt), AS("_getsockopt", sh_getsockopt), AS("_select", sh_select), AS("_select$DARWIN_EXTSN", sh_select),
    AS("_pselect", sh_pselect), AS("_pselect$DARWIN_EXTSN", sh_pselect), AS("_poll", sh_poll), AS("___darwin_check_fd_set_overflow", fd_set_fits),
    AS("_getaddrinfo", sh_getaddrinfo), AS("_freeaddrinfo", sh_freeaddrinfo), AS("_gai_strerror", sh_gai_strerror), AS("_getnameinfo", sh_getnameinfo),
    AS("_gethostbyname", sh_gethostbyname), AS("_gethostbyname2", sh_gethostbyname2), AS("_gethostbyaddr", sh_gethostbyaddr), AS("_hstrerror", sh_hstrerror),
    X(sethostent) X(endhostent) X(getservbyname) X(getservbyport) X(getprotobyname) X(getprotobynumber) {"_h_errno", &host_error},
    AS("_inet_ntop", sh_inet_ntop), AS("_inet_pton", sh_inet_pton), X(inet_addr) X(inet_aton) X(inet_ntoa) X(inet_network) X(inet_makeaddr) X(inet_lnaof) X(inet_netof)
    {"_in6addr_any", (void *)&in6addr_any}, {"_in6addr_loopback", (void *)&in6addr_loopback},
    AS("_getifaddrs", sh_getifaddrs), AS("_freeifaddrs", sh_freeifaddrs), AS("_if_nametoindex", sh_if_nametoindex), AS("_if_indextoname", sh_if_indextoname),
    // SYMBOLS-END
    {NULL, NULL}};
