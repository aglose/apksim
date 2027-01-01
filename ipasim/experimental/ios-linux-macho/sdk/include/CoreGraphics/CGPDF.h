#ifndef CGPDF_H
#define CGPDF_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGContext.h>
#include <CoreGraphics/CGDataConsumer.h>
#include <CoreGraphics/CGDataProvider.h>
#include <CoreGraphics/CGGeometry.h>
CG_BEGIN_AUDITED
CG_EXTERN const CFStringRef kCGPDFContextMediaBox;
CG_EXTERN const CFStringRef kCGPDFContextCropBox;
CG_EXTERN const CFStringRef kCGPDFContextBleedBox;
CG_EXTERN const CFStringRef kCGPDFContextTrimBox;
CG_EXTERN const CFStringRef kCGPDFContextArtBox;
CG_EXTERN const CFStringRef kCGPDFContextTitle;
CG_EXTERN const CFStringRef kCGPDFContextAuthor;
CG_EXTERN const CFStringRef kCGPDFContextCreator;
CG_EXTERN const CFStringRef kCGPDFContextSubject;
CG_EXTERN const CFStringRef kCGPDFContextKeywords;
CG_EXTERN const CFStringRef kCGPDFContextUserPassword;
CG_EXTERN const CFStringRef kCGPDFContextOwnerPassword;
CG_EXTERN const CFStringRef kCGPDFContextAllowsPrinting;
CG_EXTERN const CFStringRef kCGPDFContextAllowsCopying;
CG_EXTERN const CFStringRef kCGPDFContextEncryptionKeyLength;
CG_EXTERN const CFStringRef kCGPDFOutlineTitle;
CG_EXTERN const CFStringRef kCGPDFOutlineChildren;
CG_EXTERN const CFStringRef kCGPDFOutlineDestination;
CG_EXTERN const CFStringRef kCGPDFOutlineDestinationRect;
typedef struct CGPDFDocument *CGPDFDocumentRef;
typedef struct CGPDFPage *CGPDFPageRef;
typedef CF_ENUM(int32_t, CGPDFBox) { kCGPDFMediaBox, kCGPDFCropBox, kCGPDFBleedBox, kCGPDFTrimBox, kCGPDFArtBox };
// What a file consists of. All of it is there as long as its document.
typedef unsigned char CGPDFBoolean;
typedef long CGPDFInteger;
typedef CGFloat CGPDFReal;
typedef struct CGPDFObject *CGPDFObjectRef;
typedef struct CGPDFString *CGPDFStringRef;
typedef struct CGPDFArray *CGPDFArrayRef;
typedef struct CGPDFDictionary *CGPDFDictionaryRef;
typedef struct CGPDFStream *CGPDFStreamRef;
typedef struct CGPDFContentStream *CGPDFContentStreamRef;
typedef struct CGPDFOperatorTable *CGPDFOperatorTableRef;
typedef struct CGPDFScanner *CGPDFScannerRef;
typedef CF_ENUM(int32_t, CGPDFObjectType) {
  kCGPDFObjectTypeNull = 1, kCGPDFObjectTypeBoolean, kCGPDFObjectTypeInteger, kCGPDFObjectTypeReal, kCGPDFObjectTypeName, kCGPDFObjectTypeString,
  kCGPDFObjectTypeArray, kCGPDFObjectTypeDictionary, kCGPDFObjectTypeStream
};
typedef CF_ENUM(int32_t, CGPDFDataFormat) { CGPDFDataFormatRaw, CGPDFDataFormatJPEGEncoded, CGPDFDataFormatJPEG2000 };
CG_EXTERN CGPDFObjectType CGPDFObjectGetType(CGPDFObjectRef _Nullable object);
CG_EXTERN bool CGPDFObjectGetValue(CGPDFObjectRef _Nullable object, CGPDFObjectType type, void *_Nullable value);
CG_EXTERN size_t CGPDFDictionaryGetCount(CGPDFDictionaryRef _Nullable dict);
CG_EXTERN bool CGPDFDictionaryGetObject(CGPDFDictionaryRef dict, const char *key, CGPDFObjectRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetBoolean(CGPDFDictionaryRef dict, const char *key, CGPDFBoolean *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetInteger(CGPDFDictionaryRef dict, const char *key, CGPDFInteger *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetNumber(CGPDFDictionaryRef dict, const char *key, CGPDFReal *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetName(CGPDFDictionaryRef dict, const char *key, const char *_Nullable *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetString(CGPDFDictionaryRef dict, const char *key, CGPDFStringRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetArray(CGPDFDictionaryRef dict, const char *key, CGPDFArrayRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetDictionary(CGPDFDictionaryRef dict, const char *key, CGPDFDictionaryRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFDictionaryGetStream(CGPDFDictionaryRef dict, const char *key, CGPDFStreamRef _Nullable *_Nullable value);
CG_EXTERN size_t CGPDFArrayGetCount(CGPDFArrayRef _Nullable array);
CG_EXTERN bool CGPDFArrayGetObject(CGPDFArrayRef array, size_t index, CGPDFObjectRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFArrayGetBoolean(CGPDFArrayRef array, size_t index, CGPDFBoolean *_Nullable value);
CG_EXTERN bool CGPDFArrayGetInteger(CGPDFArrayRef array, size_t index, CGPDFInteger *_Nullable value);
CG_EXTERN bool CGPDFArrayGetNumber(CGPDFArrayRef array, size_t index, CGPDFReal *_Nullable value);
CG_EXTERN bool CGPDFArrayGetName(CGPDFArrayRef array, size_t index, const char *_Nullable *_Nullable value);
CG_EXTERN bool CGPDFArrayGetString(CGPDFArrayRef array, size_t index, CGPDFStringRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFArrayGetArray(CGPDFArrayRef array, size_t index, CGPDFArrayRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFArrayGetDictionary(CGPDFArrayRef array, size_t index, CGPDFDictionaryRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFArrayGetStream(CGPDFArrayRef array, size_t index, CGPDFStreamRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFArrayGetNull(CGPDFArrayRef array, size_t index);
typedef void (*CGPDFDictionaryApplierFunction)(const char *key, CGPDFObjectRef value, void *_Nullable info);
typedef bool (^CGPDFDictionaryApplierBlock)(const char *key, CGPDFObjectRef value, void *_Nullable info);
typedef bool (^CGPDFArrayApplierBlock)(size_t index, CGPDFObjectRef value, void *_Nullable info);
CG_EXTERN void CGPDFDictionaryApplyFunction(CGPDFDictionaryRef _Nullable dict, CGPDFDictionaryApplierFunction function, void *_Nullable info);
CG_EXTERN void CGPDFDictionaryApplyBlock(CGPDFDictionaryRef _Nullable dict, CGPDFDictionaryApplierBlock block, void *_Nullable info);
CG_EXTERN void CGPDFArrayApplyBlock(CGPDFArrayRef _Nullable array, CGPDFArrayApplierBlock block, void *_Nullable info);
CG_EXTERN size_t CGPDFStringGetLength(CGPDFStringRef _Nullable string);
CG_EXTERN const unsigned char *_Nullable CGPDFStringGetBytePtr(CGPDFStringRef _Nullable string);
CG_EXTERN CFStringRef _Nullable CGPDFStringCopyTextString(CGPDFStringRef _Nullable string);
CG_EXTERN CFDateRef _Nullable CGPDFStringCopyDate(CGPDFStringRef _Nullable string);
CG_EXTERN CGPDFDictionaryRef _Nullable CGPDFStreamGetDictionary(CGPDFStreamRef _Nullable stream);
CG_EXTERN CFDataRef _Nullable CGPDFStreamCopyData(CGPDFStreamRef _Nullable stream, CGPDFDataFormat *_Nullable format);

CG_EXTERN CFTypeID CGPDFDocumentGetTypeID(void) CF_SWIFT_NAME(getter:CGPDFDocument.typeID());
CG_EXTERN CGPDFDocumentRef _Nullable CGPDFDocumentCreateWithProvider(CGDataProviderRef provider) CF_RETURNS_RETAINED;
CG_EXTERN CGPDFDocumentRef _Nullable CGPDFDocumentCreateWithURL(CFURLRef url) CF_RETURNS_RETAINED;
CG_EXTERN CGPDFDocumentRef _Nullable CGPDFDocumentRetain(CGPDFDocumentRef _Nullable document);
CG_EXTERN void CGPDFDocumentRelease(CGPDFDocumentRef _Nullable document);
CG_EXTERN void CGPDFDocumentGetVersion(CGPDFDocumentRef _Nullable document, int *majorVersion, int *minorVersion) CF_SWIFT_NAME(CGPDFDocument.getVersion(self:majorVersion:minorVersion:));
CG_EXTERN bool CGPDFDocumentIsEncrypted(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.isEncrypted(self:));
CG_EXTERN bool CGPDFDocumentUnlockWithPassword(CGPDFDocumentRef document, const char *password) CF_SWIFT_NAME(CGPDFDocument.unlockWithPassword(self:_:));
CG_EXTERN bool CGPDFDocumentIsUnlocked(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.isUnlocked(self:));
CG_EXTERN bool CGPDFDocumentAllowsPrinting(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.allowsPrinting(self:));
CG_EXTERN bool CGPDFDocumentAllowsCopying(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.allowsCopying(self:));
CG_EXTERN size_t CGPDFDocumentGetNumberOfPages(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.numberOfPages(self:));
CG_EXTERN CGPDFPageRef _Nullable CGPDFDocumentGetPage(CGPDFDocumentRef _Nullable document, size_t number) CF_SWIFT_NAME(CGPDFDocument.page(self:at:));  // from 1
CG_EXTERN CGPDFDictionaryRef _Nullable CGPDFDocumentGetCatalog(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.catalog(self:));
CG_EXTERN CGPDFDictionaryRef _Nullable CGPDFDocumentGetInfo(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.info(self:));
CG_EXTERN CGPDFArrayRef _Nullable CGPDFDocumentGetID(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.fileIdentifier(self:));
CG_EXTERN CFDictionaryRef _Nullable CGPDFDocumentGetOutline(CGPDFDocumentRef _Nullable document) CF_SWIFT_NAME(getter:CGPDFDocument.outline(self:));
CG_EXTERN CFTypeID CGPDFPageGetTypeID(void) CF_SWIFT_NAME(getter:CGPDFPage.typeID());
CG_EXTERN CGPDFPageRef _Nullable CGPDFPageRetain(CGPDFPageRef _Nullable page);
CG_EXTERN void CGPDFPageRelease(CGPDFPageRef _Nullable page);
CG_EXTERN CGPDFDocumentRef _Nullable CGPDFPageGetDocument(CGPDFPageRef _Nullable page) CF_SWIFT_NAME(getter:CGPDFPage.document(self:));
CG_EXTERN size_t CGPDFPageGetPageNumber(CGPDFPageRef _Nullable page) CF_SWIFT_NAME(getter:CGPDFPage.pageNumber(self:));
CG_EXTERN CGRect CGPDFPageGetBoxRect(CGPDFPageRef _Nullable page, CGPDFBox box) CF_SWIFT_NAME(CGPDFPage.getBoxRect(self:_:));
CG_EXTERN int CGPDFPageGetRotationAngle(CGPDFPageRef _Nullable page) CF_SWIFT_NAME(getter:CGPDFPage.rotationAngle(self:));
CG_EXTERN CGAffineTransform CGPDFPageGetDrawingTransform(CGPDFPageRef _Nullable page, CGPDFBox box, CGRect rect, int rotate, bool preserveAspectRatio) CF_SWIFT_NAME(CGPDFPage.getDrawingTransform(self:_:rect:rotate:preserveAspectRatio:));
CG_EXTERN CGPDFDictionaryRef _Nullable CGPDFPageGetDictionary(CGPDFPageRef _Nullable page) CF_SWIFT_NAME(getter:CGPDFPage.dictionary(self:));
CG_EXTERN void CGContextDrawPDFPage(CGContextRef _Nullable context, CGPDFPageRef _Nullable page) CF_SWIFT_NAME(CGContext.drawPDFPage(self:_:));

// The operators of a page one by one, each to the function that an app has for it. Operands are taken from the last to the first.
typedef void (*CGPDFOperatorCallback)(CGPDFScannerRef scanner, void *_Nullable info);
CG_EXTERN CGPDFContentStreamRef CGPDFContentStreamCreateWithPage(CGPDFPageRef page);
CG_EXTERN CGPDFContentStreamRef CGPDFContentStreamCreateWithStream(CGPDFStreamRef stream, CGPDFDictionaryRef streamResources, CGPDFContentStreamRef _Nullable parent);
CG_EXTERN CGPDFContentStreamRef _Nullable CGPDFContentStreamRetain(CGPDFContentStreamRef _Nullable cs);
CG_EXTERN void CGPDFContentStreamRelease(CGPDFContentStreamRef _Nullable cs);
CG_EXTERN CFArrayRef _Nullable CGPDFContentStreamGetStreams(CGPDFContentStreamRef cs);
CG_EXTERN CGPDFObjectRef _Nullable CGPDFContentStreamGetResource(CGPDFContentStreamRef cs, const char *category, const char *name);
CG_EXTERN CGPDFOperatorTableRef _Nullable CGPDFOperatorTableCreate(void);
CG_EXTERN CGPDFOperatorTableRef _Nullable CGPDFOperatorTableRetain(CGPDFOperatorTableRef _Nullable table);
CG_EXTERN void CGPDFOperatorTableRelease(CGPDFOperatorTableRef _Nullable table);
CG_EXTERN void CGPDFOperatorTableSetCallback(CGPDFOperatorTableRef table, const char *name, CGPDFOperatorCallback callback);
CG_EXTERN CGPDFScannerRef CGPDFScannerCreate(CGPDFContentStreamRef cs, CGPDFOperatorTableRef _Nullable table, void *_Nullable info);
CG_EXTERN CGPDFScannerRef _Nullable CGPDFScannerRetain(CGPDFScannerRef _Nullable scanner);
CG_EXTERN void CGPDFScannerRelease(CGPDFScannerRef _Nullable scanner);
CG_EXTERN bool CGPDFScannerScan(CGPDFScannerRef _Nullable scanner);
CG_EXTERN void CGPDFScannerStop(CGPDFScannerRef scanner);
CG_EXTERN CGPDFContentStreamRef CGPDFScannerGetContentStream(CGPDFScannerRef scanner);
CG_EXTERN bool CGPDFScannerPopObject(CGPDFScannerRef scanner, CGPDFObjectRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFScannerPopBoolean(CGPDFScannerRef scanner, CGPDFBoolean *_Nullable value);
CG_EXTERN bool CGPDFScannerPopInteger(CGPDFScannerRef scanner, CGPDFInteger *_Nullable value);
CG_EXTERN bool CGPDFScannerPopNumber(CGPDFScannerRef scanner, CGPDFReal *_Nullable value);
CG_EXTERN bool CGPDFScannerPopName(CGPDFScannerRef scanner, const char *_Nullable *_Nullable value);
CG_EXTERN bool CGPDFScannerPopString(CGPDFScannerRef scanner, CGPDFStringRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFScannerPopArray(CGPDFScannerRef scanner, CGPDFArrayRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFScannerPopDictionary(CGPDFScannerRef scanner, CGPDFDictionaryRef _Nullable *_Nullable value);
CG_EXTERN bool CGPDFScannerPopStream(CGPDFScannerRef scanner, CGPDFStreamRef _Nullable *_Nullable value);
// Writing one: every page is what is drawn between its begin and end.
CG_EXTERN CGContextRef _Nullable CGPDFContextCreate(CGDataConsumerRef consumer, const CGRect *_Nullable mediaBox,
                                          CFDictionaryRef _Nullable auxiliaryInfo) CF_RETURNS_RETAINED;
CG_EXTERN CGContextRef _Nullable CGPDFContextCreateWithURL(CFURLRef url, const CGRect *_Nullable mediaBox,
                                                 CFDictionaryRef _Nullable auxiliaryInfo) CF_RETURNS_RETAINED;
CG_EXTERN void CGPDFContextBeginPage(CGContextRef context, CFDictionaryRef _Nullable pageInfo) CF_SWIFT_NAME(CGContext.beginPDFPage(self:_:));
CG_EXTERN void CGPDFContextEndPage(CGContextRef context) CF_SWIFT_NAME(CGContext.endPDFPage(self:));
CG_EXTERN void CGPDFContextClose(CGContextRef context) CF_SWIFT_NAME(CGContext.closePDF(self:));
// Rectangles and points of these count from the lower left corner of the page, whatever the context's matrix is.
CG_EXTERN void CGPDFContextSetURLForRect(CGContextRef context, CFURLRef url, CGRect rect) CF_SWIFT_NAME(CGContext.setURL(self:_:for:));
CG_EXTERN void CGPDFContextAddDestinationAtPoint(CGContextRef context, CFStringRef name, CGPoint point) CF_SWIFT_NAME(CGContext.addDestination(self:_:at:));
CG_EXTERN void CGPDFContextSetDestinationForRect(CGContextRef context, CFStringRef name, CGRect rect) CF_SWIFT_NAME(CGContext.setDestination(self:_:for:));
CG_EXTERN void CGPDFContextAddDocumentMetadata(CGContextRef context, CFDataRef _Nullable metadata) CF_SWIFT_NAME(CGContext.addDocumentMetadata(self:_:));
CG_EXTERN void CGPDFContextSetOutline(CGContextRef context, CFDictionaryRef _Nullable outline);
// What the parts of a page are, for readers that speak or reflow it: what is drawn between a begin and its end is of that kind. The tag for an
// artifact is documented without a number, so it is not here.
typedef CF_ENUM(int32_t, CGPDFTagType) {
  CGPDFTagTypeDocument = 100, CGPDFTagTypePart, CGPDFTagTypeArt, CGPDFTagTypeSection, CGPDFTagTypeDiv, CGPDFTagTypeBlockQuote, CGPDFTagTypeCaption,
  CGPDFTagTypeTOC, CGPDFTagTypeTOCI, CGPDFTagTypeIndex, CGPDFTagTypeNonStructure, CGPDFTagTypePrivate,
  CGPDFTagTypeParagraph = 200, CGPDFTagTypeHeader, CGPDFTagTypeHeader1, CGPDFTagTypeHeader2, CGPDFTagTypeHeader3, CGPDFTagTypeHeader4,
  CGPDFTagTypeHeader5, CGPDFTagTypeHeader6,
  CGPDFTagTypeList = 300, CGPDFTagTypeListItem, CGPDFTagTypeLabel, CGPDFTagTypeListBody,
  CGPDFTagTypeTable = 400, CGPDFTagTypeTableRow, CGPDFTagTypeTableHeaderCell, CGPDFTagTypeTableDataCell, CGPDFTagTypeTableHeader,
  CGPDFTagTypeTableBody, CGPDFTagTypeTableFooter,
  CGPDFTagTypeSpan = 500, CGPDFTagTypeQuote, CGPDFTagTypeNote, CGPDFTagTypeReference, CGPDFTagTypeBibliography, CGPDFTagTypeCode,
  CGPDFTagTypeLink, CGPDFTagTypeAnnotation,
  CGPDFTagTypeRuby = 600, CGPDFTagTypeRubyBaseText, CGPDFTagTypeRubyAnnotationText, CGPDFTagTypeRubyPunctuation, CGPDFTagTypeWarichu,
  CGPDFTagTypeWarichuText, CGPDFTagTypeWarichuPunctiation,
  CGPDFTagTypeFigure = 700, CGPDFTagTypeFormula, CGPDFTagTypeForm,
  CGPDFTagTypeObject = 800,
};
CG_EXTERN const char *_Nullable CGPDFTagTypeGetName(CGPDFTagType tagType);
typedef CFStringRef CGPDFTagProperty CF_TYPED_ENUM;
CG_EXTERN const CGPDFTagProperty kCGPDFTagPropertyActualText;
CG_EXTERN const CGPDFTagProperty kCGPDFTagPropertyAlternativeText;
CG_EXTERN const CGPDFTagProperty kCGPDFTagPropertyTitleText;
CG_EXTERN const CGPDFTagProperty kCGPDFTagPropertyLanguageText;
CG_EXTERN void CGPDFContextBeginTag(CGContextRef context, CGPDFTagType tagType, CFDictionaryRef _Nullable tagProperties);
CG_EXTERN void CGPDFContextEndTag(CGContextRef context);
CG_END_AUDITED
#endif
