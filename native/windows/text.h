// Android uses UTF-8 and 32-bit wchar_t. Preserve the process locale of the JVM.
static __thread void *android_locale = (void *)-1;
static void *GUEST B(newlocale)(int mask, const char *name, void *base) { return (void *)1; }
static void GUEST B(freelocale)(void *loc) {}
static void *GUEST B(uselocale)(void *loc) { void *old = android_locale; if (loc) android_locale = loc; return old; }
static char *GUEST B(setlocale)(int category, const char *name) { return "C.UTF-8"; }
static struct lconv *GUEST B(localeconv)(void) { return localeconv(); }
static size_t GUEST B(__ctype_get_mb_cur_max)(void) { return 4; }
static int GUEST B(strcoll_l)(const char *x, const char *y, void *loc) { return strcmp(x,y); }
static size_t GUEST B(strxfrm_l)(char *s, const char *src, size_t cap, void *loc) { return strlcpy(s,src,cap); }
static size_t GUEST B(strftime_l)(char *s, size_t n, const char *fmt, struct tm *t, void *loc) { return strftime(s,n,fmt,t); }
static int64_t GUEST B(strtoll_l)(const char *s, char **end, int base, void *loc) { return strtoll(s,end,base); }
static uint64_t GUEST B(strtoull_l)(const char *s, char **end, int base, void *loc) { return strtoull(s,end,base); }
static __float128 GUEST B(strtold)(const char *s, char **end) { return strtod(s,end); }
static __float128 GUEST B(strtold_l)(const char *s, char **end, void *loc) { return strtod(s,end); }
static int GUEST B(strerror_r)(int err, char *buf, size_t len) { return strlcpy(buf,strerror(err),len) >= len ? ERANGE : 0; }
static char *GUEST B(__gnu_strerror_r)(int err, char *buf, size_t len) { b_strerror_r(err,buf,len); return buf; }
static char *GUEST B(strcasestr)(const char *s, const char *part) {
  size_t len = strlen(part);
  if (!len) return (char *)s;
  for (; *s; s++) if (!_strnicmp(s,part,len)) return (char *)s;
  return NULL;
}
static int GUEST B(btowc)(int x) { return x >= 0 && x < 128 ? x : -1; }
static int GUEST B(wctob)(int x) { return b_btowc(x); }
static size_t GUEST B(wcslen)(const uint32_t *s) { size_t n=0; while (s[n]) n++; return n; }
static const uint32_t *GUEST B(wmemchr)(const uint32_t *s, uint32_t c, size_t n) {
  for (size_t i=0; i<n; i++) if (s[i]==c) return s+i;
  return NULL;
}
static int GUEST B(wmemcmp)(const uint32_t *a, const uint32_t *b, size_t n) {
  for (size_t i=0; i<n; i++) if (a[i]!=b[i]) return a[i]<b[i] ? -1 : 1;
  return 0;
}
static int GUEST B(wcscoll_l)(const uint32_t *a, const uint32_t *b, void *loc) {
  while (*a && *a == *b) { a++; b++; }
  return (*a > *b) - (*a < *b);
}
static size_t GUEST B(wcsxfrm_l)(uint32_t *dest, const uint32_t *src, size_t cap, void *loc) {
  size_t n = b_wcslen(src);
  if (cap) memcpy(dest,src,4 * min(cap,n+1));
  return n;
}
static size_t GUEST B(wcrtomb)(char *s, uint32_t c, void *state) {
  if (!s) return 1;
  if (c > 0x10ffff || (c >= 0xd800 && c <= 0xdfff)) { failure(84); return (size_t)-1; }
  if (c < 128) { *s = c; return 1; }
  int len = c < 2048 ? 2 : c < 65536 ? 3 : 4;
  for (int i=len-1; i>0; --i) { s[i] = 0x80 | (c & 63); c >>= 6; }
  s[0] = (0xff << (8-len)) | c;
  return len;
}
static int64_t GUEST B(mbrtowc)(uint32_t *out, const unsigned char *s, size_t n, void *state) {
  if (!s) return 0;
  if (!n) return -2;
  int k = *s < 128 ? 1 : *s >= 0xc2 && *s < 0xe0 ? 2 : *s >= 0xe0 && *s < 0xf0 ? 3 : *s >= 0xf0 && *s < 0xf5 ? 4 : 0;
  if (!k) return failure(84);
  if (n < (size_t)k) return -2;
  uint32_t c = *s & (k == 1 ? 127 : 127 >> k);
  for (int i=1; i<k; i++) {
    if ((s[i]&192) != 128) return failure(84);
    c = (c<<6) | (s[i]&63);
  }
  if ((k==3 && c<2048) || (k==4 && c<65536) || (c>=0xd800 && c<=0xdfff) || c>0x10ffff) return failure(84);
  if (out) *out = c;
  return c ? k : 0;
}
static int64_t GUEST B(mbrlen)(const unsigned char *s,size_t n,void *state) { return b_mbrtowc(NULL,s,n,state); }
static int GUEST B(mbtowc)(uint32_t *p,const unsigned char *s,size_t n) { int k=b_mbrtowc(p,s,n,NULL); return k<0 ? -1 : k; }
static size_t GUEST B(mbsnrtowcs)(uint32_t *out,const unsigned char **src,size_t n,size_t len,void *state) {
  const unsigned char *s=*src;
  size_t count=0;
  while (n && (!out || count<len)) {
    int k=b_mbrtowc(out ? out+count : NULL,s,n,state);
    if (k==-1) return (size_t)-1;
    if (k==-2) break;
    if (!k) { s=NULL; break; }
    s+=k; n-=k; count++;
  }
  if (out) *src=s;
  return count;
}
static size_t GUEST B(mbsrtowcs)(uint32_t *out,const unsigned char **src,size_t len,void *state) {
  return b_mbsnrtowcs(out,src,SIZE_MAX,len,state);
}
static size_t GUEST B(wcsnrtombs)(char *out,const uint32_t **src,size_t n,size_t len,void *state) {
  const uint32_t *s=*src;
  size_t count=0;
  while (n--) {
    char b[4];
    size_t k=b_wcrtomb(b,*s,state);
    if (k==(size_t)-1) return k;
    if (out && k>len-count) break;
    if (out) memcpy(out+count,b,k);
    if (!*s++) { s=NULL; break; }
    count+=k;
  }
  if (out) *src=s;
  return count;
}
// Numeric input and format strings use the ASCII subset of Android wchar_t.
static char *numeric(const uint32_t *s) {
  size_t n=0;
  while (s[n] && s[n]<128) n++;
  char *p=malloc(n+1);
  if (p) { for (size_t i=0;i<n;i++) p[i]=s[i]; p[n]=0; }
  return p;
}
static int GUEST B(swprintf)(uint32_t *out,size_t n,const uint32_t *fmt,...) {
  char *format=numeric(fmt), *text=NULL;
  if (!format) return -1;
  GuestArgs va;
  __builtin_sysv_va_start(va,fmt);
  int len=b_vasprintf(&text,format,va);
  __builtin_sysv_va_end(va);
  free(format);
  if (len<0) return -1;
  const unsigned char *src=(void *)text;
  size_t result=b_mbsrtowcs(out,&src,n,NULL);
  b_free(text);
  return result<n ? (int)result : -1;
}
static void GUEST B(sincos)(double x,double *s,double *c) { *s=sin(x); *c=cos(x); }
static void GUEST B(sincosf)(float x,float *s,float *c) { *s=sinf(x); *c=cosf(x); }
typedef struct { int64_t quot, rem; } Division;
static Division GUEST B(lldiv)(int64_t x,int64_t y) { return (Division){x/y,x%y}; }
typedef int (GUEST *Compare)(const void *,const void *);
static __thread Compare comparator;
static int compare_items(const void *x,const void *y) { return comparator(x,y); }
static void GUEST B(qsort)(void *a,size_t n,size_t width,Compare cmp) {
  Compare prev=comparator; comparator=cmp; qsort(a,n,width,compare_items); comparator=prev;
}
static void *GUEST B(bsearch)(const void *key,const void *a,size_t n,size_t width,Compare cmp) {
  Compare prev=comparator; comparator=cmp; void *p=bsearch(key,a,n,width,compare_items); comparator=prev; return p;
}
