// PDF files (ISO 32000-1). Reading: objects, filters and passwords (CGPDFObjects.m), fax and JBIG2 pictures (CGPDFFax.m, CGPDFJBIG2.m), text
// (CGPDFFonts.m), pages (CGPDFDraw.m) and the outline (CGPDFOutline.m). Writing: CGPDFContext.m, and what cairo does not write in CGPDFWrite.m.
#ifndef CGPDFINTERNAL_H
#define CGPDFINTERNAL_H
#import "CGInternal.h"
#include <pthread.h>

@class ApxCGPDFDocument;
enum { PDF_REF = 100, PDF_WORD = 101 };  // beside CGPDFObjectType: `4 0 R`, and what is no object, as an operator
typedef struct CGPDFObject {
  int type;
  union {
    CGPDFBoolean b;
    CGPDFInteger i;
    CGPDFReal r;
    const char *name;  // of a word too
    struct CGPDFString *string;
    struct CGPDFArray *array;
    struct CGPDFDictionary *dict;
    struct CGPDFStream *stream;
    struct { int number, generation; } ref;
  };
} PDFObject;
typedef struct CGPDFString { size_t length; uint8_t *bytes; } PDFString;
typedef struct CGPDFArray { ApxCGPDFDocument *of; size_t count, room; PDFObject *at; } PDFArray;
typedef struct CGPDFDictionary {
  ApxCGPDFDocument *of;
  size_t count, room;
  const char **keys;
  PDFObject *at;
  size_t page;  // its number, if it is one and the pages were asked for
  enum { BLENDS_UNKNOWN, BLENDS_NOT, BLENDS } blends;  // of resources: whether something in them mixes with what is below
} PDFDict;
typedef struct CGPDFStream { PDFDict *dict; const uint8_t *raw; size_t length; int number, generation; bool isPlain; } PDFStream;

// Characters to objects. `number`: of the object that it is in, for its strings are encrypted with that.
typedef struct { const uint8_t *p, *end; ApxCGPDFDocument *of; int number, generation; bool isPlain; } PDFReader;
bool ApxPDFRead(PDFReader *r, PDFObject *out);  // the next object or word; false at the end
void ApxPDFSkipSpace(PDFReader *r);
static inline bool ApxPDFIsSpace(int c) { return c == 0 || c == 9 || c == 10 || c == 12 || c == 13 || c == 32; }
static inline bool ApxPDFIsDelimiter(int c) {
  return c == '(' || c == ')' || c == '<' || c == '>' || c == '[' || c == ']' || c == '{' || c == '}' || c == '/' || c == '%';
}

// What is meant by an object: a reference is followed. Never NULL.
const PDFObject *ApxPDFFollow(ApxCGPDFDocument *d, const PDFObject *o);
const PDFObject *ApxPDFGet(PDFDict *d, const char *key);  // the same for an entry; one that is not there is null
const PDFObject *ApxPDFAt(PDFArray *a, size_t i);
const PDFObject *ApxPDFGetEither(PDFDict *d, const char *key, const char *brief);  // inline pictures have short names
PDFDict *ApxPDFDictOf(const PDFObject *o);  // also of a stream; NULL if it is neither
static inline PDFArray *ApxPDFArrayOf(const PDFObject *o) { return o->type == kCGPDFObjectTypeArray ? o->array : NULL; }
static inline PDFStream *ApxPDFStreamOf(const PDFObject *o) { return o->type == kCGPDFObjectTypeStream ? o->stream : NULL; }
static inline const char *ApxPDFNameOf(const PDFObject *o) { return o->type == kCGPDFObjectTypeName ? o->name : NULL; }
static inline double ApxPDFNumber(const PDFObject *o, double otherwise) {
  return o->type == kCGPDFObjectTypeReal ? o->r : o->type == kCGPDFObjectTypeInteger ? (double)o->i : otherwise;
}
size_t ApxPDFNumbers(PDFArray *a, double *out, size_t most);  // how many there are
CGAffineTransform ApxPDFMatrix(const PDFObject *o);           // identity if it is none
CGRect ApxPDFRect(const PDFObject *o);                        // null if it is none
// The bytes with their filters undone, down to a picture's own format. Autoreleased.
NSData *ApxPDFData(PDFStream *s, CGPDFDataFormat *format);
NSData *ApxPDFDecrypted(PDFStream *s);  // its bytes with all filters, but not encrypted. Autoreleased.
NSData *ApxPDFFax(const uint8_t *p, size_t n, PDFDict *how, PDFDict *image);  // CGPDFFax.m
NSData *ApxPDFFaxRows(const uint8_t *p, size_t n, int width, int height, size_t *used);  // by group 4, 1 is black; `used`: of the bytes
NSData *ApxPDFJBIG2(const uint8_t *p, size_t n, NSData *shared, PDFDict *image);  // CGPDFJBIG2.m; `shared`: what the file has once for all pages

// Where objects are kept until all of them go. What a page's contents hold goes when the page is drawn: a page can be drawn at every frame.
typedef struct {
  void **blocks;
  size_t count, room, used;
  struct ApxPDFKnown { const void *a, *b; void *is; } *known;  // what was made of an object, as a colour space, by where the object is
  size_t knownCount, knownRoom;
} PDFArena;

@interface ApxCGPDFDocument : NSObject {
 @public
  NSData *file;
  const uint8_t *bytes;
  size_t length;
  struct ApxPDFPlace { uint8_t kind; int64_t at; int32_t generation; } *places;  // by number: 0 none, 1 in the file, 2 `generation`th in the stream `at`
  PDFObject **objects;
  uint8_t *isLoading;
  size_t count;
  PDFDict *trailer;
  PDFArena own, *now;  // the objects of the file; and where the next one goes
  int loads, streamsIn;  // how deep objects are that need others to be read, and streams within streams
  NSMutableArray *pages;  // of CGPDFPage, or nil until one is asked for
  NSMutableDictionary *fonts, *streams;
  NSDictionary *outline;  // empty if there is none
  bool isRebuilt, isEncrypted, isUnlocked, isOwner;
  int how, keyLength, permissions, revision;  // how: 0 none, 1 RC4, 2 AES of 128 bits, 3 of 256
  bool textIsPlain, streamsArePlain, metadataIsPlain;
  uint8_t key[32];
  pthread_mutex_t lock;  // recursive: views draw pages on several threads
}
@end
// ---- Links (CGPDFOutline.m) ----
PDFArray *ApxPDFDestination(ApxCGPDFDocument *d, const PDFObject *to);  // a page and a place on it, of one said directly or by its name
size_t ApxPDFPageNumber(ApxCGPDFDocument *d, const PDFObject *page);    // from 1; 0 if it is none

void *ApxPDFMake(ApxCGPDFDocument *d, size_t size);  // zeroed, and there as long as what `now` is
// All that is made from here goes to `a`, or with NULL to what stays as long as the document. The one before, which is to be given back.
PDFArena *ApxPDFUse(ApxCGPDFDocument *d, PDFArena *a);
void ApxPDFArenaFree(PDFArena *a);
void *ApxPDFKnown(ApxCGPDFDocument *d, const void *a, const void *b);  // NULL if nothing was kept, and always for what stays with the document
void ApxPDFKeep(ApxCGPDFDocument *d, const void *a, const void *b, void *is);

// Counts for its document, as an app may keep only the page.
@interface ApxCGPDFPage : NSObject {
 @public
  ApxCGPDFDocument *of;  // which owns it
  PDFDict *dict;
  size_t number;
}
@end
CGImageRef ApxPDFPicture(ApxCGPDFDocument *of, PDFStream *s);  // without its mask; the caller has the document's lock and lets go of it (CGPDFDraw.m)
const PDFObject *ApxPDFInherited(ApxCGPDFPage *p, const char *key);

// ---- Files that are written (CGPDFWrite.m) ----
// `length` of the key in bytes. With 32 it is AES of revision 6, and the last three are set too; else RC4 of revision 3, which has 32 bytes of the first two.
typedef struct { int length, permissions; uint8_t owner[48], user[48], key[32], ownerKey[32], userKey[32], sealed[16]; } PDFLock;
void ApxPDFLockMake(PDFLock *l, const char *user, const char *owner, const uint8_t id[16]);  // from its first two
NSData *ApxPDFLocked(const PDFLock *l, const uint8_t *p, size_t n, int number);              // the bytes of object `number`, encrypted
// The file once more with what cairo has no words for: see there for what `pages` and `whole` hold.
NSData *ApxPDFFinished(NSData *file, NSArray *pages, NSDictionary *whole);

// A file put together from parts of others and from new objects. A new one is an NSNumber (`@YES` is a boolean), NSString (text), NSData (a
// string's bytes), NSNull, NSArray, NSDictionary (keys without the slash), or one of these:
@interface ApxPDFWord : NSObject { @public NSString *text; }  // a name
+ (ApxPDFWord *)word:(NSString *)text;
@end
@interface ApxPDFLink : NSObject { @public int number; }  // `4 0 R`
+ (ApxPDFLink *)to:(int)number;
@end
@interface ApxPDFPart : NSObject { @public ApxCGPDFDocument *of; const PDFObject *object; }  // of a file that is read, with all that it leads to
+ (ApxPDFPart *)part:(const PDFObject *)object of:(ApxCGPDFDocument *)of;
@end
@interface ApxPDFBody : NSObject { @public NSDictionary *entries; NSData *data; }  // a stream, not compressed yet
+ (ApxPDFBody *)body:(NSData *)data entries:(NSDictionary *)entries;
@end
@interface ApxPDFMaker : NSObject
- (instancetype)initWithOwner:(NSString *)owner user:(NSString *)user permissions:(int)permissions;  // no `owner`: not encrypted
// Every picture in colours or grey that comes from another file, for the caller to make smaller: a JPEG with its size, or nil to leave it.
- (void)packPictures:(NSData *(^)(CGImageRef image, bool isJPEG, size_t *width, size_t *height))pack;
- (int)reserve;  // a number for an object that comes later
- (void)set:(int)number to:(id)value;
- (int)add:(id)value;
- (void)page:(PDFDict *)page is:(int)number;  // where links to it lead. Those to a page that is not in the file lead nowhere.
- (NSData *)fileWithRoot:(int)root info:(int)info;
@end

// ---- Text (CGPDFFonts.m) ----
typedef struct { uint32_t code; int bytes; double width; CGPathRef path; PDFStream *procedure; bool isSpace; double vx, vy; } PDFGlyph;
@interface ApxPDFFont : NSObject
+ (ApxPDFFont *)fontFor:(PDFDict *)dict;
// The next character of a string and what to draw for it, for a size of 1: 0 when there is none.
- (size_t)next:(const uint8_t *)p length:(size_t)n into:(PDFGlyph *)out;
- (NSString *)textOf:(uint32_t)code;  // nil where the file does not say
@property(nonatomic, readonly) bool isVertical;
@property(nonatomic, readonly) CGAffineTransform matrix;  // of a Type 3 font
@property(nonatomic, readonly) PDFDict *resources;
@property(nonatomic, readonly) double ascent, descent;
@end

// ---- Pages (CGPDFDraw.m) ----
void ApxPDFDraw(CGContextRef c, ApxCGPDFPage *page);
void ApxPDFDrawWhole(CGContextRef c, ApxCGPDFPage *page);  // not cut at the crop box
// An appearance (a form) into a rectangle, as an annotation is drawn.
void ApxPDFDrawForm(CGContextRef c, ApxCGPDFDocument *d, PDFStream *form, CGRect into);
// Each character that the page shows, with its box and the direction it is written in.
typedef void (^ApxPDFTextBlock)(NSString *text, CGAffineTransform place, double width, double ascent, double descent);
void ApxPDFText(ApxCGPDFPage *page, ApxPDFTextBlock each);
#endif
