#import <AVFoundation/AVFoundation.h>
@implementation AVSpeechSynthesisMarker
- (instancetype)init {
  if ((self = [super init])) {
    _bookmarkName = _phoneme = @"";
    _textRange = NSMakeRange(NSNotFound, 0);
  }
  return self;
}
- (instancetype)initWithMarkerType:(AVSpeechSynthesisMarkerMark)type forTextRange:(NSRange)range atByteSampleOffset:(NSUInteger)offset {
  if ((self = [self init])) {
    _mark = type;
    _textRange = range;
    _byteSampleOffset = offset;
  }
  return self;
}
- (instancetype)initWithWordRange:(NSRange)range atByteSampleOffset:(NSInteger)offset {
  return [self initWithMarkerType:AVSpeechSynthesisMarkerMarkWord forTextRange:range atByteSampleOffset:(NSUInteger)MAX(0, offset)];
}
- (instancetype)initWithSentenceRange:(NSRange)range atByteSampleOffset:(NSInteger)offset {
  return [self initWithMarkerType:AVSpeechSynthesisMarkerMarkSentence forTextRange:range atByteSampleOffset:(NSUInteger)MAX(0, offset)];
}
- (instancetype)initWithParagraphRange:(NSRange)range atByteSampleOffset:(NSInteger)offset {
  return [self initWithMarkerType:AVSpeechSynthesisMarkerMarkParagraph forTextRange:range atByteSampleOffset:(NSUInteger)MAX(0, offset)];
}
- (instancetype)initWithPhonemeString:(NSString *)phoneme atByteSampleOffset:(NSInteger)offset {
  if ((self = [self initWithMarkerType:AVSpeechSynthesisMarkerMarkPhoneme forTextRange:NSMakeRange(NSNotFound, 0) atByteSampleOffset:(NSUInteger)MAX(0, offset)]))
    _phoneme = [phoneme copy] ?: @"";
  return self;
}
- (instancetype)initWithBookmarkName:(NSString *)name atByteSampleOffset:(NSInteger)offset {
  if ((self = [self initWithMarkerType:AVSpeechSynthesisMarkerMarkBookmark forTextRange:NSMakeRange(NSNotFound, 0) atByteSampleOffset:(NSUInteger)MAX(0, offset)]))
    _bookmarkName = [name copy] ?: @"";
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  AVSpeechSynthesisMarker *m = [[self.class alloc] initWithMarkerType:_mark forTextRange:_textRange atByteSampleOffset:_byteSampleOffset];
  m.phoneme = _phoneme;
  m.bookmarkName = _bookmarkName;
  return m;
}
- (BOOL)isEqual:(id)object {
  if (![object isKindOfClass:AVSpeechSynthesisMarker.class]) return NO;
  AVSpeechSynthesisMarker *m = object;
  return m.mark == _mark && NSEqualRanges(m.textRange, _textRange) && m.byteSampleOffset == _byteSampleOffset &&
         [m.phoneme isEqual:_phoneme] && [m.bookmarkName isEqual:_bookmarkName];
}
- (NSUInteger)hash { return (NSUInteger)_mark * 31 + _textRange.location * 7 + _byteSampleOffset; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_mark forKey:@"mark"];
  [c encodeObject:[NSValue valueWithRange:_textRange] forKey:@"range"];
  [c encodeInteger:(NSInteger)_byteSampleOffset forKey:@"offset"];
  [c encodeObject:_phoneme forKey:@"phoneme"];
  [c encodeObject:_bookmarkName forKey:@"bookmark"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSValue *range = [c decodeObjectOfClass:NSValue.class forKey:@"range"];
  if ((self = [self initWithMarkerType:[c decodeIntegerForKey:@"mark"]
                          forTextRange:range ? range.rangeValue : NSMakeRange(NSNotFound, 0)
                    atByteSampleOffset:(NSUInteger)[c decodeIntegerForKey:@"offset"]])) {
    _phoneme = [c decodeObjectOfClass:NSString.class forKey:@"phoneme"] ?: @"";
    _bookmarkName = [c decodeObjectOfClass:NSString.class forKey:@"bookmark"] ?: @"";
  }
  return self;
}
@end
