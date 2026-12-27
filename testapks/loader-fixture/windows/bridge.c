// Freestanding Android x86_64 ABI probe. No glibc dependency or host start files.
#include <jni.h>
#include <stdint.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <netinet/in.h>
#include <sys/timerfd.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>

extern int *__errno(void);

extern void *eglGetProcAddress(const char *);
extern void glClear(unsigned);
extern void glReadPixels(int,int,int,int,unsigned,unsigned,void *);

JNIEXPORT jdouble JNICALL Java_dev_apksim_backfixture_Main_bridge(
    JNIEnv *env, jclass cls, jfloat a, jdouble b, jint c, jlong d, jfloat e, jint f, jint g, jint h,
    jdouble i, jdouble j, jdouble k, jdouble l, jdouble m, jdouble n) {
  // More than four SysV integer and eight vector arguments after JNIEnv and jclass.
  if (a != .25f || b != .5 || c != 3 || d != 0x100000004LL || e != .75f || f != 6 || g != 7 || h != 8 ||
      i != 9 || j != 10 || k != 11 || l != 12 || m != 13 || n != 14) return -1;
  jmethodID callback = (*env)->GetStaticMethodID(env,cls,"callback","(FDJI)D");
  if (!callback) return -2;
  double result = (*env)->CallStaticDoubleMethod(env,cls,callback,a,b,d,h);
  if ((*env)->ExceptionCheck(env)) return -3;

  // Dart JNI passes a slash-separated name to the application's ClassLoader.
  jclass type = (*env)->FindClass(env,"java/lang/Class");
  jmethodID loaderId = (*env)->GetMethodID(env,type,"getClassLoader","()Ljava/lang/ClassLoader;");
  jobject loader = (*env)->CallObjectMethod(env,cls,loaderId);
  jmethodID load = (*env)->GetMethodID(env,(*env)->GetObjectClass(env,loader),"loadClass","(Ljava/lang/String;)Ljava/lang/Class;");
  jvalue name = {.l=(*env)->NewStringUTF(env,"dev/apksim/backfixture/Main")};
  jobject loaded = (*env)->CallObjectMethodA(env,loader,load,&name);
  if ((*env)->ExceptionCheck(env) || !(*env)->IsSameObject(env,loaded,cls)) return -15;

  if (close(AT_FDCWD) != -1 || *__errno() != EBADF) return -26;
  struct pollfd rng = { .fd = open("/dev/random",O_RDONLY), .events = POLLIN };
  if (rng.fd < 0 || poll(&rng,1,0) != 1 || !(rng.revents & POLLIN) || close(rng.fd)) return -27;
  int random_fd = open("/dev/urandom",O_RDONLY);
  unsigned char bytes[32];
  if (random_fd < 0 || read(random_fd,bytes,sizeof bytes) != sizeof bytes || close(random_fd)) return -28;

  int pair[2];
  if (socketpair(AF_UNIX,SOCK_STREAM|SOCK_NONBLOCK,0,pair)) return -4;
  int ep = epoll_create1(EPOLL_CLOEXEC);
  int copy = dup(ep);
  close(ep);
  struct epoll_event event = {.events = EPOLLIN, .data.u64 = 0x100000005ULL}, out;
  if (epoll_ctl(copy,EPOLL_CTL_ADD,pair[0],&event) || write(pair[1],"abc",3) != 3) return -5;
  char buf[16];
  if (epoll_wait(copy,&out,1,1000) != 1 || out.data.u64 != event.data.u64 ||
      read(pair[0],buf,sizeof buf) != 3 || buf[2] != 'c') return -6;
  close(pair[0]);
  close(pair[1]);
  int timer = timerfd_create(CLOCK_MONOTONIC,TFD_NONBLOCK);
  struct itimerspec time = {.it_value.tv_nsec = 2000000};
  uint64_t ticks;
  if (epoll_ctl(copy,EPOLL_CTL_ADD,timer,&event) || timerfd_settime(timer,0,&time,NULL) ||
      epoll_wait(copy,&out,1,1000) != 1 || read(timer,&ticks,8) != 8 || ticks != 1) return -7;
  close(timer);
  int udp = socket(AF_INET,SOCK_DGRAM|SOCK_NONBLOCK,0);
  struct sockaddr_in addr = {.sin_family=AF_INET,.sin_addr.s_addr=0x0100007f}; // loopback, ephemeral port
  socklen_t length = sizeof addr;
  if (udp < 0 || bind(udp,(struct sockaddr *)&addr,length) ||
      getsockname(udp,(struct sockaddr *)&addr,&length)) return -11;
  if (epoll_ctl(copy,EPOLL_CTL_ADD,udp,&event) ||
      sendto(udp,"ping",4,0,(struct sockaddr *)&addr,length) != 4 ||
      epoll_wait(copy,&out,1,1000) != 1 ||
      recvfrom(udp,buf,sizeof buf,0,NULL,NULL) != 4 || buf[3] != 'g') return -12;
  close(udp);
  int server = socket(AF_INET,SOCK_STREAM,0), client = socket(AF_INET,SOCK_STREAM,0);
  addr.sin_port = 0;
  length = sizeof addr;
  if (server < 0 || client < 0 || bind(server,(struct sockaddr *)&addr,length) || listen(server,1) ||
      getsockname(server,(struct sockaddr *)&addr,&length) || connect(client,(struct sockaddr *)&addr,length)) return -13;
  int peer = syscall(SYS_accept4,server,NULL,NULL,SOCK_CLOEXEC);
  if (peer < 0 || write(client,"ok",2) != 2 || read(peer,buf,sizeof buf) != 2 || buf[1] != 'k') return -14;
  event.events = EPOLLET | EPOLLIN;
  if (epoll_ctl(copy,EPOLL_CTL_ADD,peer,&event)) return -16;
  // Drain and refill between waits. The next byte must produce a new edge.
  for (int n = 0; n < 3; n++) {
    if (write(client,"z",1)!=1 || epoll_wait(copy,&out,1,1200)!=1 || !(out.events&EPOLLIN)) return -17-n;
    if (read(peer,buf,1)!=1 || buf[0]!='z') return -20;
  }
  // Fill and drain between epoll samples. The blocked sender needs exactly
  // one new EPOLLOUT even if both samples see a writable socket.
  event.events = EPOLLET | EPOLLOUT;
  int size = 8192;
  if (epoll_ctl(copy,EPOLL_CTL_DEL,peer,NULL) ||
      setsockopt(client,SOL_SOCKET,SO_SNDBUF,&size,sizeof size) ||
      fcntl(client,F_SETFL,O_NONBLOCK) || epoll_ctl(copy,EPOLL_CTL_ADD,client,&event) ||
      epoll_wait(copy,&out,1,1000)!=1 || out.events!=EPOLLOUT) return -29;
  static char block[16384];
  int pending = 0;
  for (;;) {
    int count = write(client,block,sizeof block);
    if (count < 0 && *__errno() == EAGAIN) break;
    if (count <= 0 || (pending += count) > 16*1024*1024) return -30;
  }
  if (!pending) return -31;
  while (pending) {
    int count = read(peer,block,sizeof block);
    if (count <= 0) return -32;
    pending -= count;
  }
  if (epoll_wait(copy,&out,1,1200)!=1 || out.events!=EPOLLOUT ||
      epoll_wait(copy,&out,1,0)!=0) return -33;
  event.events = EPOLLET | EPOLLIN;
  close(peer);
  close(client);
  close(server);
  // An eventfd wake does not require the previous count to be read. A
  // second write must wake EPOLLET again without spinning between writes.
  int wake = eventfd(0,EFD_NONBLOCK);
  if (wake < 0 || epoll_ctl(copy,EPOLL_CTL_ADD,wake,&event)) return -21;
  uint64_t one = 1;
  for (int n=0; n<3; n++) {
    if (write(wake,&one,8) != 8 || epoll_wait(copy,&out,1,0) != 1 ||
        out.events != EPOLLIN || out.data.u64 != event.data.u64 ||
        epoll_wait(copy,&out,1,0) != 0) return -22-n;
  }
  if (read(wake,&ticks,8) != 8 || ticks != 3) return -25;
  close(wake);
  close(copy);

  void (*color)(float,float,float,float) = eglGetProcAddress("glClearColor");
  if (!color || eglGetProcAddress("glAbsolutelyUnknown")) return -8;
  color(0,1,0,1);
  glClear(0x4000);
  uint8_t pixel[4] = {0};
  glReadPixels(0,0,1,1,0x1908,0x1401,pixel);
  if (pixel[0] || pixel[1] != 255 || pixel[2] || pixel[3] != 255) return -9;
  return result;
}

#include <sys/file.h>
#include <sys/mman.h>

JNIEXPORT jint JNICALL Java_dev_apksim_backfixture_Main_sharedFile(JNIEnv *env, jclass cls, jstring path) {
  const char *name = (*env)->GetStringUTFChars(env,path,NULL);
  if (!name) return -1;
  int fd = open(name,O_RDWR|O_CREAT|O_TRUNC,0600);
  (*env)->ReleaseStringUTFChars(env,path,name);
  if (fd < 0) return -2;
  if (ftruncate(fd,8192)) return -6;
  if (flock(fd,LOCK_EX|LOCK_NB)) return -7;
  char *p = mmap(NULL,4096,PROT_READ|PROT_WRITE,MAP_SHARED,fd,4096);
  if (p == MAP_FAILED) return -3;
  p[33] = 'q';
  if (msync(p,4096,MS_SYNC) || munmap(p,4096) || flock(fd,LOCK_UN)) return -4;
  char value;
  if (pread(fd,&value,1,4096+33) != 1 || value != 'q') return -5;
  return close(fd);
}

// The Java stream read one byte before detaching and has since closed.
// A reopened path starts at the wrong offset. Text mode consumes CRLF and ^Z.
JNIEXPORT jint JNICALL Java_dev_apksim_backfixture_Main_readDetached(JNIEnv *env, jclass cls, jint fd) {
  uint8_t bytes[6];
  int ok = read(fd,bytes,sizeof bytes) == 5 && bytes[0] == 13 && bytes[1] == 10 &&
           bytes[2] == 26 && bytes[3] == 0 && bytes[4] == 255;
  return close(fd) || !ok;
}
