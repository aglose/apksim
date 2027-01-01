#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define RIGHTS_TIMEOUT_NS 2000000000LL
/* Exceeds XNU's MCLBYTES (2048 B) control mbuf limit so recvmsg never hits XNU's MSG_CTRUNC
 * post-externalize FD leak before our cleanup loop can close every attached descriptor. */
#define RIGHTS_MAX_CMSG_FDS 512

static jint neg_errno(int fallback) {
  int e = errno;
  return e > 0 ? (jint) -e : (jint) -fallback;
}

static int64_t monotonic_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (int64_t) ts.tv_sec * 1000000000LL + (int64_t) ts.tv_nsec;
}

static int set_remaining_timeout(int socket, int optname, int64_t deadline_ns) {
  int64_t now = monotonic_ns();
  int64_t rem_ns = deadline_ns - now;
  if (deadline_ns > 0 && now > 0 && rem_ns <= 0) {
    errno = EAGAIN;
    return -1;
  }
  if (rem_ns <= 0) {
    rem_ns = RIGHTS_TIMEOUT_NS;
  }
  struct timeval tv;
  tv.tv_sec = (time_t) (rem_ns / 1000000000LL);
  tv.tv_usec = (suseconds_t) ((rem_ns % 1000000000LL) / 1000LL);
  if (tv.tv_sec == 0 && tv.tv_usec == 0) {
    tv.tv_usec = 1;
  }
  return setsockopt(socket, SOL_SOCKET, optname, &tv, (socklen_t) sizeof(tv));
}

JNIEXPORT jint JNICALL Java_dev_apksim_Rights_pass(
    JNIEnv *env, jclass cls, jint socket, jint fd, jint tag) {
  (void) env;
  (void) cls;
  if (socket < 0) {
    return -EBADF;
  }
  int stype = 0;
  socklen_t slen = (socklen_t) sizeof(stype);
  if (getsockopt((int) socket, SOL_SOCKET, SO_TYPE, &stype, &slen) != 0) {
    return neg_errno(EBADF);
  }
  if (stype != SOCK_DGRAM) {
    return -EPROTOTYPE;
  }

  int64_t start_ns = monotonic_ns();
  int64_t deadline_ns = start_ns > 0 ? start_ns + RIGHTS_TIMEOUT_NS : 0;

  if (fd >= 0) {
#ifdef SO_NOSIGPIPE
    int one = 1;
    (void) setsockopt((int) socket, SOL_SOCKET, SO_NOSIGPIPE, &one, (socklen_t) sizeof(one));
#endif

    for (;;) {
      if (set_remaining_timeout((int) socket, SO_SNDTIMEO, deadline_ns) != 0) {
        return neg_errno(EAGAIN);
      }
      int32_t wire_tag = (int32_t) tag;
      struct iovec iov = {
        .iov_base = &wire_tag,
        .iov_len = sizeof(wire_tag),
      };
      union {
        struct cmsghdr hdr;
        unsigned char buf[CMSG_SPACE(sizeof(int))];
      } ctrl;
      memset(&ctrl, 0, sizeof(ctrl));

      struct msghdr msg;
      memset(&msg, 0, sizeof(msg));
      msg.msg_iov = &iov;
      msg.msg_iovlen = 1;
      msg.msg_control = ctrl.buf;
      msg.msg_controllen = (socklen_t) sizeof(ctrl.buf);

      struct cmsghdr *cm = CMSG_FIRSTHDR(&msg);
      if (cm == NULL) {
        return -EINVAL;
      }
      cm->cmsg_level = SOL_SOCKET;
      cm->cmsg_type = SCM_RIGHTS;
      cm->cmsg_len = (socklen_t) CMSG_LEN(sizeof(int));
      int send_fd = (int) fd;
      memcpy(CMSG_DATA(cm), &send_fd, sizeof(int));

#ifdef MSG_NOSIGNAL
      ssize_t sent = sendmsg((int) socket, &msg, MSG_NOSIGNAL);
#else
      ssize_t sent = sendmsg((int) socket, &msg, 0);
#endif
      if (sent < 0) {
        if (errno == EINTR) {
          continue;
        }
        return neg_errno(EIO);
      }
      if (sent != (ssize_t) sizeof(wire_tag)) {
        return -EIO;
      }
      return 0;
    }
  }

  for (;;) {
    if (set_remaining_timeout((int) socket, SO_RCVTIMEO, deadline_ns) != 0) {
      return neg_errno(EAGAIN);
    }
    unsigned char payload[sizeof(int32_t) + 1];
    memset(payload, 0, sizeof(payload));
    struct iovec iov = {
      .iov_base = payload,
      .iov_len = sizeof(payload),
    };
    union {
      struct cmsghdr hdr;
      unsigned char buf[CMSG_SPACE(RIGHTS_MAX_CMSG_FDS * sizeof(int))];
    } ctrl;
    memset(&ctrl, 0, sizeof(ctrl));

    struct msghdr msg;
    memset(&msg, 0, sizeof(msg));
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = ctrl.buf;
    msg.msg_controllen = (socklen_t) sizeof(ctrl.buf);

    ssize_t got = recvmsg((int) socket, &msg, 0);
    if (got < 0) {
      if (errno == EINTR) {
        continue;
      }
      return neg_errno(EIO);
    }

    int received_fd = -1;
    int fd_count = 0;
    int bad_cmsg = 0;
    for (struct cmsghdr *cm = CMSG_FIRSTHDR(&msg); cm != NULL; cm = CMSG_NXTHDR(&msg, cm)) {
      if (cm->cmsg_len < (socklen_t) CMSG_LEN(0)) {
        bad_cmsg = 1;
        break;
      }
      if (cm->cmsg_level == SOL_SOCKET && cm->cmsg_type == SCM_RIGHTS) {
        size_t data_len = (size_t) cm->cmsg_len - (size_t) CMSG_LEN(0);
        if (data_len % sizeof(int) != 0) {
          bad_cmsg = 1;
        }
        size_t count = data_len / sizeof(int);
        const unsigned char *data = CMSG_DATA(cm);
        for (size_t i = 0; i < count; i++) {
          int f = -1;
          memcpy(&f, data + i * sizeof(int), sizeof(int));
          if (f >= 0) {
            if (fd_count == 0) {
              received_fd = f;
            } else {
              close(f);
            }
            fd_count++;
          } else {
            bad_cmsg = 1;
          }
        }
      } else {
        bad_cmsg = 1;
      }
    }

    int32_t wire_tag = 0;
    if (got == (ssize_t) sizeof(int32_t)) {
      memcpy(&wire_tag, payload, sizeof(int32_t));
    }
    if (bad_cmsg
        || fd_count != 1
        || received_fd < 0
        || got != (ssize_t) sizeof(int32_t)
        || (msg.msg_flags & (MSG_TRUNC | MSG_CTRUNC)) != 0
        || wire_tag != (int32_t) tag) {
      if (received_fd >= 0) {
        close(received_fd);
      }
      return -EINVAL;
    }

    int flags = fcntl(received_fd, F_GETFD);
    if (flags < 0 || fcntl(received_fd, F_SETFD, flags | FD_CLOEXEC) != 0) {
      jint err = neg_errno(EIO);
      close(received_fd);
      return err;
    }
    return (jint) received_fd;
  }
}
