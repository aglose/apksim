// Socket addresses and varargs live on this side. All descriptors are nonblocking. The runner's
// Darwin socket layer does address and errno translation and enforces the network setting.
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <time.h>

static int failed(int fd) {
  int error = errno;
  close(fd);
  return -error;
}

static int nonblocking(int fd) {
  if (fd < 0) return -errno;
  if (fcntl(fd, F_SETFL, O_NONBLOCK)) return failed(fd);
  return fd;
}

// `tune` sets the options that have to stand before the connection: the first packet says some of them.
// Listeners default to localhost, so testing an app cannot expose a port to other machines.
int apx_nw_socket(const char *host, int port, int listener, int datagram, int reuse, int version,
                  const char *local, int local_port, void (*tune)(int fd, const void *context), const void *context, uint64_t *lookup) {
  struct addrinfo *list, hint = {.ai_socktype = datagram ? SOCK_DGRAM : SOCK_STREAM,
                                .ai_family = version == 6 || (!version && (strchr(host, ':') || strchr(local, ':'))) ? AF_INET6 : AF_INET};
  char service[12];
  snprintf(service, sizeof service, "%d", port);
  uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
  if (getaddrinfo(host, service, &hint, &list)) return -EHOSTUNREACH;
  lookup[0] = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start;
  lookup[1] = 0;
  for (struct addrinfo *a = list; a; a = a->ai_next) lookup[1]++;
  int fd = nonblocking(socket(list->ai_family, list->ai_socktype, 0));
  if (fd >= 0) {
    // Raw Darwin sockets default to 9216 bytes. Network advertises a full UDP payload.
    int payload = list->ai_family == AF_INET6 ? 65527 : 65507;
    if ((datagram && setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &payload, sizeof payload)) ||
        (reuse && setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof reuse))) {
      fd = failed(fd);
    } else {
      tune(fd, context);
      if (*local) {
        // Bind in the destination's family, also for a connection through a proxy.
        struct addrinfo *source;
        snprintf(service, sizeof service, "%d", local_port);
        if (getaddrinfo(local, service, &hint, &source)) {
          close(fd);
          fd = -EADDRNOTAVAIL;
        } else {
          if (bind(fd, source->ai_addr, source->ai_addrlen)) fd = failed(fd);
          freeaddrinfo(source);
        }
      }
    }
    if (fd >= 0) {
      int no = listener ? bind(fd, list->ai_addr, list->ai_addrlen) || (!datagram && listen(fd, SOMAXCONN))
                        : connect(fd, list->ai_addr, list->ai_addrlen) && errno != EINPROGRESS;
      if (no) fd = failed(fd);
    }
  }
  freeaddrinfo(list);
  return fd;
}

// ---- --ios-net-proxy ----
const char *apx_param(const char *key);

int apx_nw_proxy_configured(void) {
  const char *proxy = apx_param("proxy");
  return proxy && *proxy;
}

// HOST:PORT, with http:// or without. 0: there is none, or the place is on this device, where the app's own listeners are.
int apx_nw_proxy(const char *to, char *host, size_t cap) {
  const char *proxy = apx_param("proxy"), *offline = apx_param("noNetwork");
  if (!proxy || !*proxy || (offline && *offline == '1')) return 0;
  if (!strcasecmp(to, "localhost") || !strncmp(to, "127.", 4) || !strcmp(to, "::1")) return 0;
  if (!strncasecmp(proxy, "http://", 7)) proxy += 7;
  const char *colon = strrchr(proxy, ':');
  size_t n = colon ? (size_t)(colon - proxy) : 0;
  if (n > 2 && *proxy == '[' && proxy[n - 1] == ']') proxy++, n -= 2;
  int port = colon ? atoi(colon + 1) : 0;
  if (!n || n >= cap || port < 1 || port > 65535) return -EINVAL;
  memcpy(host, proxy, n);
  host[n] = 0;
  return port;
}

// Asks the proxy at the other end of `fd` for a tunnel, and waits for it. The answer is read byte by byte: what follows it is the peer's.
int apx_nw_tunnel(int fd, const char *host, int port, int milliseconds) {
  char text[1024];
  const char *open = strchr(host, ':') ? "[" : "", *shut = *open ? "]" : "";
  int n = snprintf(text, sizeof text, "CONNECT %s%s%s:%d HTTP/1.1\r\nHost: %s%s%s:%d\r\n\r\n", open, host, shut, port, open, host, shut, port);
  if (n >= (int)sizeof text || strpbrk(host, "\r\n ")) return EINVAL;
  if (send(fd, text, n, 0) != n) return EPIPE;  // the first bytes of a new connection
  size_t got = 0;
  char last[4] = "", status[16] = "";
  while (memcmp(last, "\r\n\r\n", 4)) {
    struct pollfd p = {.fd = fd, .events = POLLIN};
    int ready = poll(&p, 1, milliseconds);
    if (ready < 0 && errno == EINTR) continue;
    if (ready <= 0) return ready ? errno : ETIMEDOUT;
    char c;
    ssize_t r = recv(fd, &c, 1, 0);
    if (r < 0 && (errno == EAGAIN || errno == EINTR)) continue;
    if (r <= 0) return r ? errno : ECONNRESET;
    if (got < sizeof status - 1) status[got] = c;
    if (++got > 65536) return EPROTO;
    memmove(last, last + 1, 3);
    last[3] = c;
  }
  // UNDOCUMENTED: which error. The proxy did not reach the place, or does not let it be reached.
  return !strncmp(status, "HTTP/1.", 7) && !strncmp(status + 8, " 2", 2) ? 0 : ECONNREFUSED;
}

int apx_nw_error(int fd) {
  int error;
  socklen_t len = sizeof error;
  return getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &len) ? errno : error;
}

int apx_nw_accept(int fd) {
  return nonblocking(accept(fd, NULL, NULL));
}

static int endpoint(struct sockaddr *a, char *host) {
  if (a->sa_family == AF_INET6) {
    struct sockaddr_in6 *p = (struct sockaddr_in6 *)a;
    inet_ntop(AF_INET6, &p->sin6_addr, host, INET6_ADDRSTRLEN);
    return ntohs(p->sin6_port);
  }
  struct sockaddr_in *p = (struct sockaddr_in *)a;
  inet_ntop(AF_INET, &p->sin_addr, host, INET6_ADDRSTRLEN);
  return ntohs(p->sin_port);
}

int apx_nw_address(int fd, int peer, char *host) {
  struct sockaddr_storage s;
  struct sockaddr *a = (struct sockaddr *)&s;
  socklen_t n = sizeof s;
  if (peer ? getpeername(fd, a, &n) : getsockname(fd, a, &n)) return -errno;
  return endpoint(a, host);
}

ssize_t apx_nw_recvfrom(int fd, void *bytes, size_t count, struct sockaddr_storage *peer, char *host, int *port) {
  socklen_t len = sizeof *peer;
  struct sockaddr *a = (struct sockaddr *)peer;
  ssize_t n = recvfrom(fd, bytes, count, 0, a, &len);
  if (n < 0) return -errno;
  if (len > sizeof *peer || (a->sa_family != AF_INET && a->sa_family != AF_INET6)) return -EAFNOSUPPORT;
  *port = endpoint(a, host);
  return n;
}

ssize_t apx_nw_sendto(int fd, const void *bytes, size_t count, const struct sockaddr_storage *peer) {
  ssize_t n = sendto(fd, bytes, count, 0, (const struct sockaddr *)peer, peer->ss_len);
  return n < 0 ? -errno : n;
}

ssize_t apx_nw_write(int fd, const void *bytes, size_t count) {
  ssize_t n = send(fd, bytes, count, 0);
  return n < 0 ? -errno : n;
}

ssize_t apx_nw_read(int fd, void *bytes, size_t count) {
  ssize_t n = recv(fd, bytes, count, 0);
  return n < 0 ? -errno : n;
}
