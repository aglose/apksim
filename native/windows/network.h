// Winsock uses different socket handles, error codes, option values and
// AF_INET6. Never hand an Android pointer to a host address-list function.
static pthread_once_t net_once = PTHREAD_ONCE_INIT;
static int net_status;
static void net_init(void) {
  WSADATA data;
  net_status = WSAStartup(MAKEWORD(2,2), &data);
}
static int net_ready(void) {
  pthread_once(&net_once,net_init);
  return net_status == 0;
}
static int net_error(int wsa) {
  switch (wsa) {
    case 0: return 0;
    case WSAEWOULDBLOCK: return 11;
    case WSAEACCES: return 13;
    case WSAEINVAL: return 22;
    case WSAEINTR: return 4;
    case WSAEMFILE: return 24;
    case WSAENOTSOCK: return 88;
    case WSAEMSGSIZE: return 90;
    case WSAENOPROTOOPT: return 92;
    case WSAEPROTONOSUPPORT: return 93;
    case WSAEOPNOTSUPP: return 95;
    case WSAEAFNOSUPPORT: return 97;
    case WSAEADDRINUSE: return 98;
    case WSAEADDRNOTAVAIL: return 99;
    case WSAENETDOWN: return 100;
    case WSAENETUNREACH: return 101;
    case WSAECONNABORTED: return 103;
    case WSAECONNRESET: return 104;
    case WSAENOBUFS: return 105;
    case WSAEISCONN: return 106;
    case WSAENOTCONN: return 107;
    case WSAETIMEDOUT: return 110;
    case WSAECONNREFUSED: return 111;
    case WSAEHOSTUNREACH: return 113;
    case WSAEALREADY: return 114;
    case WSAEINPROGRESS: return 115;
    default: return EIO;
  }
}
static int net_result(int rc) { return rc < 0 ? failure(net_error(WSAGetLastError())) : rc; }
static int net_family(int family) { return family == 10 ? AF_INET6 : family == 2 ? AF_INET : family == 0 ? AF_UNSPEC : -1; }
static int android_family(int family) { return family == AF_INET6 ? 10 : family; }
typedef struct sockaddr Address;
typedef struct sockaddr_storage AddressStorage;
static int to_host(AddressStorage *dst, const Address *src, unsigned len) {
  if (!src || len < 2 || len > sizeof *dst) return 0;
  memcpy(dst,src,len);
  int family = net_family(src->sa_family);
  if (family < 0) return 0;
  dst->ss_family = family;
  return 1;
}
static void to_android(Address *dst, unsigned *cap, AddressStorage *src, int len) {
  if (!dst || !cap || len < 0 || len > sizeof *src) return;
  src->ss_family = android_family(src->ss_family);
  memcpy(dst,src,min(*cap,(unsigned)len));
  *cap = len;
}
static SOCKET net_handle(int fd) {
  AcquireSRWLockShared(&fd_lock);
  Descriptor *d = descriptor(fd);
  SOCKET s = d && d->kind == NET ? d->socket : INVALID_SOCKET;
  ReleaseSRWLockShared(&fd_lock);
  return s;
}
static int net_fd(SOCKET s, int flags) {
  if (s == INVALID_SOCKET) return net_result(-1);
  u_long nonblock = !!(flags&2048);
  if (ioctlsocket(s,FIONBIO,&nonblock)) {
    int error = net_error(WSAGetLastError());
    closesocket(s);
    return failure(error);
  }
  AcquireSRWLockExclusive(&fd_lock);
  int fd = fd_new(NET,flags);
  if (fd < 0) closesocket(s);
  else descriptor(fd)->socket = s;
  return result(fd_done(fd,0));
}
static int GUEST B(socket)(int family, int type, int protocol) {
  if (!net_ready() || net_family(family) < 0) return failure(97);
  if ((type&15) != SOCK_STREAM && (type&15) != SOCK_DGRAM) return failure(93);
  return net_fd(socket(net_family(family),type&15,protocol), type&~15);
}
static int GUEST B(bind)(int fd, const Address *addr, unsigned n) {
  AddressStorage a;
  if (!to_host(&a,addr,n)) return failure(EINVAL);
  return net_result(bind(net_handle(fd),(Address *)&a,n));
}
static int GUEST B(connect)(int fd, const Address *addr, unsigned n) {
  AddressStorage a;
  if (!to_host(&a,addr,n)) return failure(EINVAL);
  int rc = net_result(connect(net_handle(fd),(Address *)&a,n));
  return rc < 0 && guest_errno == 11 ? failure(115) : rc;
}
static int GUEST B(listen)(int fd,int backlog) { return net_result(listen(net_handle(fd),backlog)); }
static int GUEST B(shutdown)(int fd,int how) { return net_result(shutdown(net_handle(fd),how)); }
static int GUEST B(accept4)(int fd,Address *addr,unsigned *size,int flags) {
  AddressStorage a;
  int len = sizeof a;
  SOCKET s = accept(net_handle(fd),(Address *)&a,&len);
  if (s != INVALID_SOCKET) to_android(addr,size,&a,len);
  return net_fd(s,flags);
}
static int socket_name(int fd,Address *addr,unsigned *size,int peer) {
  AddressStorage a;
  int len = sizeof a;
  SOCKET s = net_handle(fd);
  int rc = peer ? getpeername(s,(Address *)&a,&len) : getsockname(s,(Address *)&a,&len);
  if (!rc) to_android(addr,size,&a,len);
  return net_result(rc);
}
static int GUEST B(getpeername)(int fd,Address *addr,unsigned *size) { return socket_name(fd,addr,size,1); }
static int GUEST B(getsockname)(int fd,Address *addr,unsigned *size) { return socket_name(fd,addr,size,0); }
static int socket_option(int *level,int opt) {
  if (*level == 1) {
    *level = SOL_SOCKET;
    switch (opt) {
      case 2: return SO_REUSEADDR;
      case 3: return SO_TYPE;
      case 4: return SO_ERROR;
      case 6: return SO_BROADCAST;
      case 7: return SO_SNDBUF;
      case 8: return SO_RCVBUF;
      case 9: return SO_KEEPALIVE;

    }
  } else if (*level == IPPROTO_IP) {
    switch (opt) {
      case 2: return IP_TTL;
      case 32: return IP_MULTICAST_IF;
      case 33: return IP_MULTICAST_TTL;
      case 34: return IP_MULTICAST_LOOP;
      case 35: return IP_ADD_MEMBERSHIP;
      case 36: return IP_DROP_MEMBERSHIP;
    }
  } else if (*level == IPPROTO_IPV6) {
    switch (opt) {
      case 17: return IPV6_MULTICAST_IF;
      case 18: return IPV6_MULTICAST_HOPS;
      case 19: return IPV6_MULTICAST_LOOP;
      case 20: return IPV6_ADD_MEMBERSHIP;
      case 21: return IPV6_DROP_MEMBERSHIP;
      case 26: return IPV6_V6ONLY;
    }
  } else if (*level == IPPROTO_TCP && opt == 1) return TCP_NODELAY;
  return -1;
}
static int GUEST B(setsockopt)(int fd,int level,int option,const void *value,int size) {
  int opt = socket_option(&level,option);
  if (opt < 0) return failure(92);
  if (level == IPPROTO_IP && (option == 35 || option == 36) && size == 12) size = 8;
  if (level == IPPROTO_IP && option == 32 && size == 12) { value = (char *)value+4; size = 4; }
  DWORD large;
  if (level == IPPROTO_IP && size == 1) { large = *(unsigned char *)value; value = &large; size = 4; }
  return net_result(setsockopt(net_handle(fd),level,opt,value,size));
}
static int GUEST B(getsockopt)(int fd,int level,int option,void *value,int *size) {
  int opt = socket_option(&level,option);
  if (opt < 0) return failure(92);
  int rc = getsockopt(net_handle(fd),level,opt,value,size);
  if (!rc && level == SOL_SOCKET && opt == SO_ERROR && *size == 4) *(int *)value = net_error(*(int *)value);
  return net_result(rc);
}
static int GUEST B(ioctl)(int fd, unsigned op, u_long *value) {
  if (op != 0x541b && op != 0x5421) return failure(25);
  return net_result(ioctlsocket(net_handle(fd),op == 0x541b ? FIONREAD : FIONBIO,value));
}
static int64_t GUEST B(sendto)(int fd,const void *p,size_t n,int flags,const Address *addr,unsigned len) {
  AddressStorage a;
  if (addr && !to_host(&a,addr,len)) return failure(EINVAL);
  SOCKET s = net_handle(fd);
  if (s == INVALID_SOCKET && !addr) return b_write(fd,p,n);
  int rc = sendto(s,p,min(n,INT_MAX),flags&7,addr ? (Address *)&a : NULL,addr ? len : 0);
  int error = rc < 0 ? net_error(WSAGetLastError()) : 0;
  net_written(fd,s,error,rc < (int)min(n,INT_MAX));
  return error ? failure(error) : rc;
}
static int64_t GUEST B(recvfrom)(int fd,void *p,size_t n,int flags,Address *addr,unsigned *size) {
  AddressStorage a;
  int len = sizeof a;
  SOCKET s = net_handle(fd);
  if (s == INVALID_SOCKET && !addr) return b_read(fd,p,n);
  int rc = recvfrom(s,p,min(n,INT_MAX),flags&7,addr ? (Address *)&a : NULL,addr ? &len : NULL);
  int error = rc < 0 ? net_error(WSAGetLastError()) : 0;
  if (!(flags & MSG_PEEK) && rc != 0) net_consumed(fd,s,error,rc < (int)min(n,INT_MAX));
  if (rc >= 0) to_android(addr,size,&a,len);
  return error ? failure(error) : rc;
}
static int64_t GUEST B(send)(int fd,const void *p,size_t n,int flags) { return b_sendto(fd,p,n,flags,NULL,0); }
static int64_t GUEST B(recv)(int fd,void *p,size_t n,int flags) { return b_recvfrom(fd,p,n,flags,NULL,NULL); }
static int GUEST B(inet_pton)(int family,const char *src,void *dst) { return net_result(inet_pton(net_family(family),src,dst)); }
static const char *GUEST B(inet_ntop)(int family,const void *src,char *dst,unsigned size) {
  const char *rc = inet_ntop(net_family(family),src,dst,size);
  if (!rc) net_result(-1);
  return rc;
}
static int GUEST B(gethostname)(char *s,size_t n) { return net_ready() ? net_result(gethostname(s,min(n,INT_MAX))) : failure(EIO); }
static unsigned GUEST B(if_nametoindex)(const char *s) { return if_nametoindex(s); }
typedef struct { void *base; size_t length; } IoVec;
static int64_t GUEST B(writev)(int fd, IoVec *v, int count) {
  int64_t total = 0;
  for (int i=0; i<count; i++) {
    int64_t n = b_write(fd,v[i].base,v[i].length);
    if (n < 0) return total ? total : -1;
    total += n;
    if (n < v[i].length) break;
  }
  return total;
}

// Bionic places the canonical name before the address. The pointed-to
// data is copied so the Winsock list can be released immediately.
typedef struct AndroidAddr {
  int flags, family, type, protocol;
  unsigned length;
  char *canon;
  Address *addr;
  struct AndroidAddr *next;
  AddressStorage storage;
} AndroidAddr;
static void GUEST B(freeaddrinfo)(AndroidAddr *a) {
  while (a) {
    AndroidAddr *next = a->next;
    free(a->canon);
    free(a);
    a = next;
  }
}
static int lookup_error(int error) {
  switch (error) {
    case 0: return 0;
    case EAI_AGAIN: return 2;
    case EAI_BADFLAGS: return 3;
    case EAI_FAMILY: return 5;
    case EAI_MEMORY: return 6;
    case EAI_NONAME: return 8;
    case EAI_SERVICE: return 9;
    case EAI_SOCKTYPE: return 10;
    default: return 4;
  }
}
static const char *GUEST B(gai_strerror)(int e) {
  static const char *errors[] = {"Success","Address family","Temporary failure","Invalid flags","Lookup failure",
    "Unsupported address family","Out of memory","No address","Unknown host","Unknown service","Bad socket type"};
  return (unsigned)e < sizeof errors/sizeof *errors ? errors[e] : "Address lookup failed";
}
static int GUEST B(getaddrinfo)(const char *name,const char *service,AndroidAddr *h,AndroidAddr **out) {
  *out = NULL;
  if (!net_ready()) return 4;
  struct addrinfo hint = {0}, *list = NULL;
  if (h) {
    hint.ai_family = net_family(h->family);
    hint.ai_socktype = h->type;
    hint.ai_protocol = h->protocol;
    hint.ai_flags = h->flags & 7;
    if (h->flags&8) hint.ai_flags |= AI_NUMERICSERV;
    if (h->flags&256) hint.ai_flags |= AI_ALL;
    if (h->flags&1024) hint.ai_flags |= AI_ADDRCONFIG;
    if (h->flags&2048) hint.ai_flags |= AI_V4MAPPED;
  }
  int rc = getaddrinfo(name,service,h ? &hint : NULL,&list);
  if (rc) return lookup_error(rc);
  AndroidAddr **tail = out;
  for (struct addrinfo *a=list; a; a=a->ai_next) {
    if (!a->ai_addr || a->ai_addrlen > sizeof(AddressStorage)) continue;
    AndroidAddr *item = calloc(1,sizeof *item);
    if (!item) { b_freeaddrinfo(*out); *out=NULL; freeaddrinfo(list); return 6; }
    item->family = android_family(a->ai_family);
    item->type = a->ai_socktype;
    item->protocol = a->ai_protocol;
    item->length = a->ai_addrlen;
    item->addr = (Address *)&item->storage;
    memcpy(item->addr,a->ai_addr,item->length);
    item->addr->sa_family = item->family;
    if (a->ai_canonname) item->canon = _strdup(a->ai_canonname);
    *tail = item;
    tail = &item->next;
  }
  freeaddrinfo(list);
  return *out ? 0 : 7;
}
static int GUEST B(getnameinfo)(Address *addr,unsigned n,char *host,unsigned nh,char *serv,unsigned ns,int flags) {
  AddressStorage tmp;
  if (!net_ready() || !to_host(&tmp,addr,n)) return 5;
  return lookup_error(getnameinfo((Address *)&tmp,n,host,nh,serv,ns,flags&31));
}
typedef struct AndroidIf {
  struct AndroidIf *next;
  char *name;
  unsigned flags;
  Address *addr, *mask, *destination;
  void *data;
  AddressStorage storage, mask_storage;
  char label[IF_MAX_STRING_SIZE+1];
} AndroidIf;
static void GUEST B(freeifaddrs)(AndroidIf *p) {
  while (p) { AndroidIf *next = p->next; free(p); p = next; }
}
// Some Windows network providers expose the IPv4 table but no complete
// adapter inventory. Preserve its addresses, masks and interface indices.
static int ipv4_interfaces(AndroidIf **out) {
  ULONG bytes = 0;
  DWORD rc = GetIpAddrTable(NULL,&bytes,FALSE);
  if (rc == ERROR_NO_DATA) return 0;
  if (rc != ERROR_INSUFFICIENT_BUFFER) return failure(EIO);
  MIB_IPADDRTABLE *table = malloc(bytes);
  if (!table) return failure(ENOMEM);
  rc = GetIpAddrTable(table,&bytes,FALSE);
  if (rc) { free(table); return rc == ERROR_NO_DATA ? 0 : failure(EIO); }
  for (DWORD i=0; i<table->dwNumEntries; i++) {
    MIB_IPADDRROW *row = &table->table[i];
    if (!row->dwAddr) continue;
    AndroidIf *item = calloc(1,sizeof *item);
    if (!item) { free(table); b_freeifaddrs(*out); *out = NULL; return failure(ENOMEM); }
    item->name = item->label;
    if (!if_indextoname(row->dwIndex,item->label)) snprintf(item->label,sizeof item->label,"net%lu",row->dwIndex);
    item->flags = 65 | ((ntohl(row->dwAddr)>>24) == 127 ? 8 : 4098);
    item->addr = (Address *)&item->storage;
    item->mask = (Address *)&item->mask_storage;
    item->addr->sa_family = item->mask->sa_family = AF_INET;
    ((struct sockaddr_in *)item->addr)->sin_addr.s_addr = row->dwAddr;
    ((struct sockaddr_in *)item->mask)->sin_addr.s_addr = row->dwMask;
    item->next = *out;
    *out = item;
  }
  free(table);
  return 0;
}
static int GUEST B(getifaddrs)(AndroidIf **out) {
  *out = NULL;
  if (!net_ready()) return failure(EIO);
  ULONG size = 16384, rc = ERROR_BUFFER_OVERFLOW;
  IP_ADAPTER_ADDRESSES *list = NULL;
  for (int retry=0; retry<3 && rc==ERROR_BUFFER_OVERFLOW; retry++) {
    free(list);
    list = malloc(size);
    if (!list) return failure(ENOMEM);
    rc = GetAdaptersAddresses(AF_UNSPEC,GAA_FLAG_INCLUDE_PREFIX,NULL,list,&size);
  }
  if (rc) { free(list); return rc == ERROR_NO_DATA ? 0 : ipv4_interfaces(out); }
  AndroidIf **tail = out;
  for (IP_ADAPTER_ADDRESSES *a=list; a; a=a->Next) {
    for (IP_ADAPTER_UNICAST_ADDRESS *u=a->FirstUnicastAddress; u; u=u->Next) {
      Address *src = u->Address.lpSockaddr;
      unsigned bytes = u->Address.iSockaddrLength;
      if (!src || bytes > sizeof(AddressStorage) || (src->sa_family != AF_INET && src->sa_family != AF_INET6)) continue;
      AndroidIf *item = calloc(1,sizeof *item);
      if (!item) { free(list); b_freeifaddrs(*out); *out = NULL; return failure(ENOMEM); }
      item->name = item->label;
      if (!if_indextoname(a->IfIndex,item->label)) snprintf(item->label,sizeof item->label,"net%lu",a->IfIndex);
      item->flags = (a->OperStatus == IfOperStatusUp ? 65 : 0) | (a->IfType == IF_TYPE_SOFTWARE_LOOPBACK ? 8 : 2)
                    | ((a->Flags&IP_ADAPTER_NO_MULTICAST) ? 0 : 4096);
      item->addr = (Address *)&item->storage;
      item->mask = (Address *)&item->mask_storage;
      memcpy(item->addr,src,bytes);
      item->addr->sa_family = item->mask->sa_family = android_family(src->sa_family);
      int ipv4 = src->sa_family == AF_INET;
      unsigned char *mask = (unsigned char *)item->mask + (ipv4 ? 4 : 8);
      for (int bit=0; bit<u->OnLinkPrefixLength && bit<(ipv4 ? 32 : 128); bit++) mask[bit/8] |= 128 >> (bit%8);
      *tail = item;
      tail = &item->next;
    }
  }
  free(list);
  return 0;
}

// Linux x86_64 msghdr has size_t counts. A single Winsock scatter/gather
// operation keeps datagrams intact. Do not silently discard ancillary rights.
typedef struct {
  Address *name;
  unsigned name_len;
  IoVec *iov;
  size_t count;
  void *control;
  size_t control_len;
  int flags;
} AndroidMessage;
static int64_t message_io(int fd, AndroidMessage *m, int flags, int writing) {
  if (!m || !m->count || m->count > 1024 || !m->iov) return failure(EINVAL);
  if (writing && m->control_len) return failure(95);
  AddressStorage addr;
  int len = sizeof addr;
  if (writing && m->name && !to_host(&addr,m->name,m->name_len)) return failure(EINVAL);
  SOCKET s = net_handle(fd);
  if (s == INVALID_SOCKET) return failure(88);
  WSABUF *buffers = calloc(m->count,sizeof *buffers);
  if (!buffers) return failure(ENOMEM);
  uint64_t capacity = 0;
  for (size_t i=0; i<m->count; i++) {
    if (m->iov[i].length > UINT32_MAX) { free(buffers); return failure(90); }
    buffers[i].buf = m->iov[i].base;
    buffers[i].len = m->iov[i].length;
    capacity += buffers[i].len;
  }
  DWORD bytes = 0, options = flags&7;
  Address *name = m->name ? (Address *)&addr : NULL;
  int rc = writing ? WSASendTo(s,buffers,m->count,&bytes,options,name,name ? m->name_len : 0,NULL,NULL)
                   : WSARecvFrom(s,buffers,m->count,&bytes,&options,name,name ? &len : NULL,NULL,NULL);
  int error = rc ? net_error(WSAGetLastError()) : 0;
  free(buffers);
  if (writing) net_written(fd,s,error,bytes < capacity);
  else if (!(flags & MSG_PEEK) && (bytes || error)) net_consumed(fd,s,error,bytes < capacity);
  if (error) return failure(error);
  if (!writing) {
    to_android(m->name,&m->name_len,&addr,len);
    m->control_len = 0;
    m->flags = options & MSG_OOB;
  }
  return bytes;
}
static int64_t GUEST B(sendmsg)(int fd, AndroidMessage *m, int flags) { return message_io(fd,m,flags,1); }
static int64_t GUEST B(recvmsg)(int fd, AndroidMessage *m, int flags) { return message_io(fd,m,flags,0); }
static void *GUEST B(__cmsg_nxthdr)(AndroidMessage *m, size_t *current) {
  size_t pos = (uintptr_t)current - (uintptr_t)m->control;
  if (pos > m->control_len || m->control_len-pos < 16 || *current < 16 || *current > SIZE_MAX-7) return NULL;
  size_t step = (*current+7)&~(size_t)7;
  if (step > m->control_len-pos-16) return NULL;
  return (char *)current+step;
}
