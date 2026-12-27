static char android_streams[3][152];
static void *standard[3] = {android_streams[0], android_streams[1], android_streams[2]};
static FILE *stream(FILE *f) {
  if ((uintptr_t)f - (uintptr_t)android_streams < sizeof android_streams)
    return f == standard[0] ? stdin : f == standard[1] ? stdout : stderr;
  return f;
}
static FILE *GUEST B(fopen)(const char *path, const char *mode) {
  char clean[12] = {0};
  int j = 0;
  for (int i=0; mode[i] && j<10; i++) if (strchr("rwa+", mode[i])) clean[j++] = mode[i];
  clean[j] = 'b';
  char translated[4096];
  FILE *f = fopen(device_path(path,translated),clean);
  if (!f) failure(errno);
  return f;
}
static FILE *GUEST B(fdopen)(int fd, const char *mode) { return _fdopen(fd,mode); }
static int GUEST B(fileno)(FILE *f) { return _fileno(stream(f)); }
static int GUEST B(fclose)(FILE *f) { return fclose(stream(f)); }
static int GUEST B(ferror)(FILE *f) { return ferror(stream(f)); }
static int GUEST B(feof)(FILE *f) { return feof(stream(f)); }
static int GUEST B(fflush)(FILE *f) { return fflush(stream(f)); }
static int GUEST B(fgetc)(FILE *f) { return fgetc(stream(f)); }
static int GUEST B(getwc)(FILE *f) { return fgetwc(stream(f)); }
static char *GUEST B(fgets)(char *s, int n, FILE *f) { return fgets(s,n,stream(f)); }
static int GUEST B(fputc)(int c, FILE *f) { return fputc(c,stream(f)); }
static int GUEST B(fputwc)(int c, FILE *f) { return fputwc(c,stream(f)); }
static int GUEST B(ungetc)(int c, FILE *f) { return ungetc(c,stream(f)); }
static int GUEST B(ungetwc)(int c, FILE *f) { return ungetwc(c,stream(f)); }
static int GUEST B(fputs)(const char *s, FILE *f) { return fputs(s,stream(f)); }
static int GUEST B(puts)(const char *s) { return puts(s); }
static void GUEST B(perror)(const char *s) { perror(s); }
static void GUEST B(rewind)(FILE *f) { rewind(stream(f)); }
static void GUEST B(setbuf)(FILE *f, char *buf) { setbuf(stream(f),buf); }
static int GUEST B(fseek)(FILE *f, int64_t off, int whence) { return _fseeki64(stream(f),off,whence); }
static int64_t GUEST B(ftell)(FILE *f) { return _ftelli64(stream(f)); }
static size_t GUEST B(fread)(void *p, size_t len, size_t n, FILE *f) { return fread(p,len,n,stream(f)); }
static size_t GUEST B(fwrite)(const void *p, size_t len, size_t n, FILE *f) { return fwrite(p,len,n,stream(f)); }
static size_t GUEST B(__fwrite_chk)(const void *p, size_t len, size_t n, FILE *f, size_t cap) {
  if (len) check_size(n, cap / len);
  return b_fwrite(p,len,n,f);
}

// SysV variadic arguments come from two register banks plus the stack. The
// Windows CRT expects consecutive eight-byte slots and its long is 32 bits.
typedef __builtin_sysv_va_list GuestArgs;
typedef struct { char fmt[4096]; uintptr_t arg[128]; } Formatted;
static int format_args(Formatted *out, const char *s, GuestArgs va, int scan) {
  char *p = out->fmt, *end = p + sizeof out->fmt - 4;
  unsigned n = 0;
  while (*s) {
    if (p >= end || n >= 125) return -1;
    *p++ = *s;
    if (*s++ != '%') continue;
    if (*s == '%') { *p++ = *s++; continue; }
    int skip = 0;
    while (*s && strchr("-+ #0.'123456789*", *s)) {
      if (p >= end || n >= 127) return -1;
      if (*s == '*') {
        if (scan) skip = 1;
        else out->arg[n++] = __builtin_va_arg(va,int);
      }
      *p++ = *s++;
    }
    if (!*s || *s == '$') return -1;
    if (*s == 'l' || *s == 'z' || *s == 't' || *s == 'j') {
      if (*s++ == 'l' && *s == 'l') s++;
      if (*s && strchr("diuxXon",*s)) { *p++ = 'l'; *p++ = 'l'; }
      else *p++ = 'l';
    } else if (*s == 'h') {
      *p++ = *s++;
      if (*s == 'h') *p++ = *s++;
    }
    if (!*s || *s == 'L') return -1;
    if (!skip) {
      if (!scan && strchr("gGfFeEaA", *s)) {
        double d = __builtin_va_arg(va, double);
        memcpy(&out->arg[n++], &d, 8);
      } else out->arg[n++] = __builtin_va_arg(va, uintptr_t);
    }
    if (scan && *s == '[') {
      *p++ = *s++;
      if (*s == '^') *p++ = *s++;
      if (*s == ']') *p++ = *s++;
      while (*s && *s != ']') { if (p >= end) return -1; *p++ = *s++; }
      if (!*s) return -1;
    }
    *p++ = *s++;
  }
  *p = 0;
  return 0;
}
#define ARGS(last, call) do { GuestArgs va; __builtin_sysv_va_start(va,last); int r = (call); __builtin_sysv_va_end(va); return r; } while (0)
static int GUEST B(vsnprintf)(char *s, size_t n, const char *fmt, GuestArgs va) {
  Formatted a;
  if (format_args(&a,fmt,va,0)) { if (n) *s = 0; return -1; }
  return vsnprintf(s,n,a.fmt,(va_list)a.arg);
}
static int GUEST B(__vsnprintf_chk)(char *s, size_t n, int flags, size_t cap, const char *fmt, GuestArgs va) {
  check_size(n,cap);
  return b_vsnprintf(s,n,fmt,va);
}
static int GUEST B(vsprintf)(char *s, const char *fmt, GuestArgs va) { return b_vsnprintf(s, INT_MAX, fmt, va); }
static int GUEST B(snprintf)(char *s, size_t n, const char *fmt, ...) { ARGS(fmt,b_vsnprintf(s,n,fmt,va)); }
static int GUEST B(sprintf)(char *s, const char *fmt, ...) { ARGS(fmt,b_vsprintf(s,fmt,va)); }
static int GUEST B(vasprintf)(char **s, const char *fmt, GuestArgs va) {
  Formatted a;
  if (format_args(&a,fmt,va,0)) return -1;
  int n = vsnprintf(NULL,0,a.fmt,(va_list)a.arg);
  if (n < 0 || !(*s = b_malloc((size_t)n + 1))) return -1;
  return vsnprintf(*s,(size_t)n+1,a.fmt,(va_list)a.arg);
}
static int GUEST B(asprintf)(char **s, const char *fmt, ...) { ARGS(fmt,b_vasprintf(s,fmt,va)); }
static int GUEST B(vfprintf)(FILE *f, const char *fmt, GuestArgs va) {
  Formatted a;
  return format_args(&a,fmt,va,0) ? -1 : vfprintf(stream(f),a.fmt,(va_list)a.arg);
}
static int GUEST B(fprintf)(FILE *f, const char *fmt, ...) { ARGS(fmt,b_vfprintf(f,fmt,va)); }
static int GUEST B(printf)(const char *fmt, ...) { ARGS(fmt,b_vfprintf(stdout,fmt,va)); }
static int GUEST B(vsscanf)(const char *s, const char *fmt, GuestArgs va) {
  Formatted a;
  return format_args(&a,fmt,va,1) ? -1 : vsscanf(s,a.fmt,(va_list)a.arg);
}
static int GUEST B(sscanf)(const char *s, const char *fmt, ...) { ARGS(fmt,b_vsscanf(s,fmt,va)); }
static int GUEST B(fscanf)(FILE *f, const char *fmt, ...) {
  GuestArgs va;
  __builtin_sysv_va_start(va,fmt);
  Formatted a;
  int rc = format_args(&a,fmt,va,1) ? -1 : vfscanf(stream(f),a.fmt,(va_list)a.arg);
  __builtin_sysv_va_end(va);
  return rc;
}
static int GUEST B(__android_log_write)(int priority, const char *tag, const char *s) {
  fprintf(stderr, "%c/%s: %s\n", priority >= 0 && priority <= 8 ? "??VDIWEFS"[priority] : '?', tag ? tag : "", s ? s : "");
  return 1;
}
static int GUEST B(__android_log_buf_write)(int buf, int priority, const char *tag, const char *s) {
  return b___android_log_write(priority,tag,s);
}
static int GUEST B(__android_log_vprint)(int priority, const char *tag, const char *fmt, GuestArgs va) {
  char text[4096];
  b_vsnprintf(text,sizeof text,fmt,va);
  return b___android_log_write(priority,tag,text);
}
static int GUEST B(__android_log_print)(int priority, const char *tag, const char *fmt, ...) {
  ARGS(fmt,b___android_log_vprint(priority,tag,fmt,va));
}
static void GUEST B(__android_log_assert)(const char *cond, const char *tag, const char *fmt, ...) {
  GuestArgs va;
  __builtin_sysv_va_start(va,fmt);
  if (fmt) b___android_log_vprint(7,tag,fmt,va); else b___android_log_write(7,tag,cond);
  __builtin_sysv_va_end(va);
  abort();
}
static void GUEST B(openlog)(const char *id, int options, int facility) {}
static void GUEST B(closelog)(void) {}
static void GUEST B(syslog)(int priority, const char *fmt, ...) {
  GuestArgs va;
  __builtin_sysv_va_start(va,fmt);
  b___android_log_vprint(4,"syslog",fmt,va);
  __builtin_sysv_va_end(va);
}
