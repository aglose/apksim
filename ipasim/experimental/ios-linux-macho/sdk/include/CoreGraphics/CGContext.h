#ifndef CGCONTEXT_H
#define CGCONTEXT_H
#include <CoreGraphics/CGAffineTransform.h>
#include <CoreGraphics/CGColor.h>
#include <CoreGraphics/CGFont.h>
#include <CoreGraphics/CGGradient.h>
#include <CoreGraphics/CGImage.h>
#include <CoreGraphics/CGPath.h>
#include <CoreGraphics/CGPattern.h>
#include <CoreGraphics/CGShading.h>
typedef CF_ENUM(int32_t, CGPathDrawingMode) {
  kCGPathFill, kCGPathEOFill, kCGPathStroke, kCGPathFillStroke, kCGPathEOFillStroke
};
typedef CF_ENUM(int32_t, CGTextDrawingMode) {
  kCGTextFill, kCGTextStroke, kCGTextFillStroke, kCGTextInvisible, kCGTextFillClip, kCGTextStrokeClip,
  kCGTextFillStrokeClip, kCGTextClip
};
typedef CF_ENUM(int32_t, CGTextEncoding) { kCGEncodingFontSpecific, kCGEncodingMacRoman };
typedef CF_ENUM(int32_t, CGBlendMode) {
  kCGBlendModeNormal, kCGBlendModeMultiply, kCGBlendModeScreen, kCGBlendModeOverlay, kCGBlendModeDarken,
  kCGBlendModeLighten, kCGBlendModeColorDodge, kCGBlendModeColorBurn, kCGBlendModeSoftLight, kCGBlendModeHardLight,
  kCGBlendModeDifference, kCGBlendModeExclusion, kCGBlendModeHue, kCGBlendModeSaturation, kCGBlendModeColor,
  kCGBlendModeLuminosity, kCGBlendModeClear, kCGBlendModeCopy, kCGBlendModeSourceIn, kCGBlendModeSourceOut,
  kCGBlendModeSourceAtop, kCGBlendModeDestinationOver, kCGBlendModeDestinationIn, kCGBlendModeDestinationOut,
  kCGBlendModeDestinationAtop, kCGBlendModeXOR, kCGBlendModePlusDarker, kCGBlendModePlusLighter
};
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGContextGetTypeID(void) CF_SWIFT_NAME(getter:CGContext.typeID());
CG_EXTERN CGContextRef _Nullable CGContextRetain(CGContextRef _Nullable c);
CG_EXTERN void CGContextRelease(CGContextRef _Nullable c);
CG_EXTERN void CGContextFlush(CGContextRef c) CF_SWIFT_NAME(CGContext.flush(self:));
CG_EXTERN void CGContextSynchronize(CGContextRef c) CF_SWIFT_NAME(CGContext.synchronize(self:));
// State
CG_EXTERN void CGContextSaveGState(CGContextRef c) CF_SWIFT_NAME(CGContext.saveGState(self:));
CG_EXTERN void CGContextRestoreGState(CGContextRef c) CF_SWIFT_NAME(CGContext.restoreGState(self:));
CG_EXTERN void CGContextSetLineWidth(CGContextRef c, CGFloat width);
CG_EXTERN void CGContextSetLineCap(CGContextRef c, CGLineCap cap) CF_SWIFT_NAME(CGContext.setLineCap(self:_:));
CG_EXTERN void CGContextSetLineJoin(CGContextRef c, CGLineJoin join) CF_SWIFT_NAME(CGContext.setLineJoin(self:_:));
CG_EXTERN void CGContextSetMiterLimit(CGContextRef c, CGFloat limit);
CG_EXTERN void CGContextSetLineDash(CGContextRef c, CGFloat phase, const CGFloat *_Nullable lengths, size_t count);
CG_EXTERN void CGContextSetFlatness(CGContextRef c, CGFloat flatness);
CG_EXTERN void CGContextSetAlpha(CGContextRef c, CGFloat alpha);
CG_EXTERN void CGContextSetBlendMode(CGContextRef c, CGBlendMode mode) CF_SWIFT_NAME(CGContext.setBlendMode(self:_:));
CG_EXTERN void CGContextSetShouldAntialias(CGContextRef c, bool shouldAntialias);
CG_EXTERN void CGContextSetAllowsAntialiasing(CGContextRef c, bool allowsAntialiasing);
CG_EXTERN void CGContextSetInterpolationQuality(CGContextRef c, CGInterpolationQuality quality)
    CF_SWIFT_NAME(setter:CGContext.interpolationQuality(self:_:));
CG_EXTERN CGInterpolationQuality CGContextGetInterpolationQuality(CGContextRef c)
    CF_SWIFT_NAME(getter:CGContext.interpolationQuality(self:));
CG_EXTERN void CGContextSetRenderingIntent(CGContextRef c, CGColorRenderingIntent intent)
    CF_SWIFT_NAME(CGContext.setRenderingIntent(self:_:));
CG_EXTERN void CGContextSetShadow(CGContextRef c, CGSize offset, CGFloat blur) CF_SWIFT_NAME(CGContext.setShadow(self:offset:blur:));
CG_EXTERN void CGContextSetShadowWithColor(CGContextRef c, CGSize offset, CGFloat blur, CGColorRef _Nullable color);
// Transform
CG_EXTERN void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy);
CG_EXTERN void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty);
CG_EXTERN void CGContextRotateCTM(CGContextRef c, CGFloat angle);
CG_EXTERN void CGContextConcatCTM(CGContextRef c, CGAffineTransform transform);
CG_EXTERN CGAffineTransform CGContextGetCTM(CGContextRef c) CF_SWIFT_NAME(getter:CGContext.ctm(self:));
CG_EXTERN CGAffineTransform CGContextGetUserSpaceToDeviceSpaceTransform(CGContextRef c)
    CF_SWIFT_NAME(getter:CGContext.userSpaceToDeviceSpaceTransform(self:));
CG_EXTERN CGPoint CGContextConvertPointToDeviceSpace(CGContextRef c, CGPoint point);
CG_EXTERN CGPoint CGContextConvertPointToUserSpace(CGContextRef c, CGPoint point);
CG_EXTERN CGSize CGContextConvertSizeToDeviceSpace(CGContextRef c, CGSize size);
CG_EXTERN CGSize CGContextConvertSizeToUserSpace(CGContextRef c, CGSize size);
CG_EXTERN CGRect CGContextConvertRectToDeviceSpace(CGContextRef c, CGRect rect);
CG_EXTERN CGRect CGContextConvertRectToUserSpace(CGContextRef c, CGRect rect);
// Path
CG_EXTERN void CGContextBeginPath(CGContextRef c) CF_SWIFT_NAME(CGContext.beginPath(self:));
CG_EXTERN void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y);
CG_EXTERN void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y);
CG_EXTERN void CGContextAddCurveToPoint(CGContextRef c, CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y,
                                        CGFloat x, CGFloat y);
CG_EXTERN void CGContextAddQuadCurveToPoint(CGContextRef c, CGFloat cpx, CGFloat cpy, CGFloat x, CGFloat y);
CG_EXTERN void CGContextClosePath(CGContextRef c) CF_SWIFT_NAME(CGContext.closePath(self:));
CG_EXTERN void CGContextAddRect(CGContextRef c, CGRect rect) CF_SWIFT_NAME(CGContext.addRect(self:_:));
CG_EXTERN void CGContextAddRects(CGContextRef c, const CGRect *_Nullable rects, size_t count);
CG_EXTERN void CGContextAddLines(CGContextRef c, const CGPoint *_Nullable points, size_t count);
CG_EXTERN void CGContextAddEllipseInRect(CGContextRef c, CGRect rect);
CG_EXTERN void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat radius, CGFloat startAngle,
                               CGFloat endAngle, int clockwise);
CG_EXTERN void CGContextAddArcToPoint(CGContextRef c, CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2, CGFloat radius);
CG_EXTERN void CGContextAddPath(CGContextRef c, CGPathRef path) CF_SWIFT_NAME(CGContext.addPath(self:_:));
CG_EXTERN void CGContextReplacePathWithStrokedPath(CGContextRef c) CF_SWIFT_NAME(CGContext.replacePathWithStrokedPath(self:));
CG_EXTERN bool CGContextIsPathEmpty(CGContextRef c);
CG_EXTERN CGPoint CGContextGetPathCurrentPoint(CGContextRef c);
CG_EXTERN CGRect CGContextGetPathBoundingBox(CGContextRef c);
CG_EXTERN CGPathRef _Nullable CGContextCopyPath(CGContextRef c);
CG_EXTERN bool CGContextPathContainsPoint(CGContextRef c, CGPoint point, CGPathDrawingMode mode);
// Painting
CG_EXTERN void CGContextDrawPath(CGContextRef c, CGPathDrawingMode mode);
CG_EXTERN void CGContextFillPath(CGContextRef c);
CG_EXTERN void CGContextEOFillPath(CGContextRef c);
CG_EXTERN void CGContextStrokePath(CGContextRef c) CF_SWIFT_NAME(CGContext.strokePath(self:));
CG_EXTERN void CGContextFillRect(CGContextRef c, CGRect rect);
CG_EXTERN void CGContextFillRects(CGContextRef c, const CGRect *_Nullable rects, size_t count);
CG_EXTERN void CGContextStrokeRect(CGContextRef c, CGRect rect);
CG_EXTERN void CGContextStrokeRectWithWidth(CGContextRef c, CGRect rect, CGFloat width);
CG_EXTERN void CGContextClearRect(CGContextRef c, CGRect rect);
CG_EXTERN void CGContextFillEllipseInRect(CGContextRef c, CGRect rect);
CG_EXTERN void CGContextStrokeEllipseInRect(CGContextRef c, CGRect rect);
CG_EXTERN void CGContextStrokeLineSegments(CGContextRef c, const CGPoint *_Nullable points, size_t count);
CG_EXTERN void CGContextDrawLinearGradient(CGContextRef c, CGGradientRef gradient, CGPoint startPoint, CGPoint endPoint,
                                           CGGradientDrawingOptions options)
    CF_SWIFT_NAME(CGContext.drawLinearGradient(self:_:start:end:options:));
CG_EXTERN void CGContextDrawRadialGradient(CGContextRef c, CGGradientRef gradient, CGPoint startCenter,
                                           CGFloat startRadius, CGPoint endCenter, CGFloat endRadius,
                                           CGGradientDrawingOptions options)
    CF_SWIFT_NAME(CGContext.drawRadialGradient(self:_:startCenter:startRadius:endCenter:endRadius:options:));
CG_EXTERN void CGContextDrawConicGradient(CGContextRef c, CGGradientRef gradient, CGPoint center, CGFloat angle)
    CF_SWIFT_NAME(CGContext.drawConicGradient(self:_:center:angle:));
CG_EXTERN void CGContextDrawShading(CGContextRef c, CGShadingRef shading) CF_SWIFT_NAME(CGContext.drawShading(self:_:));
CG_EXTERN void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef _Nullable image);
CG_EXTERN void CGContextDrawTiledImage(CGContextRef c, CGRect rect, CGImageRef _Nullable image);
// Clip
CG_EXTERN void CGContextClip(CGContextRef c);
CG_EXTERN void CGContextEOClip(CGContextRef c);
CG_EXTERN void CGContextResetClip(CGContextRef c) CF_SWIFT_NAME(CGContext.resetClip(self:));
CG_EXTERN void CGContextClipToRect(CGContextRef c, CGRect rect);
CG_EXTERN void CGContextClipToRects(CGContextRef c, const CGRect *rects, size_t count);
CG_EXTERN void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask);
CG_EXTERN CGRect CGContextGetClipBoundingBox(CGContextRef c);
// Colour
CG_EXTERN void CGContextSetFillColorWithColor(CGContextRef c, CGColorRef color);
CG_EXTERN void CGContextSetStrokeColorWithColor(CGContextRef c, CGColorRef color);
CG_EXTERN void CGContextSetFillColorSpace(CGContextRef c, CGColorSpaceRef space) CF_SWIFT_NAME(CGContext.setFillColorSpace(self:_:));
CG_EXTERN void CGContextSetStrokeColorSpace(CGContextRef c, CGColorSpaceRef space) CF_SWIFT_NAME(CGContext.setStrokeColorSpace(self:_:));
CG_EXTERN void CGContextSetFillColor(CGContextRef c, const CGFloat *components);
CG_EXTERN void CGContextSetStrokeColor(CGContextRef c, const CGFloat *components);
CG_EXTERN void CGContextSetFillPattern(CGContextRef c, CGPatternRef pattern, const CGFloat *components);
CG_EXTERN void CGContextSetStrokePattern(CGContextRef c, CGPatternRef pattern, const CGFloat *components);
CG_EXTERN void CGContextSetPatternPhase(CGContextRef c, CGSize phase);
CG_EXTERN void CGContextSetGrayFillColor(CGContextRef c, CGFloat gray, CGFloat alpha);
CG_EXTERN void CGContextSetGrayStrokeColor(CGContextRef c, CGFloat gray, CGFloat alpha);
CG_EXTERN void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
CG_EXTERN void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
CG_EXTERN void CGContextSetCMYKFillColor(CGContextRef c, CGFloat cyan, CGFloat magenta, CGFloat yellow, CGFloat black,
                                         CGFloat alpha);
CG_EXTERN void CGContextSetCMYKStrokeColor(CGContextRef c, CGFloat cyan, CGFloat magenta, CGFloat yellow, CGFloat black,
                                           CGFloat alpha);
// Text
CG_EXTERN void CGContextSetCharacterSpacing(CGContextRef c, CGFloat spacing);
CG_EXTERN void CGContextSetTextPosition(CGContextRef c, CGFloat x, CGFloat y);
CG_EXTERN CGPoint CGContextGetTextPosition(CGContextRef c);
CG_EXTERN void CGContextSetTextMatrix(CGContextRef c, CGAffineTransform t) CF_SWIFT_NAME(setter:CGContext.textMatrix(self:_:));
CG_EXTERN CGAffineTransform CGContextGetTextMatrix(CGContextRef c) CF_SWIFT_NAME(getter:CGContext.textMatrix(self:));
CG_EXTERN void CGContextSetTextDrawingMode(CGContextRef c, CGTextDrawingMode mode) CF_SWIFT_NAME(CGContext.setTextDrawingMode(self:_:));
CG_EXTERN void CGContextSetFont(CGContextRef c, CGFontRef font) CF_SWIFT_NAME(CGContext.setFont(self:_:));
CG_EXTERN void CGContextSetFontSize(CGContextRef c, CGFloat size);
CG_EXTERN void CGContextSelectFont(CGContextRef c, const char *_Nullable name, CGFloat size, CGTextEncoding textEncoding) CF_SWIFT_UNAVAILABLE("Use Core Text");
CG_EXTERN void CGContextShowText(CGContextRef c, const char *_Nullable string, size_t length) CF_SWIFT_UNAVAILABLE("Use Core Text");
CG_EXTERN void CGContextBeginPage(CGContextRef c, const CGRect *_Nullable mediaBox) CF_SWIFT_NAME(CGContext.beginPage(self:mediaBox:));
CG_EXTERN void CGContextEndPage(CGContextRef c) CF_SWIFT_NAME(CGContext.endPage(self:));
CG_EXTERN void CGContextShowGlyphsAtPositions(CGContextRef c, const CGGlyph *_Nullable glyphs, const CGPoint *_Nullable Lpositions,
                                              size_t count);
CG_EXTERN void CGContextShowTextAtPoint(CGContextRef c, CGFloat x, CGFloat y, const char *_Nullable string, size_t length) CF_SWIFT_UNAVAILABLE("Use Core Text");
CG_EXTERN void CGContextSetShouldSmoothFonts(CGContextRef c, bool shouldSmoothFonts);
CG_EXTERN void CGContextSetAllowsFontSmoothing(CGContextRef c, bool allowsFontSmoothing);
CG_EXTERN void CGContextSetShouldSubpixelPositionFonts(CGContextRef c, bool shouldSubpixelPositionFonts);
CG_EXTERN void CGContextSetAllowsFontSubpixelPositioning(CGContextRef c, bool allowsFontSubpixelPositioning);
CG_EXTERN void CGContextSetShouldSubpixelQuantizeFonts(CGContextRef c, bool shouldSubpixelQuantizeFonts);
CG_EXTERN void CGContextSetAllowsFontSubpixelQuantization(CGContextRef c, bool allowsFontSubpixelQuantization);
// Transparency layers
CG_EXTERN void CGContextBeginTransparencyLayer(CGContextRef c, CFDictionaryRef _Nullable auxiliaryInfo);
CG_EXTERN void CGContextBeginTransparencyLayerWithRect(CGContextRef c, CGRect rect, CFDictionaryRef _Nullable auxInfo);
CG_EXTERN void CGContextEndTransparencyLayer(CGContextRef c) CF_SWIFT_NAME(CGContext.endTransparencyLayer(self:));
CG_END_AUDITED
#endif
