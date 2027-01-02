#ifndef APX_AVSPEECHSYNTHESISMARKER_H
#define APX_AVSPEECHSYNTHESISMARKER_H
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, AVSpeechSynthesisMarkerMark) {  // UNDOCUMENTED: the numbers
  AVSpeechSynthesisMarkerMarkWord,
  AVSpeechSynthesisMarkerMarkSentence,
  AVSpeechSynthesisMarkerMarkParagraph,
  AVSpeechSynthesisMarkerMarkPhoneme,
  AVSpeechSynthesisMarkerMarkBookmark,
} NS_SWIFT_NAME(AVSpeechSynthesisMarker.Mark);
@interface AVSpeechSynthesisMarker : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithMarkerType:(AVSpeechSynthesisMarkerMark)type
                      forTextRange:(NSRange)range
                atByteSampleOffset:(NSUInteger)byteSampleOffset;
- (instancetype)initWithWordRange:(NSRange)range atByteSampleOffset:(NSInteger)byteSampleOffset;
- (instancetype)initWithSentenceRange:(NSRange)range atByteSampleOffset:(NSInteger)byteSampleOffset;
- (instancetype)initWithParagraphRange:(NSRange)range atByteSampleOffset:(NSInteger)byteSampleOffset;
- (instancetype)initWithPhonemeString:(NSString *)phoneme atByteSampleOffset:(NSInteger)byteSampleOffset;
- (instancetype)initWithBookmarkName:(NSString *)mark atByteSampleOffset:(NSInteger)byteSampleOffset;
@property (nonatomic, assign) AVSpeechSynthesisMarkerMark mark;
@property (nonatomic, copy) NSString *bookmarkName;
@property (nonatomic, copy) NSString *phoneme;
@property (nonatomic, assign) NSRange textRange;
@property (nonatomic, assign) NSUInteger byteSampleOffset;
@end
NS_ASSUME_NONNULL_END
#endif
