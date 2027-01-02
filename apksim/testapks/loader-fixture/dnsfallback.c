// Offline check of bionic_net.c's libandroid multinetwork DNS fallback and rcode handling with dns_query,
// res_nsend and getaddrinfo faked (no network).
#define __APPLE_USE_RFC_3542 1
#include <arpa/inet.h>
#include <arpa/nameser.h>
#include <dns.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <resolv.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "dnsfallback failed: %s at %d\n", #expr, __LINE__); return 1; } } while (0)

typedef struct {
  int dns_query_len;
  uint8_t dns_query_buf[128];
  int res_nsend_len;
  uint8_t res_nsend_buf[128];
  int gai_ret;
  int gai_has_v4;
  int gai_has_v6;
  int res_nsend_calls;
  int gai_calls;
} FakeDns;

static FakeDns fake;

static dns_handle_t fake_dns_open(const char *name) {
  (void)name;
  return (dns_handle_t)(uintptr_t)1;
}

static void fake_dns_free(dns_handle_t dns) {
  (void)dns;
}

static int32_t fake_dns_query(dns_handle_t dns, const char *name, uint32_t dnsclass, uint32_t dnstype,
                              char *buf, uint32_t len, struct sockaddr *from, uint32_t *fromlen) {
  (void)dns;
  (void)name;
  (void)dnsclass;
  (void)dnstype;
  (void)from;
  (void)fromlen;
  if (fake.dns_query_len < 0) return -1;
  if ((uint32_t)fake.dns_query_len > len) return -1;
  memcpy(buf, fake.dns_query_buf, (size_t)fake.dns_query_len);
  return fake.dns_query_len;
}

static int fake_res_ninit(res_state statp) {
  (void)statp;
  return 0;
}

static void fake_res_ndestroy(res_state statp) {
  (void)statp;
}

static int fake_res_nmkquery(res_state statp, int op, const char *dname, int cls, int type,
                             const unsigned char *data, int datalen, const unsigned char *newrr,
                             unsigned char *buf, int buflen) {
  (void)statp;
  (void)op;
  (void)dname;
  (void)cls;
  (void)type;
  (void)data;
  (void)datalen;
  (void)newrr;
  if (buflen < 12) return -1;
  memset(buf, 0, 12);
  return 12;
}

static int fake_res_nsend(res_state statp, const unsigned char *msg, int msglen,
                          unsigned char *ans, int anssiz) {
  (void)statp;
  (void)msg;
  (void)msglen;
  fake.res_nsend_calls++;
  if (fake.res_nsend_len < 0) return -1;
  if (fake.res_nsend_len > anssiz) return -1;
  memcpy(ans, fake.res_nsend_buf, (size_t)fake.res_nsend_len);
  return fake.res_nsend_len;
}

static int fake_getaddrinfo(const char *node, const char *service,
                            const struct addrinfo *hints, struct addrinfo **res) {
  (void)node;
  (void)service;
  (void)hints;
  fake.gai_calls++;
  *res = NULL;
  if (fake.gai_ret != 0) return fake.gai_ret;
  struct addrinfo *head = NULL;
  if (fake.gai_has_v6) {
    struct addrinfo *a6 = calloc(1, sizeof *a6);
    a6->ai_family = AF_INET6;
    a6->ai_next = head;
    head = a6;
  }
  if (fake.gai_has_v4) {
    struct addrinfo *a4 = calloc(1, sizeof *a4);
    a4->ai_family = AF_INET;
    a4->ai_next = head;
    head = a4;
  }
  *res = head;
  return 0;
}

static void fake_freeaddrinfo(struct addrinfo *res) {
  while (res) {
    struct addrinfo *next = res->ai_next;
    free(res);
    res = next;
  }
}

int bionic_errno_to_android(int host) { return host; }
void bionic_set_errno(int host) { errno = host; }
void timerfd_closing(int fd) { (void)fd; }
void events_closing(int fd) { (void)fd; }

#undef dns_open
#undef dns_query
#undef dns_free
#undef res_ninit
#undef res_nmkquery
#undef res_nsend
#undef res_ndestroy
#undef getaddrinfo
#undef freeaddrinfo
#define dns_open fake_dns_open
#define dns_query fake_dns_query
#define dns_free fake_dns_free
#define res_ninit fake_res_ninit
#define res_nmkquery fake_res_nmkquery
#define res_nsend fake_res_nsend
#define res_ndestroy fake_res_ndestroy
#define getaddrinfo fake_getaddrinfo
#define freeaddrinfo fake_freeaddrinfo

#include "../../native/bionic_net.c"

static int make_reply(uint8_t *buf, int qr, int rcode, int ancount, int total_len) {
  memset(buf, 0, (size_t)total_len);
  buf[0] = 0x12;
  buf[1] = 0x34;
  buf[2] = (uint8_t)((qr ? 0x80 : 0x00) | 0x01);
  buf[3] = (uint8_t)(0x80 | (rcode & 0x0f));
  buf[5] = 1;  // QDCOUNT=1
  buf[7] = (uint8_t)ancount;
  return total_len;
}

static int wait_and_read(int fd, int *rcode, uint8_t *ans, size_t anslen) {
  struct pollfd pfd = {.fd = fd, .events = POLLIN};
  if (poll(&pfd, 1, 5000) <= 0) return -999;
  int n = net_android_res_nresult(fd, rcode, ans, anslen);
  if (fcntl(fd, F_GETFD) != -1) return -998;
  return n;
}

int main(void) {
  uint8_t ans[512];
  int rcode;

  // 1. Positive dns_query with QR=0 fixed up, plus -EMSGSIZE sets *rcode before size check.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = make_reply(fake.dns_query_buf, 0, 0, 1, 32);
  int fd = net_android_res_nquery(0, "localhost", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  int n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == 32 && rcode == 0 && (ans[2] & 0x80) != 0);

  fd = net_android_res_nquery(0, "localhost", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, 12);
  CHECK(n == -EMSGSIZE && rcode == 0);

  // Non-zero rcode is also reported on -EMSGSIZE.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 3, 0, 28);
  fake.gai_ret = EAI_NONAME;
  fd = net_android_res_nquery(0, "missing.invalid", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, 12);
  CHECK(n == -EMSGSIZE && rcode == 3);

  // 2. NXDOMAIN: dns_query fails, res_nsend returns rcode=3, getaddrinfo fails -> rcode=3.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 3, 0, 28);
  fake.gai_ret = EAI_NONAME;
  static const uint8_t raw_nx[] = {
      0xab, 0xcd, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      7, 'm', 'i', 's', 's', 'i', 'n', 'g', 7, 'i', 'n', 'v', 'a', 'l', 'i', 'd', 0,
      0x00, 0x01, 0x00, 0x01,
  };
  fd = net_android_res_nsend(0, raw_nx, sizeof raw_nx, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == 28 && rcode == 3 && ans[0] == 0xab && ans[1] == 0xcd && fake.res_nsend_calls == 1 && fake.gai_calls == 1);

  // 3. NODATA via res_nsend (e.g. _dmarc.gmail.com type A): passes NOERROR straight through without getaddrinfo.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 0, 0, 28);
  fake.gai_ret = EAI_NONAME;
  fd = net_android_res_nquery(0, "_dmarc.example.test", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == 28 && rcode == 0 && ans[7] == 0 && fake.res_nsend_calls == 1 && fake.gai_calls == 0);

  // 4. SERVFAIL where macOS res_nsend returns -1 -> -EIO without consulting getaddrinfo (never NXDOMAIN).
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = -1;
  fake.gai_ret = EAI_NONAME;
  fd = net_android_res_nquery(0, "dnssec-failed.test", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == -EIO && fake.res_nsend_calls == 1 && fake.gai_calls == 0);

  // 5. Wire SERVFAIL (rcode=2) from res_nsend -> passed through without getaddrinfo.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 2, 0, 28);
  fake.gai_ret = 0;
  fake.gai_has_v4 = 1;
  fd = net_android_res_nquery(0, "servfail.test", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == 28 && rcode == 2 && fake.res_nsend_calls == 1 && fake.gai_calls == 0);

  // 6. No reply from either resolver when getaddrinfo knows IPv4: A, TXT, SRV, HTTPS, and AAAA all return -EIO
  // (never a cacheable empty NOERROR reply).
  static const int no_reply_types[] = {ns_t_a, ns_t_txt, ns_t_srv, 65 /* HTTPS */, ns_t_aaaa};
  for (size_t i = 0; i < sizeof no_reply_types / sizeof no_reply_types[0]; i++) {
    memset(&fake, 0, sizeof fake);
    fake.dns_query_len = -1;
    fake.res_nsend_len = -1;
    fake.gai_ret = 0;
    fake.gai_has_v4 = 1;
    fd = net_android_res_nquery(0, "live.example.test", ns_c_in, no_reply_types[i], 0);
    CHECK(fd >= 0);
    rcode = -1;
    n = wait_and_read(fd, &rcode, ans, sizeof ans);
    CHECK(n == -EIO && fake.res_nsend_calls == 1 && fake.gai_calls == 0);
  }

  // 7. Failed A lookup for a /etc/hosts name (res_nsend gives NXDOMAIN, getaddrinfo finds IPv4) -> -EIO, neither empty NOERROR nor NXDOMAIN.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 3, 0, 28);
  fake.gai_ret = 0;
  fake.gai_has_v4 = 1;
  fd = net_android_res_nquery(0, "localhost", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == -EIO && fake.res_nsend_calls == 1 && fake.gai_calls == 1);

  // 8. Failed AAAA lookup when res_nsend gives NXDOMAIN and getaddrinfo finds IPv6 -> -EIO, never empty NOERROR or NXDOMAIN.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 3, 0, 28);
  fake.gai_ret = 0;
  fake.gai_has_v6 = 1;
  fd = net_android_res_nquery(0, "localhost", ns_c_in, ns_t_aaaa, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == -EIO && fake.res_nsend_calls == 1 && fake.gai_calls == 1);

  // 9. Failed ANY lookup when res_nsend gives NXDOMAIN and getaddrinfo finds an address -> -EIO, never empty NOERROR or NXDOMAIN.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 3, 0, 28);
  fake.gai_ret = 0;
  fake.gai_has_v4 = 1;
  fd = net_android_res_nquery(0, "localhost", ns_c_in, ns_t_any, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == -EIO && fake.res_nsend_calls == 1 && fake.gai_calls == 1);

  // 10. Non-address query (SRV) on a /etc/hosts name (res_nsend NXDOMAIN, getaddrinfo succeeds) -> synthesized NOERROR/NODATA.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 3, 0, 28);
  fake.gai_ret = 0;
  fake.gai_has_v4 = 1;
  fd = net_android_res_nquery(0, "localhost", ns_c_in, ns_t_srv, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n >= 12 && rcode == 0 && (ans[2] & 0x80) != 0 && ans[6] == 0 && ans[7] == 0);

  // 11. AAAA query on an IPv4-only /etc/hosts name -> synthesized NOERROR/NODATA.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 3, 0, 28);
  fake.gai_ret = 0;
  fake.gai_has_v4 = 1;
  fd = net_android_res_nquery(0, "ipv4only.local", ns_c_in, ns_t_aaaa, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n >= 12 && rcode == 0 && (ans[2] & 0x80) != 0 && ans[6] == 0 && ans[7] == 0);

  // 12. dns_query fails, res_nsend returns a live NOERROR answer -> passed straight through.
  memset(&fake, 0, sizeof fake);
  fake.dns_query_len = -1;
  fake.res_nsend_len = make_reply(fake.res_nsend_buf, 1, 0, 1, 44);
  fd = net_android_res_nquery(0, "example.com", ns_c_in, ns_t_a, 0);
  CHECK(fd >= 0);
  rcode = -1;
  n = wait_and_read(fd, &rcode, ans, sizeof ans);
  CHECK(n == 44 && rcode == 0 && ans[7] == 1 && fake.res_nsend_calls == 1 && fake.gai_calls == 0);

  // 13. Offline mode returns -ENETUNREACH before spawning a worker.
  net_offline = 1;
  CHECK(net_android_res_nquery(0, "example.com", ns_c_in, ns_t_a, 0) == -ENETUNREACH);
  CHECK(net_android_res_nsend(0, raw_nx, sizeof raw_nx, 0) == -ENETUNREACH);
  net_offline = 0;

  puts("dnsfallback: ok");
  return 0;
}
