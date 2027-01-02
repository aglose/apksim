#ifndef CGFONT_H
#define CGFONT_H
#include <CoreGraphics/CGDataProvider.h>
#include <CoreGraphics/CGGeometry.h>
typedef unsigned short CGFontIndex;
typedef CGFontIndex CGGlyph;
#define kCGFontIndexMax ((1 << 16) - 2)
#define kCGFontIndexInvalid ((1 << 16) - 1)
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGFontGetTypeID(void) CF_SWIFT_NAME(getter:CGFont.typeID());
CG_EXTERN CGFontRef _Nullable CGFontCreateWithDataProvider(CGDataProviderRef provider);
CG_EXTERN CGFontRef _Nullable CGFontCreateWithFontName(CFStringRef name);
CG_EXTERN CGFontRef _Nullable CGFontRetain(CGFontRef _Nullable font);
CG_EXTERN void CGFontRelease(CGFontRef _Nullable font);
CG_EXTERN size_t CGFontGetNumberOfGlyphs(CGFontRef font) CF_SWIFT_NAME(getter:CGFont.numberOfGlyphs(self:));
CG_EXTERN int CGFontGetUnitsPerEm(CGFontRef font) CF_SWIFT_NAME(getter:CGFont.unitsPerEm(self:));
CG_EXTERN int CGFontGetAscent(CGFontRef font) CF_SWIFT_NAME(getter:CGFont.ascent(self:));
CG_EXTERN int CGFontGetDescent(CGFontRef font) CF_SWIFT_NAME(getter:CGFont.descent(self:));
CG_EXTERN int CGFontGetLeading(CGFontRef font) CF_SWIFT_NAME(getter:CGFont.leading(self:));
CG_EXTERN int CGFontGetCapHeight(CGFontRef font) CF_SWIFT_NAME(getter:CGFont.capHeight(self:));
CG_EXTERN int CGFontGetXHeight(CGFontRef font) CF_SWIFT_NAME(getter:CGFont.xHeight(self:));
CG_EXTERN CFStringRef _Nullable CGFontCopyPostScriptName(CGFontRef font);
CG_EXTERN CFStringRef _Nullable CGFontCopyFullName(CGFontRef font);
CG_EXTERN CFArrayRef _Nullable CGFontCopyTableTags(CGFontRef font);  // uint32_t values, not objects
CG_EXTERN CFDataRef _Nullable CGFontCopyTableForTag(CGFontRef font, uint32_t tag);
CG_END_AUDITED
#endif
