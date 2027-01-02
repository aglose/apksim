// Sockets as Android code sees them, on top of macOS. The calls are the same, but Linux numbers address
// families, socket options and message flags differently, its sockaddr starts with a 16-bit family where
// BSD has a length byte and a family byte, and its msghdr and cmsghdr use wider length fields.
//
// Android also has no getifaddrs worth the name: libwebrtc lists interfaces by asking the kernel over a
// netlink socket (RTM_GETADDR), which macOS does not have. Such sockets are emulated here, answered from
// the host's own getifaddrs, along with the SIOCGIFFLAGS ioctl it asks next.
#define __APPLE_USE_RFC_3542 1  // IPV6_RECVPKTINFO and friends.
#include <arpa/inet.h>
#include <arpa/nameser.h>
#include <dns.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <limits.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <resolv.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/sockio.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

int bionic_errno_to_android(int host);
void timerfd_closing(int fd);  // bionic.c: a timer fd being closed releases its thread
void events_closing(int fd);   // bionic_events.c: an eventfd or epoll fd being closed is freed, a watched fd forgotten

// ---------------------------------------------------------------- numbers

enum { A_AF_UNSPEC = 0, A_AF_UNIX = 1, A_AF_INET = 2, A_AF_INET6 = 10, A_AF_NETLINK = 16 };
enum { A_SOCK_NONBLOCK = 04000, A_SOCK_CLOEXEC = 02000000, A_POLLWRNORM = 0x0100 };
enum { A_MSG_CMSG_CLOEXEC = 0x40000000, A_SCM_MAX_FD = 253 };

static int af_a2m(int a) {
  switch (a) {
    case A_AF_INET6: return AF_INET6;
    default: return a;  // UNSPEC, UNIX and INET agree.
  }
}
static int af_m2a(int m) { return m == AF_INET6 ? A_AF_INET6 : m; }

static int msg_flags_a2m(int a) {
  int m = a & (MSG_OOB | MSG_PEEK | MSG_DONTROUTE);
  if (a & 0x20) m |= MSG_TRUNC;
  if (a & 0x40) m |= MSG_DONTWAIT;
  if (a & 0x100) m |= MSG_WAITALL;
  return m;  // MSG_NOSIGNAL: every socket made here has SO_NOSIGPIPE instead.
}
static int msg_flags_m2a(int m) {
  int a = m & (MSG_OOB | MSG_PEEK | MSG_DONTROUTE);
  if (m & MSG_TRUNC) a |= 0x20;
  if (m & MSG_CTRUNC) a |= 0x8;
  if (m & MSG_EOR) a |= 0x80;
  return a;
}

// Socket option (level, name) pairs, Android's on the left. Unlisted ones are accepted and ignored on set,
// so features macOS lacks (path MTU discovery, error queues) simply stay off.
typedef struct { int al, an, ml, mn; } Opt;
static const Opt opts[] = {
    {1, 2, SOL_SOCKET, SO_REUSEADDR}, {1, 3, SOL_SOCKET, SO_TYPE}, {1, 4, SOL_SOCKET, SO_ERROR},
    {1, 5, SOL_SOCKET, SO_DONTROUTE}, {1, 6, SOL_SOCKET, SO_BROADCAST}, {1, 7, SOL_SOCKET, SO_SNDBUF},
    {1, 8, SOL_SOCKET, SO_RCVBUF}, {1, 9, SOL_SOCKET, SO_KEEPALIVE}, {1, 10, SOL_SOCKET, SO_OOBINLINE},
    {1, 13, SOL_SOCKET, SO_LINGER}, {1, 15, SOL_SOCKET, SO_REUSEPORT}, {1, 18, SOL_SOCKET, SO_RCVLOWAT},
    {1, 19, SOL_SOCKET, SO_SNDLOWAT}, {1, 20, SOL_SOCKET, SO_RCVTIMEO}, {1, 21, SOL_SOCKET, SO_SNDTIMEO},
    {1, 29, SOL_SOCKET, SO_TIMESTAMP},
    {IPPROTO_IP, 1, IPPROTO_IP, IP_TOS}, {IPPROTO_IP, 2, IPPROTO_IP, IP_TTL}, {IPPROTO_IP, 8, IPPROTO_IP, IP_PKTINFO},
    {IPPROTO_IP, 32, IPPROTO_IP, IP_MULTICAST_IF}, {IPPROTO_IP, 33, IPPROTO_IP, IP_MULTICAST_TTL},
    {IPPROTO_IP, 34, IPPROTO_IP, IP_MULTICAST_LOOP},
    {IPPROTO_IPV6, 16, IPPROTO_IPV6, IPV6_UNICAST_HOPS}, {IPPROTO_IPV6, 26, IPPROTO_IPV6, IPV6_V6ONLY},
    {IPPROTO_IPV6, 49, IPPROTO_IPV6, IPV6_RECVPKTINFO}, {IPPROTO_IPV6, 67, IPPROTO_IPV6, IPV6_TCLASS},
    {IPPROTO_IPV6, 62, IPPROTO_IPV6, IPV6_DONTFRAG},
    {IPPROTO_TCP, 1, IPPROTO_TCP, TCP_NODELAY}, {IPPROTO_TCP, 2, IPPROTO_TCP, TCP_MAXSEG},
    {IPPROTO_TCP, 4, IPPROTO_TCP, TCP_KEEPALIVE}, {IPPROTO_TCP, 5, IPPROTO_TCP, TCP_KEEPINTVL},
    {IPPROTO_TCP, 6, IPPROTO_TCP, TCP_KEEPCNT},
};
static const Opt *find_opt(int level, int name) {
  for (size_t i = 0; i < sizeof opts / sizeof opts[0]; i++) {
    if (opts[i].al == level && opts[i].an == name) return &opts[i];
  }
  return NULL;
}

// ---------------------------------------------------------------- addresses

// Android's sockaddr begins with a 16-bit family; BSD's with a length byte and a family byte. The rest of
// sockaddr_in, sockaddr_in6 and sockaddr_un lines up.
static int addr_a2m(const void *a, socklen_t alen, struct sockaddr_storage *m, socklen_t *mlen) {
  if (!a) return 0;
  if (alen < 2 || alen > sizeof *m) {
    errno = EINVAL;
    return -1;
  }
  int family = *(const uint16_t *)a;
  memset(m, 0, sizeof *m);
  memcpy(m, a, alen);
  struct sockaddr *s = (struct sockaddr *)m;
  s->sa_family = (sa_family_t)af_a2m(family);
  switch (family) {
    case A_AF_INET: *mlen = sizeof(struct sockaddr_in); break;
    case A_AF_INET6: *mlen = sizeof(struct sockaddr_in6); break;
    case A_AF_UNIX: *mlen = alen > sizeof(struct sockaddr_un) ? sizeof(struct sockaddr_un) : alen; break;
    default: *mlen = alen; break;
  }
  s->sa_len = (uint8_t)*mlen;
  return 0;
}

// Writes a host address in Android's layout into a caller buffer of *alen bytes, and sets *alen to its size.
static void addr_m2a(const struct sockaddr_storage *m, socklen_t mlen, void *a, socklen_t *alen) {
  if (!a || !alen) return;
  unsigned char tmp[sizeof *m];
  memcpy(tmp, m, sizeof tmp);
  const struct sockaddr *s = (const struct sockaddr *)m;
  *(uint16_t *)tmp = (uint16_t)af_m2a(s->sa_family);
  socklen_t full = s->sa_family == AF_INET ? sizeof(struct sockaddr_in)
                   : s->sa_family == AF_INET6 ? sizeof(struct sockaddr_in6) : mlen;
  memcpy(a, tmp, full < *alen ? full : *alen);
  *alen = full;
}

// ---------------------------------------------------------------- netlink

typedef struct { uint32_t len; uint16_t type, flags; uint32_t seq, pid; } NlHdr;
typedef struct { uint8_t family, prefixlen, flags, scope; uint32_t index; } IfaMsg;
typedef struct { uint16_t len, type; } RtAttr;

#define MAX_NETLINK 16
static pthread_mutex_t nl_lock = PTHREAD_MUTEX_INITIALIZER;
static struct { int fd; char *reply; size_t len; } nl[MAX_NETLINK];

static int nl_slot(int fd) {
  for (int i = 0; i < MAX_NETLINK; i++) {
    if (nl[i].fd == fd && fd > 0) return i;
  }
  return -1;
}

static int prefix_of(const struct sockaddr *mask) {
  if (!mask) return 0;
  const unsigned char *b;
  int n;
  if (mask->sa_family == AF_INET) {
    b = (const unsigned char *)&((const struct sockaddr_in *)mask)->sin_addr;
    n = 4;
  } else {
    b = (const unsigned char *)&((const struct sockaddr_in6 *)mask)->sin6_addr;
    n = 16;
  }
  int bits = 0;
  for (int i = 0; i < n; i++) bits += __builtin_popcount(b[i]);
  return bits;
}

// One RTM_NEWADDR per address, then NLMSG_DONE: what Linux answers an RTM_GETADDR dump with.
static void nl_build_addresses(int slot, uint32_t seq) {
  size_t cap = 4096, len = 0;
  char *out = calloc(1, cap);
  struct ifaddrs *list = NULL;
  getifaddrs(&list);
  for (struct ifaddrs *i = list; i; i = i->ifa_next) {
    if (!i->ifa_addr || (i->ifa_addr->sa_family != AF_INET && i->ifa_addr->sa_family != AF_INET6)) continue;
    int v6 = i->ifa_addr->sa_family == AF_INET6;
    size_t alen = v6 ? 16 : 4;
    size_t need = sizeof(NlHdr) + sizeof(IfaMsg) + ((sizeof(RtAttr) + alen + 3) & ~3UL);
    if (len + need + 64 > cap) out = realloc(out, cap *= 2);
    NlHdr *h = (NlHdr *)(out + len);
    memset(h, 0, need);
    h->len = (uint32_t)need;
    h->type = 20;  // RTM_NEWADDR
    h->flags = 2;  // NLM_F_MULTI
    h->seq = seq;
    IfaMsg *m = (IfaMsg *)(h + 1);
    m->family = v6 ? A_AF_INET6 : A_AF_INET;
    m->prefixlen = (uint8_t)prefix_of(i->ifa_netmask);
    m->index = if_nametoindex(i->ifa_name);
    const void *addr = v6 ? (const void *)&((struct sockaddr_in6 *)i->ifa_addr)->sin6_addr
                          : (const void *)&((struct sockaddr_in *)i->ifa_addr)->sin_addr;
    if (v6 && IN6_IS_ADDR_LINKLOCAL((const struct in6_addr *)addr)) m->scope = 253;  // RT_SCOPE_LINK
    if (i->ifa_flags & IFF_LOOPBACK) m->scope = 254;  // RT_SCOPE_HOST
    RtAttr *r = (RtAttr *)(m + 1);
    r->len = (uint16_t)(sizeof(RtAttr) + alen);
    r->type = v6 ? 1 : 2;  // IFA_ADDRESS for IPv6, IFA_LOCAL for IPv4, as libwebrtc reads them.
    memcpy(r + 1, addr, alen);
    if (v6) {
      // macOS's scoped link-local addresses carry the interface in bytes 2-3; Linux's do not.
      unsigned char *b = (unsigned char *)(r + 1);
      if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) b[2] = b[3] = 0;
    }
    len += need;
  }
  freeifaddrs(list);
  NlHdr *done = (NlHdr *)(out + len);
  memset(done, 0, sizeof *done + 4);
  done->len = sizeof *done + 4;
  done->type = 3;  // NLMSG_DONE
  done->flags = 2;
  done->seq = seq;
  len += done->len;
  free(nl[slot].reply);
  nl[slot].reply = out;
  nl[slot].len = len;
}

static ssize_t nl_send(int slot, const void *buf, size_t n) {
  if (n >= sizeof(NlHdr)) {
    const NlHdr *h = buf;
    pthread_mutex_lock(&nl_lock);
    if (h->type == 22) nl_build_addresses(slot, h->seq);  // RTM_GETADDR
    pthread_mutex_unlock(&nl_lock);
  }
  return (ssize_t)n;
}

static ssize_t nl_recv(int slot, void *buf, size_t n) {
  pthread_mutex_lock(&nl_lock);
  size_t len = nl[slot].len < n ? nl[slot].len : n;
  if (nl[slot].reply) memcpy(buf, nl[slot].reply, len);
  free(nl[slot].reply);
  nl[slot].reply = NULL;
  nl[slot].len = 0;
  pthread_mutex_unlock(&nl_lock);
  return (ssize_t)len;
}

// ---------------------------------------------------------------- calls

void bionic_set_errno(int host);
static int net_socket(int domain, int type, int proto) {
  int fd;
  if (domain == A_AF_NETLINK) {
    // A real descriptor, so close() and the descriptor table behave; its traffic is answered here.
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_DGRAM, 0, pair) < 0) return -1;
    close(pair[1]);
    fd = pair[0];
    pthread_mutex_lock(&nl_lock);
    for (int i = 0; i < MAX_NETLINK; i++) {
      if (nl[i].fd <= 0) {
        nl[i].fd = fd;
        break;
      }
    }
    pthread_mutex_unlock(&nl_lock);
    return fd;
  }
  fd = socket(af_a2m(domain), type & 0xf, proto);
  if (fd < 0) return -1;
  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
  if (type & A_SOCK_NONBLOCK) fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  if (type & A_SOCK_CLOEXEC) fcntl(fd, F_SETFD, FD_CLOEXEC);
  return fd;
}

static int net_socketpair(int domain, int type, int proto, int sv[2]) {
  int r = socketpair(af_a2m(domain), type & 0xf, proto, sv);
  if (r == 0) {
    for (int i = 0; i < 2; i++) {
      int one = 1;
      setsockopt(sv[i], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
      if (type & A_SOCK_NONBLOCK) fcntl(sv[i], F_SETFL, fcntl(sv[i], F_GETFL) | O_NONBLOCK);
      if (type & A_SOCK_CLOEXEC) fcntl(sv[i], F_SETFD, FD_CLOEXEC);
    }
  }
  return r;
}

static int net_close(int fd) {
  pthread_mutex_lock(&nl_lock);
  int s = nl_slot(fd);
  if (s >= 0) {
    free(nl[s].reply);
    nl[s].reply = NULL;
    nl[s].len = 0;
    nl[s].fd = 0;
  }
  pthread_mutex_unlock(&nl_lock);
  timerfd_closing(fd);
  events_closing(fd);
  return close(fd);
}

static int net_bind(int fd, const void *a, socklen_t alen) {
  if (nl_slot(fd) >= 0) return 0;
  struct sockaddr_storage m;
  socklen_t mlen;
  if (addr_a2m(a, alen, &m, &mlen) < 0) return -1;
  return bind(fd, (struct sockaddr *)&m, mlen);
}

// `network offline` (dev.apksim.net.Net, set through ElfLoader.nativeSetOffline): native code's connections to
// anything but loopback fail as with no network, and names do not resolve, as Java's do.
volatile int net_offline;

static int loopback_m(const struct sockaddr_storage *m) {
  if (m->ss_family == AF_INET) return (ntohl(((const struct sockaddr_in *)m)->sin_addr.s_addr) >> 24) == 127;
  if (m->ss_family == AF_INET6) {
    const struct in6_addr *a = &((const struct sockaddr_in6 *)m)->sin6_addr;
    return IN6_IS_ADDR_LOOPBACK(a) || (IN6_IS_ADDR_V4MAPPED(a) && a->s6_addr[12] == 127);
  }
  return 1;  // not an internet address (Unix sockets)
}

static int net_connect(int fd, const void *a, socklen_t alen) {
  struct sockaddr_storage m;
  socklen_t mlen;
  if (addr_a2m(a, alen, &m, &mlen) < 0) return -1;
  if (net_offline && !loopback_m(&m)) {
    errno = ENETUNREACH;
    return -1;
  }
  return connect(fd, (struct sockaddr *)&m, mlen);
}

static int net_accept(int fd, void *a, socklen_t *alen) {
  struct sockaddr_storage m;
  socklen_t mlen = sizeof m;
  int r = accept(fd, (struct sockaddr *)&m, &mlen);
  if (r >= 0) {
    int one = 1;
    setsockopt(r, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    addr_m2a(&m, mlen, a, alen);
  }
  return r;
}

static int net_accept4(int fd, void *a, socklen_t *alen, int flags) {
  if (flags & ~(A_SOCK_NONBLOCK | A_SOCK_CLOEXEC)) {
    errno = EINVAL;
    return -1;
  }
  int r = net_accept(fd, a, alen);
  if (r < 0) return r;
  int status = fcntl(r, F_GETFL);  // macOS's accept passes the listening socket's O_NONBLOCK on
  fcntl(r, F_SETFL, flags & A_SOCK_NONBLOCK ? status | O_NONBLOCK : status & ~O_NONBLOCK);
  if (flags & A_SOCK_CLOEXEC) fcntl(r, F_SETFD, FD_CLOEXEC);
  return r;
}

static int name_of(int fd, void *a, socklen_t *alen, int peer) {
  if (nl_slot(fd) >= 0) {
    // sockaddr_nl: family, padding, port id, groups.
    uint32_t nla[3] = {A_AF_NETLINK, (uint32_t)getpid(), 0};
    memcpy(a, nla, *alen < sizeof nla ? *alen : sizeof nla);
    *alen = sizeof nla;
    return 0;
  }
  struct sockaddr_storage m;
  socklen_t mlen = sizeof m;
  int r = peer ? getpeername(fd, (struct sockaddr *)&m, &mlen) : getsockname(fd, (struct sockaddr *)&m, &mlen);
  if (r == 0) addr_m2a(&m, mlen, a, alen);
  return r;
}
static int net_getsockname(int fd, void *a, socklen_t *alen) { return name_of(fd, a, alen, 0); }
static int net_getpeername(int fd, void *a, socklen_t *alen) { return name_of(fd, a, alen, 1); }

// Offline, sending on a socket connected before (a peer that is not loopback) fails as connect does.
static int offline_peer(int fd) {
  if (!net_offline) return 0;
  struct sockaddr_storage peer;
  socklen_t plen = sizeof peer;
  if (getpeername(fd, (struct sockaddr *)&peer, &plen) != 0 || loopback_m(&peer)) return 0;
  errno = ENETUNREACH;
  return 1;
}

// Offline, a datagram for an address that is not loopback goes nowhere.
static int offline_dest(const struct sockaddr_storage *m) {
  if (!net_offline || loopback_m(m)) return 0;
  errno = ENETUNREACH;
  return 1;
}

static ssize_t net_send(int fd, const void *b, size_t n, int flags) {
  int s = nl_slot(fd);
  if (s >= 0) return nl_send(s, b, n);
  if (offline_peer(fd)) return -1;
  return send(fd, b, n, msg_flags_a2m(flags));
}

static ssize_t net_sendto(int fd, const void *b, size_t n, int flags, const void *a, socklen_t alen) {
  int s = nl_slot(fd);
  if (s >= 0) return nl_send(s, b, n);
  if (!a) return offline_peer(fd) ? -1 : send(fd, b, n, msg_flags_a2m(flags));
  struct sockaddr_storage m;
  socklen_t mlen;
  if (addr_a2m(a, alen, &m, &mlen) < 0) return -1;
  if (offline_dest(&m)) return -1;
  return sendto(fd, b, n, msg_flags_a2m(flags), (struct sockaddr *)&m, mlen);
}

static ssize_t net_recv(int fd, void *b, size_t n, int flags) {
  int s = nl_slot(fd);
  if (s >= 0) return nl_recv(s, b, n);
  return recv(fd, b, n, msg_flags_a2m(flags));
}

// A stream read can return no sender, leaving the host buffer untouched. Only receive calls
// use zero for this. getifaddrs asks addr_m2a to infer the size from a known family.
static void received_address(const struct sockaddr_storage *m, socklen_t len, void *a, socklen_t *alen) {
  if (len) addr_m2a(m, len, a, alen);
  else if (alen) *alen = 0;
}

static ssize_t net_recvfrom(int fd, void *b, size_t n, int flags, void *a, socklen_t *alen) {
  int s = nl_slot(fd);
  if (s >= 0) return nl_recv(s, b, n);
  struct sockaddr_storage m;
  socklen_t mlen = sizeof m;
  ssize_t r = recvfrom(fd, b, n, msg_flags_a2m(flags), a ? (struct sockaddr *)&m : NULL, a ? &mlen : NULL);
  if (r >= 0 && a) received_address(&m, mlen, a, alen);
  return r;
}

// Android's msghdr and cmsghdr: lengths are size_t where BSD's are int and socklen_t.
typedef struct { void *name; socklen_t namelen; struct iovec *iov; size_t iovlen; void *control; size_t controllen; int flags; } AMsgHdr;
typedef struct { size_t len; int level, type; } ACmsgHdr;

static ssize_t net_sendmsg(int fd, const AMsgHdr *a, int flags) {
  if (!a) return errno = EFAULT, -1;
  int s = nl_slot(fd);
  if (s >= 0) return a->iovlen ? nl_send(s, a->iov[0].iov_base, a->iov[0].iov_len) : 0;
  struct sockaddr_storage m;
  socklen_t mlen = 0;
  if (a->name && addr_a2m(a->name, a->namelen, &m, &mlen) < 0) return -1;
  if (a->name ? offline_dest(&m) : offline_peer(fd)) return -1;
  _Alignas(struct cmsghdr) unsigned char control[CMSG_SPACE(A_SCM_MAX_FD * sizeof(int)) + 64];
  memset(control, 0, sizeof control);
  struct msghdr h = {a->name ? &m : NULL, mlen, a->iov, (int)a->iovlen, NULL, 0, 0};
  if (a->controllen > 0) {
    if (!a->control) return errno = EFAULT, -1;
    if (a->controllen < sizeof(ACmsgHdr)) return errno = EINVAL, -1;
    socklen_t host_used = 0;
    size_t off = 0;
    while (off + sizeof(ACmsgHdr) <= a->controllen) {
      ACmsgHdr c;
      memcpy(&c, (const char *)a->control + off, sizeof c);
      if (c.len < sizeof(ACmsgHdr) || c.len > a->controllen - off) return errno = EINVAL, -1;
      if (c.level == 1 && c.type == 1) {  // SOL_SOCKET, SCM_RIGHTS
        size_t bytes = c.len - sizeof(ACmsgHdr);
        if ((bytes % sizeof(int)) != 0 || bytes / sizeof(int) > A_SCM_MAX_FD) return errno = EINVAL, -1;
        if (bytes > 0) {
          socklen_t space = (socklen_t)CMSG_SPACE(bytes);
          if ((size_t)host_used + space > sizeof control) return errno = EINVAL, -1;
          struct cmsghdr *out = (struct cmsghdr *)(control + host_used);
          out->cmsg_level = SOL_SOCKET;
          out->cmsg_type = SCM_RIGHTS;
          out->cmsg_len = (socklen_t)CMSG_LEN(bytes);
          memcpy(CMSG_DATA(out), (const char *)a->control + off + sizeof(ACmsgHdr), bytes);
          host_used += space;
        }
      }
      size_t step = (c.len + 7) & ~7UL;
      if (step < c.len || step > a->controllen - off) break;
      off += step;
    }
    if (host_used > 0) {
      h.msg_control = control;
      h.msg_controllen = host_used;
    }
  }
  return sendmsg(fd, &h, msg_flags_a2m(flags));
}

static ssize_t net_recvmsg(int fd, AMsgHdr *a, int flags) {
  if (!a) return errno = EFAULT, -1;
  int s = nl_slot(fd);
  if (s >= 0) {
    a->controllen = 0;
    a->flags = 0;
    return a->iovlen ? nl_recv(s, a->iov[0].iov_base, a->iov[0].iov_len) : 0;
  }
  struct sockaddr_storage m;
  _Alignas(struct cmsghdr) char control[CMSG_SPACE(256 * sizeof(int)) + 256];
  int want_ctrl = a->control && a->controllen > 0;
  int peek = (flags & MSG_PEEK) != 0;
  // Pass an internal control buffer on non-MSG_PEEK calls even when the caller gave none so incoming SCM_RIGHTS
  // descriptors are received and closed instead of leaking on macOS.
  int use_ctrl = want_ctrl || !peek;
  struct msghdr h = {a->name ? &m : NULL, a->name ? sizeof m : 0, a->iov, (int)a->iovlen,
                     use_ctrl ? control : NULL, use_ctrl ? (socklen_t)sizeof control : 0, 0};
  ssize_t r = recvmsg(fd, &h, msg_flags_a2m(flags));
  if (r < 0) return r;
  if (a->name) received_address(&m, h.msg_namelen, a->name, &a->namelen);
  size_t used = 0;
  if (use_ctrl) {
    for (struct cmsghdr *c = CMSG_FIRSTHDR(&h); c; c = CMSG_NXTHDR(&h, c)) {
      if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_RIGHTS && c->cmsg_len >= CMSG_LEN(0)) {
        size_t bytes = c->cmsg_len - CMSG_LEN(0);
        size_t count = bytes / sizeof(int);
        if (peek) {
          // macOS fills SCM_RIGHTS with zeros on MSG_PEEK instead of duplicating descriptors; never deliver or close them.
          if (count > 0) h.msg_flags |= MSG_CTRUNC;
          continue;
        }
        int *fds = (int *)CMSG_DATA(c);
        size_t max_fds = want_ctrl && a->controllen >= used + sizeof(ACmsgHdr)
                             ? (a->controllen - used - sizeof(ACmsgHdr)) / sizeof(int)
                             : 0;
        size_t keep = count < max_fds ? count : max_fds;
        if (flags & A_MSG_CMSG_CLOEXEC) {
          for (size_t j = 0; j < keep; j++) {
            if (fcntl(fds[j], F_SETFD, FD_CLOEXEC) < 0) {
              keep = 0;
              break;
            }
          }
        }
        for (size_t j = keep; j < count; j++) close(fds[j]);
        if (keep < count) h.msg_flags |= MSG_CTRUNC;
        if (keep > 0) {
          size_t total = sizeof(ACmsgHdr) + keep * sizeof(int);
          ACmsgHdr hdr = {total, 1, 1};
          memcpy((char *)a->control + used, &hdr, sizeof hdr);
          memcpy((char *)a->control + used + sizeof hdr, fds, keep * sizeof(int));
          used += (total + 7) & ~7UL;
          if (used > a->controllen) used = a->controllen;
        }
        continue;
      }
      if (c->cmsg_level != SOL_SOCKET || c->cmsg_type != SCM_TIMESTAMP) continue;
      size_t total = sizeof(ACmsgHdr) + sizeof(struct timeval);
      if (!want_ctrl || used + total > a->controllen) {
        h.msg_flags |= MSG_CTRUNC;
        break;
      }
      ACmsgHdr *o = (ACmsgHdr *)((char *)a->control + used);
      o->len = total;
      o->level = 1;
      o->type = 29;  // SO_TIMESTAMP
      struct timeval tv;
      memcpy(&tv, CMSG_DATA(c), sizeof tv);
      int64_t out[2] = {tv.tv_sec, tv.tv_usec};  // Android's timeval is two longs.
      memcpy(o + 1, out, sizeof out);
      used += (total + 7) & ~7UL;
    }
  }
  a->controllen = used;
  a->flags = msg_flags_m2a(h.msg_flags);
  return r;
}

// Several datagrams a call, as the kernel's __sys_recvmmsg and __sys_sendmmsg do it over the two calls above. The answer
// is how many were done; an error after the first ends the call and is not told (Linux gives a receive's to the next
// call; here it is lost). A message's msg_len is written once it is done, the others' stay.
typedef struct { AMsgHdr h; unsigned len; } AMMsgHdr;
_Static_assert(sizeof(AMsgHdr) == 56 && sizeof(AMMsgHdr) == 64, "bionic's layouts");
enum { A_MSG_WAITFORONE = 0x10000, A_MSG_DONTWAIT = 0x40, A_MSG_OOB = 1, A_UIO_MAXIOV = 1024 };

// The errno also where a caller in a loop keeps a pointer to it (bionic.c's set_errno).
static int mm_fail(int e) { return bionic_set_errno(e), -1; }
static int64_t now_ns(void) { return (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static int net_recvmmsg(int fd, AMMsgHdr *m, unsigned n, int flags, struct timespec *timeout) {
  int64_t end = 0;
  if (timeout) {
    if (timeout->tv_sec < 0 || timeout->tv_nsec < 0 || timeout->tv_nsec >= 1000000000) return mm_fail(EINVAL);
    int64_t now = now_ns(), most = (INT64_MAX - now) / 1000000000 - 1;
    end = now + (timeout->tv_sec < most ? timeout->tv_sec : most) * 1000000000 + timeout->tv_nsec;
  }
  // An error the socket holds from before comes first, and is taken by being told; also EBADF and ENOTSOCK. The
  // emulated netlink socket's descriptor holds one of its own: its other end is closed.
  int held = 0;
  socklen_t size = sizeof held;
  if (nl_slot(fd) < 0 && getsockopt(fd, SOL_SOCKET, SO_ERROR, &held, &size)) return mm_fail(errno);
  if (held) return mm_fail(held);
  unsigned done = 0;
  while (done < n) {
    ssize_t r = net_recvmsg(fd, &m[done].h, flags & ~A_MSG_WAITFORONE);
    if (r < 0) break;
    m[done].len = (unsigned)r;
    int oob = m[done++].h.flags & A_MSG_OOB;
    if (flags & A_MSG_WAITFORONE) flags |= A_MSG_DONTWAIT;
    if (timeout) {  // looked at only after a datagram, there as here: a call that waits for the next one goes on waiting
      int64_t left = end - now_ns();
      if (left < 0) left = 0;
      *timeout = (struct timespec){left / 1000000000, left % 1000000000};
      if (!left) break;
    }
    // The emulated netlink socket (above) has one answer to a question, and would give empty ones without end.
    if (oob || nl_slot(fd) >= 0) break;
  }
  return done || !n ? (int)done : mm_fail(errno);
}

static int net_sendmmsg(int fd, AMMsgHdr *m, unsigned n, int flags) {
  int type;
  socklen_t size = sizeof type;
  if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &size)) return mm_fail(errno);
  if (n > A_UIO_MAXIOV) n = A_UIO_MAXIOV;
  unsigned done = 0;
  while (done < n) {
    ssize_t r = net_sendmsg(fd, &m[done].h, flags);
    if (r < 0) break;
    m[done].len = (unsigned)r;
    size_t whole = 0;
    for (size_t i = 0; i < m[done].h.iovlen; i++) whole += m[done].h.iov[i].iov_len;
    done++;
    if ((size_t)r < whole) break;  // a stream that took a part of it
  }
  return done || !n ? (int)done : mm_fail(errno);
}

static int net_setsockopt(int fd, int level, int name, const void *v, socklen_t len) {
  if (nl_slot(fd) >= 0) return 0;
  const Opt *o = find_opt(level, name);
  if (!o) return 0;  // Unknown here: accepted and ignored.
  if (o->ml == SOL_SOCKET && (o->mn == SO_RCVTIMEO || o->mn == SO_SNDTIMEO) && len >= 16) {
    const int64_t *t = v;
    struct timeval tv = {(time_t)t[0], (suseconds_t)t[1]};
    return setsockopt(fd, o->ml, o->mn, &tv, sizeof tv);
  }
  int r = setsockopt(fd, o->ml, o->mn, v, len);
  // Options the host refuses for this socket type are not worth failing a connection over.
  if (r < 0 && (errno == ENOPROTOOPT || errno == EINVAL)) return 0;
  return r;
}

static int net_getsockopt(int fd, int level, int name, void *v, socklen_t *len) {
  const Opt *o = find_opt(level, name);
  if (!o) {
    errno = ENOPROTOOPT;
    return -1;
  }
  int r = getsockopt(fd, o->ml, o->mn, v, len);
  if (r == 0 && o->ml == SOL_SOCKET && o->mn == SO_ERROR && *len >= sizeof(int)) {
    *(int *)v = bionic_errno_to_android(*(int *)v);
  }
  return r;
}

// macOS answers POLLNVAL on character devices without a poll handler (/dev/urandom, /dev/random, /dev/null, /dev/zero),
// where Linux answers DEFAULT_POLLMASK (POLLIN | POLLOUT | POLLRDNORM | POLLWRNORM) on /dev/null, /dev/zero and
// /dev/urandom (urandom_fops has no .poll) and random_poll (POLLIN | POLLRDNORM) on /dev/random (OpenSSL's RAND_poll
// polls /dev/urandom before reading entropy).
static pthread_once_t chr_rdevs_once = PTHREAD_ONCE_INIT;
static dev_t default_chr_rdevs[3], rand_chr_rdev;
static int default_chr_count, has_rand_chr;

static void init_chr_rdevs(void) {
  static const char *const defaults[] = {"/dev/null", "/dev/zero", "/dev/urandom"};
  struct stat st;
  for (size_t i = 0; i < 3; i++) {
    if (stat(defaults[i], &st) == 0 && S_ISCHR(st.st_mode)) default_chr_rdevs[default_chr_count++] = st.st_rdev;
  }
  if (stat("/dev/random", &st) == 0 && S_ISCHR(st.st_mode)) {
    rand_chr_rdev = st.st_rdev;
    has_rand_chr = 1;
  }
}

static short chrdev_ready_events(int fd, short events) {
  struct stat st;
  if (fstat(fd, &st) != 0 || !S_ISCHR(st.st_mode)) return -1;
  pthread_once(&chr_rdevs_once, init_chr_rdevs);
  short rw_mask = POLLIN | POLLOUT | POLLRDNORM | A_POLLWRNORM;
  for (int i = 0; i < default_chr_count; i++) {
    if (st.st_rdev == default_chr_rdevs[i]) return (short)(events & rw_mask);
  }
  if (has_rand_chr && st.st_rdev == rand_chr_rdev) {
    return (short)(events & (POLLIN | POLLRDNORM));
  }
  return -1;
}

static int net_poll(struct pollfd *fds, nfds_t n, int timeout) {
  for (nfds_t i = 0; i < n; i++) {
    if (fds) fds[i].events &= ~0x2000;  // POLLRDHUP
  }
  int r = poll(fds, n, timeout);
  if (!fds || r <= 0 || n == 0) return r;
  int saved = errno, chr_unready = 0;
  for (nfds_t i = 0; i < n; i++) {
    if (fds[i].fd < 0 || !(fds[i].revents & POLLNVAL)) continue;
    short rev = chrdev_ready_events(fds[i].fd, fds[i].events);
    if (rev < 0) continue;
    fds[i].revents = rev;
    if (rev == 0) {
      r--;
      chr_unready++;
    }
  }
  if (timeout != 0 && r == 0 && chr_unready > 0) {
    struct pollfd stack_copy[16];
    struct pollfd *copy = n <= 16 ? stack_copy : calloc(n, sizeof *copy);
    if (copy) {
      for (nfds_t i = 0; i < n; i++) {
        copy[i] = fds[i];
        if (copy[i].fd >= 0 && chrdev_ready_events(copy[i].fd, copy[i].events) == 0) copy[i].fd = -1;
      }
      errno = saved;
      r = poll(copy, n, timeout);
      saved = errno;
      if (r >= 0) {
        for (nfds_t i = 0; i < n; i++) {
          if (copy[i].fd >= 0) fds[i].revents = copy[i].revents;
        }
      }
      if (copy != stack_copy) free(copy);
    }
  }
  errno = saved;
  return r;
}

// _FORTIFY_SOURCE's poll (libflutter.so's and a Rust library's): the array's size in bytes comes last.
static int net_poll_chk(struct pollfd *fds, nfds_t n, int timeout, size_t size) {
  if (size / sizeof *fds < n) {
    fprintf(stderr, "F/libc: FORTIFY: poll: %lu-element pollfd array in a %zu-byte buffer\n", (unsigned long)n, size);
    abort();
  }
  return net_poll(fds, n, timeout);
}

// macOS has no ppoll. The signal mask is the JVM's (see sigaction), as epoll_pwait's is; the time is rounded up to a
// whole millisecond, so a short wait is not a busy one.
static int net_ppoll(struct pollfd *fds, nfds_t n, const struct timespec *t, const void *mask) {
  (void)mask;
  if (t && (t->tv_sec < 0 || t->tv_nsec < 0 || t->tv_nsec > 999999999)) return errno = EINVAL, -1;
  int64_t ms = !t ? -1 : t->tv_sec > INT_MAX / 1000 - 1 ? INT_MAX : t->tv_sec * 1000 + (t->tv_nsec + 999999) / 1000000;
  return net_poll(fds, n, (int)ms);
}
// _FORTIFY_SOURCE's others, each with the size of the buffer the compiler saw last.
static void fits(const char *fn, size_t n, size_t size) {
  if (n <= size) return;
  fprintf(stderr, "F/libc: FORTIFY: %s: prevented %zu-byte access past a %zu-byte buffer\n", fn, n, size);
  abort();
}
static int net_ppoll_chk(struct pollfd *fds, nfds_t n, const struct timespec *t, const void *mask, size_t size) {
  fits("ppoll", n * sizeof *fds, size);
  return net_ppoll(fds, n, t, mask);
}
static ssize_t net_recvfrom_chk(int fd, void *b, size_t n, size_t size, int flags, void *a, socklen_t *alen) {
  fits("recvfrom", n, size);
  return net_recvfrom(fd, b, n, flags, a, alen);
}
static ssize_t net_sendto_chk(int fd, const void *b, size_t n, size_t size, int flags, const void *a, socklen_t alen) {
  fits("sendto", n, size);
  return net_sendto(fd, b, n, flags, a, alen);
}

static int net_inet_pton(int af, const char *src, void *dst) { return inet_pton(af_a2m(af), src, dst); }
static const char *net_inet_ntop(int af, const void *src, char *dst, socklen_t size) {
  return inet_ntop(af_a2m(af), src, dst, size);
}

// Android's addrinfo has the BSD field order, so only the family and the address inside need converting.
static int net_getaddrinfo(const char *node, const char *service, const struct addrinfo *hints, struct addrinfo **res) {
  struct addrinfo h, *list = NULL;
  if (net_offline && node && strcmp(node, "localhost") != 0) {
    unsigned char buf[sizeof(struct in6_addr)];
    if (inet_pton(AF_INET, node, buf) != 1 && inet_pton(AF_INET6, node, buf) != 1) return EAI_NONAME;
  }
  if (hints) {
    h = *hints;
    h.ai_family = af_a2m(hints->ai_family);
  }
  int r = getaddrinfo(node, service, hints ? &h : NULL, &list);
  if (r != 0) return r;
  struct addrinfo *head = NULL, **tail = &head;
  for (struct addrinfo *i = list; i; i = i->ai_next) {
    struct addrinfo *c = calloc(1, sizeof *c + sizeof(struct sockaddr_storage));
    *c = *i;
    c->ai_next = NULL;
    c->ai_family = af_m2a(i->ai_family);
    c->ai_canonname = i->ai_canonname ? strdup(i->ai_canonname) : NULL;
    c->ai_addr = (struct sockaddr *)(c + 1);
    socklen_t alen = sizeof(struct sockaddr_storage);
    struct sockaddr_storage m;
    memset(&m, 0, sizeof m);
    memcpy(&m, i->ai_addr, i->ai_addrlen);
    addr_m2a(&m, i->ai_addrlen, c->ai_addr, &alen);
    c->ai_addrlen = alen;
    *tail = c;
    tail = &c->ai_next;
  }
  freeaddrinfo(list);
  *res = head;
  return 0;
}
static void net_freeaddrinfo(struct addrinfo *a) {
  while (a) {
    struct addrinfo *n = a->ai_next;
    free(a->ai_canonname);
    free(a);
    a = n;
  }
}

// The NI_* and EAI_* numbers agree.
static int net_getnameinfo(const void *a, socklen_t alen, char *host, socklen_t hl, char *service, socklen_t sl, int flags) {
  struct sockaddr_storage m;
  socklen_t mlen = 0;
  if (!a || addr_a2m(a, alen, &m, &mlen)) return EAI_FAMILY;
  if (net_offline && !loopback_m(&m)) {  // no name server to ask
    if (flags & NI_NAMEREQD) return EAI_NONAME;
    flags |= NI_NUMERICHOST;
  }
  return getnameinfo((struct sockaddr *)&m, mlen, host, hl, service, sl, flags);
}

static unsigned if_flags_m2a(unsigned f) {
  return (f & 0x3ff) | (f & IFF_MULTICAST ? 0x1000 : 0);  // above that, macOS has its own flags
}
// struct ifaddrs has the same fields on both. Each entry is one block, with its name and addresses behind it. The
// link-layer ones (AF_LINK here, AF_PACKET there) are left out: their address is hidden from apps since Android 11.
typedef struct { struct ifaddrs a; struct sockaddr_storage addr[3]; char name[IFNAMSIZ]; } IfEntry;
static int net_getifaddrs(struct ifaddrs **out) {
  struct ifaddrs *list;
  *out = NULL;
  if (getifaddrs(&list)) return -1;
  struct ifaddrs **tail = out;
  for (struct ifaddrs *i = list; i; i = i->ifa_next) {
    if (!i->ifa_addr || (i->ifa_addr->sa_family != AF_INET && i->ifa_addr->sa_family != AF_INET6)) continue;
    IfEntry *e = calloc(1, sizeof *e);
    strlcpy(e->name, i->ifa_name, sizeof e->name);
    e->a.ifa_name = e->name;
    e->a.ifa_flags = if_flags_m2a(i->ifa_flags);
    struct sockaddr *from[3] = {i->ifa_addr, i->ifa_netmask, i->ifa_dstaddr};
    struct sockaddr **to[3] = {&e->a.ifa_addr, &e->a.ifa_netmask, &e->a.ifa_dstaddr};
    for (int k = 0; k < 3; k++) {
      if (!from[k]) continue;
      struct sockaddr_storage m = {0};
      socklen_t len = sizeof e->addr[k];
      memcpy(&m, from[k], from[k]->sa_len < sizeof m ? from[k]->sa_len : sizeof m);
      m.ss_family = i->ifa_addr->sa_family;  // a netmask may come without one
      addr_m2a(&m, 0, &e->addr[k], &len);
      *to[k] = (struct sockaddr *)&e->addr[k];
    }
    *tail = &e->a;
    tail = &e->a.ifa_next;
  }
  freeifaddrs(list);
  return 0;
}
static void net_freeifaddrs(struct ifaddrs *a) {
  while (a) {
    struct ifaddrs *next = a->ifa_next;
    free(a);
    a = next;
  }
}

// Interface ioctls: Android's ifreq is 40 bytes and BSD's 32, but the name and the first union member
// share offsets. Flags agree except IFF_MULTICAST.
// The interface requests (a struct ifreq argument); anything else is ENOTTY without touching arg, which a request
// that takes no argument leaves holding garbage (issue 829: FIOCLEX crashed in the memcpy below).
static int if_ioctl(int fd, unsigned long req, void *arg) {
  if (req != 0x8913 && req != 0x8933 && req != 0x8921) {
    errno = ENOTTY;
    return -1;
  }
  if (!arg) {
    errno = EFAULT;
    return -1;
  }
  struct ifreq r;
  memset(&r, 0, sizeof r);
  memcpy(r.ifr_name, arg, IFNAMSIZ);
  switch (req) {
    case 0x8913: {  // SIOCGIFFLAGS
      if (ioctl(fd, SIOCGIFFLAGS, &r) < 0) return -1;
      *(unsigned short *)((char *)arg + 16) = (unsigned short)if_flags_m2a((unsigned short)r.ifr_flags);
      return 0;
    }
    case 0x8933: {  // SIOCGIFINDEX
      unsigned idx = if_nametoindex(r.ifr_name);
      if (!idx) {
        errno = ENODEV;
        return -1;
      }
      *(int *)((char *)arg + 16) = (int)idx;
      return 0;
    }
    case 0x8921: {  // SIOCGIFMTU
      if (ioctl(fd, SIOCGIFMTU, &r) < 0) return -1;
      *(int *)((char *)arg + 16) = r.ifr_mtu;
      return 0;
    }
    default:
      errno = ENOTTY;
      return -1;
  }
}

// libandroid.so's <android/multinetwork.h> async DNS calls (Chromium's DnsTransaction / HostResolverSystemTask).
typedef struct {
  int out, cls, type, has_id;
  uint8_t id0, id1;
  char name[256];
} DnsRequest;

static int build_negative_dns_reply(unsigned char *packet, size_t cap, const DnsRequest *q, int rcode) {
  if (cap < 18) return -1;
  memset(packet, 0, 12);
  if (q->has_id) {
    packet[0] = q->id0;
    packet[1] = q->id1;
  }
  packet[2] = 0x81;  // QR=1, RD=1
  packet[3] = (unsigned char)(0x80 | (rcode & 0x0f));  // RA=1, RCODE
  packet[5] = 1;     // QDCOUNT=1
  size_t pos = 12;
  const char *p = q->name;
  while (*p) {
    const char *dot = strchr(p, '.');
    size_t llen = dot ? (size_t)(dot - p) : strlen(p);
    if (llen == 0) {
      if (!dot) break;
      p = dot + 1;
      continue;
    }
    if (llen > 63 || pos + 1 + llen + 5 > cap) return -1;
    packet[pos++] = (unsigned char)llen;
    memcpy(packet + pos, p, llen);
    pos += llen;
    p = dot ? dot + 1 : p + llen;
  }
  if (pos + 5 > cap) return -1;
  packet[pos++] = 0;
  packet[pos++] = (unsigned char)((q->type >> 8) & 0xff);
  packet[pos++] = (unsigned char)(q->type & 0xff);
  packet[pos++] = (unsigned char)((q->cls >> 8) & 0xff);
  packet[pos++] = (unsigned char)(q->cls & 0xff);
  return (int)pos;
}

static int addrinfo_has_query_family(const struct addrinfo *ai, int cls, int type) {
  if (cls != ns_c_in) return 0;
  for (const struct addrinfo *cur = ai; cur; cur = cur->ai_next) {
    if (type == ns_t_a && cur->ai_family == AF_INET) return 1;
    if (type == ns_t_aaaa && cur->ai_family == AF_INET6) return 1;
    if (type == ns_t_any && (cur->ai_family == AF_INET || cur->ai_family == AF_INET6)) return 1;
  }
  return 0;
}

static void *dns_worker(void *arg) {
  pthread_setname_np("apksim-dns");
  DnsRequest *q = arg;
  unsigned char *packet = malloc(65536);
  if (packet) {
    struct sockaddr_storage from = {0};
    uint32_t len = sizeof from;
    dns_handle_t resolver = net_offline ? NULL : dns_open(NULL);
    int n = resolver ? dns_query(resolver, q->name, q->cls, q->type, (char *)packet, 65536, (struct sockaddr *)&from, &len) : -1;
    if (resolver) dns_free(resolver);
    // macOS's dns_query returns -1 with h_errno=NO_DATA for NXDOMAIN, empty answers (NODATA), and SERVFAIL alike.
    // Query the real wire reply via res_nsend first: pass on any non-NXDOMAIN reply (such as NOERROR/NODATA for an
    // existing TXT-only name, or a live answer), and leave n < 0 (-EIO) when neither resolver answers (including
    // SERVFAIL, where macOS's res_nsend returns -1) so a temporary failure never becomes a cacheable negative answer.
    // Only when res_nsend answers NXDOMAIN check getaddrinfo for names known only to /etc/hosts or split DNS: if
    // getaddrinfo finds an address of the asked family, return -EIO rather than an empty NOERROR reply; if the name
    // exists without that record type, synthesize NOERROR/NODATA; otherwise keep NXDOMAIN.
    if (n < 0 && !net_offline) {
      int rn = -1;
      struct __res_state st;
      memset(&st, 0, sizeof st);
      if (res_ninit(&st) == 0) {
        st.retrans = 2;
        st.retry = 1;
        unsigned char query[512];
        int qlen = res_nmkquery(&st, ns_o_query, q->name, q->cls, q->type, NULL, 0, NULL, query, sizeof query);
        if (qlen > 0) rn = res_nsend(&st, query, qlen, packet, 65536);
        res_ndestroy(&st);
      }
      int rcode = rn >= 12 ? (packet[3] & 0x0f) : -1;
      if (rn >= 12 && rcode != 3) {
        n = rn;
      } else if (rn >= 12) {
        struct addrinfo hints = {0}, *ai = NULL;
        int gr = getaddrinfo(q->name, NULL, &hints, &ai);
        int has_addr = gr == 0 && addrinfo_has_query_family(ai, q->cls, q->type);
        if (ai) freeaddrinfo(ai);
        if (gr == 0) {
          if (!has_addr) n = build_negative_dns_reply(packet, 65536, q, 0);
        } else {
          n = rn;
        }
      }
    }
    if (n >= 12 && n <= 65535) {
      if (q->has_id) {
        packet[0] = q->id0;
        packet[1] = q->id1;
      }
      // Synthesized mDNSResponder replies (such as /etc/hosts "localhost") can leave the query header's QR bit unset.
      if ((packet[2] & 0x80) == 0 && packet[4] == 0 && packet[5] == 1 && (packet[6] || packet[7] || packet[8] || packet[9])) {
        packet[2] |= 0x80;
      }
      for (int off = 0; off < n;) {
        ssize_t sent = write(q->out, packet + off, (size_t)(n - off));
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) break;
        off += (int)sent;
      }
    }
    free(packet);
  }
  close(q->out);
  free(q);
  return NULL;
}

static int start_dns_query(const char *dname, int ns_class, int ns_type, int has_id, uint8_t id0, uint8_t id1) {
  if (net_offline) return -bionic_errno_to_android(ENETUNREACH);
  if (!dname || !*dname || strlen(dname) > 255 || ns_class <= 0 || ns_class > 65535 || ns_type <= 0 || ns_type > 65535) {
    return -bionic_errno_to_android(EINVAL);
  }
  int fds[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) return -bionic_errno_to_android(errno);
  int one = 1;
  if (setsockopt(fds[0], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one) ||
      setsockopt(fds[1], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one) ||
      fcntl(fds[0], F_SETFD, FD_CLOEXEC) || fcntl(fds[1], F_SETFD, FD_CLOEXEC)) {
    int e = errno;
    close(fds[0]);
    close(fds[1]);
    return -bionic_errno_to_android(e);
  }
  DnsRequest *q = calloc(1, sizeof *q);
  if (!q) {
    close(fds[0]);
    close(fds[1]);
    return -bionic_errno_to_android(ENOMEM);
  }
  q->out = fds[1];
  q->cls = ns_class;
  q->type = ns_type;
  q->has_id = has_id;
  q->id0 = id0;
  q->id1 = id1;
  strlcpy(q->name, dname, sizeof q->name);
  pthread_t t;
  int e = pthread_create(&t, NULL, dns_worker, q);
  if (e != 0) {
    close(fds[0]);
    close(fds[1]);
    free(q);
    return -bionic_errno_to_android(e);
  }
  pthread_detach(t);
  return fds[0];
}

static int net_android_getaddrinfofornetwork(uint64_t net, const char *node, const char *service, const struct addrinfo *hints, struct addrinfo **res) {
  (void)net;
  return net_getaddrinfo(node, service, hints, res);
}

static int net_android_res_nquery(uint64_t net, const char *dname, int ns_class, int ns_type, uint32_t flags) {
  (void)net;
  (void)flags;
  return start_dns_query(dname, ns_class, ns_type, 0, 0, 0);
}

static int net_android_res_nsend(uint64_t net, const uint8_t *msg, size_t msglen, uint32_t flags) {
  (void)net;
  (void)flags;
  if (net_offline) return -bionic_errno_to_android(ENETUNREACH);
  if (!msg || msglen < 12) return -bionic_errno_to_android(EINVAL);
  uint16_t qdcount = (uint16_t)(((uint16_t)msg[4] << 8) | msg[5]);
  if (qdcount < 1) return -bionic_errno_to_android(EINVAL);
  char dname[256];
  int qlen = dn_expand(msg, msg + msglen, msg + 12, dname, sizeof dname);
  if (qlen <= 0 || 12 + (size_t)qlen + 4 > msglen) return -bionic_errno_to_android(EINVAL);
  const uint8_t *tail = msg + 12 + qlen;
  int ns_type = ((int)tail[0] << 8) | tail[1];
  int ns_class = ((int)tail[2] << 8) | tail[3];
  return start_dns_query(dname, ns_class, ns_type, 1, msg[0], msg[1]);
}

static int net_android_res_nresult(int fd, int *rcode, uint8_t *answer, size_t anslen) {
  if (fd < 0) return -bionic_errno_to_android(EBADF);
  if (!answer && anslen > 0) {
    net_close(fd);
    return -bionic_errno_to_android(EFAULT);
  }
  uint8_t *packet = malloc(65536);
  if (!packet) {
    net_close(fd);
    return -bionic_errno_to_android(ENOMEM);
  }
  size_t n = 0;
  while (n < 65536) {
    ssize_t k = read(fd, packet + n, 65536 - n);
    if (k < 0 && errno == EINTR) continue;
    if (k < 0) {
      int e = errno;
      free(packet);
      net_close(fd);
      return -bionic_errno_to_android(e);
    }
    if (k == 0) break;
    n += (size_t)k;
  }
  net_close(fd);
  if (n < 12) {
    free(packet);
    return -bionic_errno_to_android(EIO);
  }
  if (rcode) *rcode = packet[3] & 0x0f;
  // AOSP NetdClient.cpp resNetworkResult returns -EMSGSIZE when the caller's answer buffer is smaller than the reply.
  if (n > anslen) {
    free(packet);
    return -bionic_errno_to_android(EMSGSIZE);
  }
  if (n > 0) memcpy(answer, packet, n);
  free(packet);
  return (int)n;
}

static void net_android_res_cancel(int fd) {
  if (fd >= 0) net_close(fd);
}

int net_ioctl(int fd, unsigned long req, void *arg) {
  int r = if_ioctl(fd, req, arg);
  if (r < 0) bionic_set_errno(errno);  // as REPORTED does below
  return r;
}

// A failure goes to Android code's own errno at once (bionic.c set_errno). Code that sets errno to 0 through a pointer it
// already has (BoringSSL, before every operation) otherwise reads its own zero back, and Chromium takes EINPROGRESS for
// connected and EAGAIN for end of stream.
#define REPORTED(name, ret, params, args) \
  static ret name##_r params { ret r = name args; if (r < 0) bionic_set_errno(errno); return r; }
REPORTED(net_socket, int, (int d, int t, int p), (d, t, p))
REPORTED(net_socketpair, int, (int d, int t, int p, int sv[2]), (d, t, p, sv))
REPORTED(net_close, int, (int fd), (fd))
REPORTED(net_bind, int, (int fd, const void *a, socklen_t n), (fd, a, n))
REPORTED(net_connect, int, (int fd, const void *a, socklen_t n), (fd, a, n))
REPORTED(net_accept, int, (int fd, void *a, socklen_t *n), (fd, a, n))
REPORTED(net_accept4, int, (int fd, void *a, socklen_t *n, int f), (fd, a, n, f))
REPORTED(net_getsockname, int, (int fd, void *a, socklen_t *n), (fd, a, n))
REPORTED(net_getpeername, int, (int fd, void *a, socklen_t *n), (fd, a, n))
REPORTED(net_send, ssize_t, (int fd, const void *b, size_t n, int f), (fd, b, n, f))
REPORTED(net_sendto, ssize_t, (int fd, const void *b, size_t n, int f, const void *a, socklen_t l), (fd, b, n, f, a, l))
REPORTED(net_sendmsg, ssize_t, (int fd, const AMsgHdr *m, int f), (fd, m, f))
REPORTED(net_recv, ssize_t, (int fd, void *b, size_t n, int f), (fd, b, n, f))
REPORTED(net_recvfrom, ssize_t, (int fd, void *b, size_t n, int f, void *a, socklen_t *l), (fd, b, n, f, a, l))
REPORTED(net_recvmsg, ssize_t, (int fd, AMsgHdr *m, int f), (fd, m, f))
REPORTED(net_setsockopt, int, (int fd, int l, int o, const void *v, socklen_t n), (fd, l, o, v, n))
REPORTED(net_getsockopt, int, (int fd, int l, int o, void *v, socklen_t *n), (fd, l, o, v, n))
REPORTED(net_poll, int, (struct pollfd *fds, nfds_t n, int t), (fds, n, t))
REPORTED(net_poll_chk, int, (struct pollfd *fds, nfds_t n, int t, size_t size), (fds, n, t, size))
REPORTED(net_ppoll, int, (struct pollfd *fds, nfds_t n, const struct timespec *t, const void *m), (fds, n, t, m))
REPORTED(net_ppoll_chk, int, (struct pollfd *fds, nfds_t n, const struct timespec *t, const void *m, size_t size), (fds, n, t, m, size))
REPORTED(net_recvfrom_chk, ssize_t, (int fd, void *b, size_t n, size_t size, int f, void *a, socklen_t *l), (fd, b, n, size, f, a, l))
REPORTED(net_sendto_chk, ssize_t, (int fd, const void *b, size_t n, size_t size, int f, const void *a, socklen_t l), (fd, b, n, size, f, a, l))

typedef struct { const char *name; void *fn; } NetEntry;
static const NetEntry net_table[] = {
    {"socket", net_socket_r}, {"socketpair", net_socketpair_r}, {"close", net_close_r}, {"bind", net_bind_r},
    {"connect", net_connect_r}, {"accept", net_accept_r}, {"accept4", net_accept4_r}, {"getsockname", net_getsockname_r},
    {"getpeername", net_getpeername_r}, {"send", net_send_r}, {"sendto", net_sendto_r}, {"sendmsg", net_sendmsg_r},
    {"recv", net_recv_r}, {"recvfrom", net_recvfrom_r}, {"recvmsg", net_recvmsg_r}, {"recvmmsg", net_recvmmsg},
    {"sendmmsg", net_sendmmsg}, {"setsockopt", net_setsockopt_r},
    {"getsockopt", net_getsockopt_r}, {"poll", net_poll_r}, {"__poll_chk", net_poll_chk_r},
    {"ppoll", net_ppoll_r}, {"ppoll64", net_ppoll_r}, {"__ppoll_chk", net_ppoll_chk_r}, {"__ppoll64_chk", net_ppoll_chk_r},
    {"__recvfrom_chk", net_recvfrom_chk_r}, {"__sendto_chk", net_sendto_chk_r}, {"inet_pton", net_inet_pton},
    {"inet_ntop", net_inet_ntop}, {"getaddrinfo", net_getaddrinfo}, {"freeaddrinfo", net_freeaddrinfo},
    {"getnameinfo", net_getnameinfo}, {"getifaddrs", net_getifaddrs}, {"freeifaddrs", net_freeifaddrs},
    {"android_getaddrinfofornetwork", net_android_getaddrinfofornetwork}, {"android_res_nquery", net_android_res_nquery},
    {"android_res_nsend", net_android_res_nsend}, {"android_res_nresult", net_android_res_nresult},
    {"android_res_cancel", net_android_res_cancel},
};

void *net_lookup(const char *name) {
  for (size_t i = 0; i < sizeof net_table / sizeof net_table[0]; i++) {
    if (!strcmp(net_table[i].name, name)) return net_table[i].fn;
  }
  return NULL;
}
