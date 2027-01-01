#ifndef IOSURFACE_PRIVATE_H
#define IOSURFACE_PRIVATE_H
#import <IOSurface/IOSurface.h>
typedef struct _cairo_surface cairo_surface_t;
@interface IOSurface (Apx)
- (void)_apxWork:(int)by;                       // Metal: command buffers that were committed and are not done use it (1), or one is done (-1)
- (void)_apxShown:(int)by;                      // Core Animation: a layer has it as its contents
- (cairo_surface_t *)_apxPicture;  // for the renderer, once Metal is done with it; NULL: a pixel format that is not shown. Not retained
@end
#endif
