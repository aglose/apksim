#import "NTENote.h"

static NSString *const kIdentifierKey = @"identifier";
static NSString *const kCreatedKey = @"created";
static NSString *const kModifiedKey = @"modified";
static NSString *const kTextKey = @"text";
static NSString *const kPinnedKey = @"pinned";
static NSString *const kPinnedOrderKey = @"pinnedOrder";

@interface NTENote ()
@property (nonatomic, readwrite, copy) NSUUID *identifier;
@property (nonatomic, readwrite, copy) NSDate *created;
@end

@implementation NTENote

- (instancetype)init {
    return [self initWithText:@"" date:[NSDate date]];
}

- (instancetype)initWithText:(NSString *)text date:(NSDate *)date {
    if ((self = [super init])) {
        _identifier = [NSUUID UUID];
        _text = [text copy];
        _created = [date copy];
        _modified = [date copy];
    }
    return self;
}

#pragma mark - NSSecureCoding

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (nullable instancetype)initWithCoder:(NSCoder *)coder {
    NSUUID *identifier = [coder decodeObjectOfClass:[NSUUID class] forKey:kIdentifierKey];
    NSString *text = [coder decodeObjectOfClass:[NSString class] forKey:kTextKey];
    if (!identifier || !text) return nil;
    NSDate *created = [coder decodeObjectOfClass:[NSDate class] forKey:kCreatedKey] ?: [NSDate date];
    if ((self = [self initWithText:text date:created])) {
        _identifier = [identifier copy];
        _modified = [[coder decodeObjectOfClass:[NSDate class] forKey:kModifiedKey] ?: created copy];
        _pinned = [coder decodeBoolForKey:kPinnedKey];
        _pinnedOrder = [coder decodeIntegerForKey:kPinnedOrderKey];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.identifier forKey:kIdentifierKey];
    [coder encodeObject:self.text forKey:kTextKey];
    [coder encodeObject:self.created forKey:kCreatedKey];
    [coder encodeObject:self.modified forKey:kModifiedKey];
    [coder encodeBool:self.pinned forKey:kPinnedKey];
    [coder encodeInteger:self.pinnedOrder forKey:kPinnedOrderKey];
}

- (id)copyWithZone:(nullable NSZone *)zone {
    NTENote *copy = [[[self class] allocWithZone:zone] initWithText:self.text date:self.created];
    copy.identifier = self.identifier;
    copy.modified = self.modified;
    copy.pinned = self.pinned;
    copy.pinnedOrder = self.pinnedOrder;
    return copy;
}

#pragma mark - Equality

- (BOOL)isEqual:(id)object {
    return object == self || ([object isKindOfClass:[NTENote class]] && [self.identifier isEqual:[object identifier]]);
}

- (NSUInteger)hash {
    return self.identifier.hash;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@ %p: \"%@\"%@>", NSStringFromClass([self class]), self, self.title,
                                      self.pinned ? @" pinned" : @""];
}

#pragma mark - What the list shows

/// The lines that are not blank, trimmed; at most `limit` of them.
- (NSArray<NSString *> *)filledLinesWithLimit:(NSUInteger)limit {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSCharacterSet *blanks = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    [self.text enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:blanks];
        if (trimmed.length > 0) [lines addObject:trimmed];
        *stop = lines.count >= limit;
    }];
    return lines;
}

- (NSString *)title {
    return [self filledLinesWithLimit:1].firstObject ?: NSLocalizedString(@"New Note", nil);
}

- (NSString *)snippet {
    NSArray<NSString *> *lines = [self filledLinesWithLimit:4];
    if (lines.count < 2) return NSLocalizedString(@"No additional text", nil);
    return [[lines subarrayWithRange:NSMakeRange(1, lines.count - 1)] componentsJoinedByString:@" "];
}

- (BOOL)isBlank {
    return [self filledLinesWithLimit:1].count == 0;
}

@end
