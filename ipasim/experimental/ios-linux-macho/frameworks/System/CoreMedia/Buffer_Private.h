#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
#include "apx.h"

// What carries attachments: pixel, block and sample buffers.
@interface ApxMediaBuffer : NSObject {
 @package
  NSMutableDictionary *_attached[2];  // by CVAttachmentMode, whose values are CMAttachmentMode's too
}
@end
static inline id ns(CFTypeRef object) { return (__bridge id)object; }
