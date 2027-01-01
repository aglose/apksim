// libz (1.2.12): the host's own library behind the same functions.
#ifndef ZLIB_H
#define ZLIB_H
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <sys/cdefs.h>
#define ZLIB_VERSION "1.2.12"
#define ZLIB_VERNUM 0x12c0
#define MAX_WBITS 15
#define MAX_MEM_LEVEL 9
#define DEF_MEM_LEVEL 8
#define z_const const
typedef unsigned char Byte;
typedef Byte Bytef;
typedef unsigned int uInt;
typedef unsigned long uLong;
typedef uInt uIntf;
typedef uLong uLongf;
typedef char charf;
typedef int intf;
typedef void *voidpf;
typedef void *voidp;
typedef const void *voidpc;
typedef size_t z_size_t;
typedef unsigned int z_crc_t;
typedef off_t z_off_t;
typedef voidpf (*alloc_func)(voidpf opaque, uInt items, uInt size);
typedef void (*free_func)(voidpf opaque, voidpf address);
struct internal_state;
typedef struct z_stream_s {
  Bytef *next_in;
  uInt avail_in;
  uLong total_in;
  Bytef *next_out;
  uInt avail_out;
  uLong total_out;
  char *msg;
  struct internal_state *state;
  alloc_func zalloc;
  free_func zfree;
  voidpf opaque;
  int data_type;
  uLong adler, reserved;
} z_stream;
typedef z_stream *z_streamp;
typedef struct gz_header_s {
  int text;
  uLong time;
  int xflags, os;
  Bytef *extra;
  uInt extra_len, extra_max;
  Bytef *name;
  uInt name_max;
  Bytef *comment;
  uInt comm_max;
  int hcrc, done;
} gz_header;
typedef gz_header *gz_headerp;
enum { Z_NO_FLUSH, Z_PARTIAL_FLUSH, Z_SYNC_FLUSH, Z_FULL_FLUSH, Z_FINISH, Z_BLOCK, Z_TREES };
#define Z_OK 0
#define Z_STREAM_END 1
#define Z_NEED_DICT 2
#define Z_ERRNO (-1)
#define Z_STREAM_ERROR (-2)
#define Z_DATA_ERROR (-3)
#define Z_MEM_ERROR (-4)
#define Z_BUF_ERROR (-5)
#define Z_VERSION_ERROR (-6)
#define Z_NO_COMPRESSION 0
#define Z_BEST_SPEED 1
#define Z_BEST_COMPRESSION 9
#define Z_DEFAULT_COMPRESSION (-1)
#define Z_FILTERED 1
#define Z_HUFFMAN_ONLY 2
#define Z_RLE 3
#define Z_FIXED 4
#define Z_DEFAULT_STRATEGY 0
#define Z_BINARY 0
#define Z_TEXT 1
#define Z_ASCII Z_TEXT
#define Z_UNKNOWN 2
#define Z_DEFLATED 8
#define Z_NULL 0
__BEGIN_DECLS
const char *zlibVersion(void);
#define zlib_version zlibVersion()
uLong zlibCompileFlags(void);
const char *zError(int code);
int deflateInit_(z_streamp s, int level, const char *version, int size);
int deflateInit2_(z_streamp s, int level, int method, int windowBits, int memLevel, int strategy, const char *version, int size);
int inflateInit_(z_streamp s, const char *version, int size);
int inflateInit2_(z_streamp s, int windowBits, const char *version, int size);
#define deflateInit(s, level) deflateInit_((s), (level), ZLIB_VERSION, (int)sizeof(z_stream))
#define deflateInit2(s, level, method, bits, memory, strategy) \
  deflateInit2_((s), (level), (method), (bits), (memory), (strategy), ZLIB_VERSION, (int)sizeof(z_stream))
#define inflateInit(s) inflateInit_((s), ZLIB_VERSION, (int)sizeof(z_stream))
#define inflateInit2(s, bits) inflateInit2_((s), (bits), ZLIB_VERSION, (int)sizeof(z_stream))
int deflate(z_streamp s, int flush);
int deflateEnd(z_streamp s);
int deflateReset(z_streamp s);
uLong deflateBound(z_streamp s, uLong length);
int deflateCopy(z_streamp to, z_streamp from);
int deflateParams(z_streamp s, int level, int strategy);
int deflatePrime(z_streamp s, int bits, int value);
int deflatePending(z_streamp s, unsigned *pending, int *bits);
int deflateSetDictionary(z_streamp s, const Bytef *dictionary, uInt length);
int deflateGetDictionary(z_streamp s, Bytef *dictionary, uInt *length);
int deflateSetHeader(z_streamp s, gz_headerp header);
int deflateTune(z_streamp s, int good, int lazy, int nice, int chain);
int inflate(z_streamp s, int flush);
int inflateEnd(z_streamp s);
int inflateReset(z_streamp s);
int inflateReset2(z_streamp s, int windowBits);
int inflateSync(z_streamp s);
int inflateCopy(z_streamp to, z_streamp from);
long inflateMark(z_streamp s);
int inflatePrime(z_streamp s, int bits, int value);
int inflateSetDictionary(z_streamp s, const Bytef *dictionary, uInt length);
int inflateGetDictionary(z_streamp s, Bytef *dictionary, uInt *length);
int inflateGetHeader(z_streamp s, gz_headerp header);
int compress(Bytef *to, uLongf *toLength, const Bytef *from, uLong length);
int compress2(Bytef *to, uLongf *toLength, const Bytef *from, uLong length, int level);
uLong compressBound(uLong length);
int uncompress(Bytef *to, uLongf *toLength, const Bytef *from, uLong length);
int uncompress2(Bytef *to, uLongf *toLength, const Bytef *from, uLong *length);
uLong adler32(uLong sum, const Bytef *bytes, uInt length);
uLong adler32_z(uLong sum, const Bytef *bytes, z_size_t length);
uLong adler32_combine(uLong a, uLong b, z_off_t length);
uLong crc32(uLong sum, const Bytef *bytes, uInt length);
uLong crc32_z(uLong sum, const Bytef *bytes, z_size_t length);
uLong crc32_combine(uLong a, uLong b, z_off_t length);
const z_crc_t *get_crc_table(void);
typedef struct gzFile_s { unsigned have; unsigned char *next; off_t pos; } *gzFile;
gzFile gzopen(const char *path, const char *mode);
gzFile gzdopen(int fd, const char *mode);
int gzbuffer(gzFile f, unsigned size);
int gzsetparams(gzFile f, int level, int strategy);
int gzread(gzFile f, voidp to, unsigned length);
z_size_t gzfread(voidp to, z_size_t size, z_size_t count, gzFile f);
int gzwrite(gzFile f, voidpc from, unsigned length);
z_size_t gzfwrite(voidpc from, z_size_t size, z_size_t count, gzFile f);
int gzputs(gzFile f, const char *s);
char *gzgets(gzFile f, char *to, int length);
int gzputc(gzFile f, int c);
int gzgetc(gzFile f);
int gzungetc(int c, gzFile f);
int gzflush(gzFile f, int flush);
z_off_t gzseek(gzFile f, z_off_t offset, int whence);
int gzrewind(gzFile f);
z_off_t gztell(gzFile f);
z_off_t gzoffset(gzFile f);
int gzeof(gzFile f);
int gzdirect(gzFile f);
int gzclose(gzFile f);
int gzclose_r(gzFile f);
int gzclose_w(gzFile f);
const char *gzerror(gzFile f, int *code);
void gzclearerr(gzFile f);
__END_DECLS
#endif
