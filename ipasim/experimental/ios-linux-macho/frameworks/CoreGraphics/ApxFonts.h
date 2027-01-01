// Which host font stands for which iOS font: shared by UIFont, CGFont and Core Text.
#import <Foundation/Foundation.h>
#include "apx.h"

typedef enum {
  ApxDesignDefault,
  ApxDesignMonospaced,
  ApxDesignSerif,
  ApxDesignRounded,
  ApxDesignMonospacedDigits
} ApxFontDesign;

// One face of a family, without a size. Immutable and shared: equal faces are the same object.
@interface ApxFontFace : NSObject {
 @public
  ApxFont *font;
  int weight;  // 100...900
  BOOL italic, system;
  ApxFontDesign design;
  double ascent, descent, leading, capHeight, xHeight;  // per point of size, descent positive
  // What an app asked for beyond the face, see faceWithWidth:.
  double width;  // as UIFontWidth
  NSArray *settings;
  NSDictionary<NSNumber *, NSNumber *> *axes;
}
@property(nonatomic, readonly) NSString *postScriptName, *familyName, *styleName;
+ (ApxFontFace *)systemFaceWithWeight:(int)weight italic:(BOOL)italic design:(ApxFontDesign)design;
// By PostScript, full or family name, any case. nil when iOS and the app's own fonts have no such name.
+ (ApxFontFace *)faceNamed:(NSString *)name;
// The nearest face of a family (or of the same system design).
- (ApxFontFace *)faceWithWeight:(int)weight italic:(BOOL)italic;
// This face of another width (of the system font only), with OpenType features ("zero=1 ss01=1"), which the settings are kept for, and with other
// values of a variable font's axes, by their tags.
- (ApxFontFace *)faceWithWidth:(double)width settings:(NSArray *)settings features:(NSString *)features axes:(NSDictionary<NSNumber *, NSNumber *> *)axes;
+ (ApxFontFace *)faceInFamily:(NSString *)family weight:(int)weight italic:(BOOL)italic;
+ (NSArray<NSString *> *)familyNames;
+ (NSArray<NSString *> *)namesInFamily:(NSString *)family;
// The host's face that shows the first of the characters this one does not show: self when there is none. It has the
// name in its file, but is in no family's list.
- (ApxFontFace *)faceForCharacters:(NSString *)text;
// Adds every face of a font file. The files of UIAppFonts are added by themselves.
+ (NSArray<ApxFontFace *> *)registerFile:(NSString *)path;
@end
