// What the other parts of the kit may use of CoreGraphics beyond Apple's API. CGContext draws with cairo; a
// CGContextRef is an object (as every CG type here), so CFRetain, ARC bridging and NSArray work on all of them.
#ifndef CGPRIVATE_H
#define CGPRIVATE_H
#include <CoreGraphics/CoreGraphics.h>
#include "CGCairo.h"
#ifdef __cplusplus
extern "C" {
#endif
// A context over an existing cairo context, whose user space must have y down (a cairo surface's own space, scaled).
// scale: device pixels per point, for hairlines and shadows. cr is referenced, its state is left as it was on release.
CGContextRef ApxCGContextCreateWithCairo(cairo_t *cr, CGFloat scale);
// Makes the current CTM the one shadows and patterns are relative to: UIKit's flipped, scaled coordinates.
void ApxCGContextSetBase(CGContextRef c);
// A colour that tiles an image at scale pixels per point.
CGColorRef ApxCGColorCreateWithPatternImage(CGImageRef image, CGFloat scale);
// The state's fill colour, borrowed.
CGColorRef ApxCGContextGetFillColor(CGContextRef c);
// The cairo context behind a CGContext, with the CTM and clip of the CGContext applied. Pair every call with a
// cairo_save/ cairo_restore around what you change.
cairo_t *ApxCGContextGetCairo(CGContextRef c);
// An image's pixels as a cairo surface (ARGB32, or A8 for a mask), decoded on first use and kept. Borrowed: do not
// destroy.
cairo_surface_t *ApxCGImageGetSurface(CGImageRef image);
// An image over a cairo ARGB32 surface, which it references: do not draw into the surface afterwards.
CGImageRef ApxCGImageCreateWithSurface(cairo_surface_t *surface);
// The same for what was read from a file of this type.
CGImageRef ApxCGImageCreateDecoded(cairo_surface_t *surface, CFStringRef type, bool opaque);
// Colour as unpremultiplied sRGB. A pattern colour gives its average as an opaque grey and returns false.
bool ApxCGColorGetRGBA(CGColorRef color, CGFloat rgba[4]);
// Components of a space with their alpha behind them to unpremultiplied sRGB, and back; false: there is no way back into that space.
void ApxColorToSRGB(CGColorSpaceRef space, const CGFloat *c, CGFloat rgba[4]);
bool ApxColorFromSRGB(CGColorSpaceRef space, const CGFloat rgba[4], CGFloat c[5]);
// Sets cr's source to the colour or pattern.
void ApxCairoSetSource(cairo_t *cr, CGColorRef color);
// Appends path to cr's current path.
void ApxCairoAddPath(cairo_t *cr, CGPathRef path);
// One run of text of one font with the state's fill (or stroke) colour, shadow, alpha and blend mode. For y-down
// contexts; (x, baseline) in user space. spacing: added after every character.
struct ApxFont;
void ApxCGContextDrawText(CGContextRef c, struct ApxFont *font, CGFloat size, const uint16_t *text, size_t n, CGFloat x,
                          CGFloat baseline, CGFloat spacing, bool stroke);
// The same at the text matrix, y up, moving the text position: for Core Text.
void ApxCGContextShowText(CGContextRef c, struct ApxFont *font, CGFloat size, const uint16_t *text, size_t n);
size_t ApxCTGlyphText(struct ApxFont *font, CGGlyph glyph, uint16_t out[40]);  // CTFont.m: of what the font takes from others
void ApxCGContextShowGlyph(CGContextRef c, struct ApxFont *font, CGFloat size, CGGlyph glyph);
// A glyph by its number in the font's own file (runtime/gfx.c).
int apx_font_glyph(struct ApxFont *font, uint32_t c);
int apx_font_glyph_count(struct ApxFont *font, int *units);
double apx_glyph_advance(struct ApxFont *font, double size, int glyph);
void apx_glyph_out(void *cr, struct ApxFont *font, double size, int glyph, double x, double baseline, int path);
// Whether text is to be filled and stroked, by CGContextSetTextDrawingMode.
void ApxCGContextGetTextMode(CGContextRef c, bool *fill, bool *stroke);
// Around several runs that are one text, and with the save and restore of the state that they need: with a mode that clips, all of them
// together are what the text leaves of the clip afterwards.
void ApxCGContextBeginText(CGContextRef c);
void ApxCGContextEndText(CGContextRef c);
// A run as ApxCGContextDrawText has it, for the modes that clip; nothing happens in others.
void ApxCGContextClipText(CGContextRef c, struct ApxFont *font, CGFloat size, const uint16_t *text, size_t n, CGFloat x,
                          CGFloat baseline, CGFloat spacing);
// Gaussian-like blur (three box passes) of an A8 surface, sigma in pixels.
void ApxBlurA8(cairo_surface_t *surface, double sigma);
// The same of an ARGB32 surface.
void ApxBlurColors(cairo_surface_t *surface, double sigma);
// Paints source, in the user space of cr, within the clip as kCGBlendModePlusDarker does, which cairo has no operator for. mask: NULL, or its alpha
// at (x, y) in cairo's device pixels. false: what cr draws on has no pixels to read.
bool ApxPaintDarker(cairo_t *cr, cairo_pattern_t *source, double alpha, cairo_surface_t *mask, double x, double y);
// What a context has so far, also one that is no bitmap for an app, as that of a layer. NULL: there are no pixels.
CGImageRef ApxCGContextCreatePicture(CGContextRef c);
// CoreAnimation's and UIBezierPath's rounded rectangle, radii clamped to half the size.
void ApxCairoAddRoundedRect(cairo_t *cr, CGRect rect, CGFloat radius);
#ifdef __cplusplus
}
#endif
#endif
