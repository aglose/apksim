#import "GAPhotoLibrary.h"

@implementation GAPhoto

- (instancetype)initWithTitle:(NSString *)title kind:(GAPhotoKind)kind seed:(uint32_t)seed date:(NSDate *)date {
  if ((self = [super init])) {
    _title = [title copy];
    _identifier = [[title.lowercaseString stringByReplacingOccurrencesOfString:@" & " withString:@"-"]
        stringByReplacingOccurrencesOfString:@" " withString:@"-"];
    _kind = kind;
    _seed = seed;
    _date = date;
    // Every third picture is upright.
    BOOL upright = kind >= GAPhotoKindDunes && seed % 3 == 2;
    _pixelSize = upright ? CGSizeMake(480, 640) : CGSizeMake(640, 480);
  }
  return self;
}

- (BOOL)isEqual:(id)object {
  return [object isKindOfClass:GAPhoto.class] && [self.identifier isEqualToString:[object identifier]];
}

- (NSUInteger)hash {
  return self.identifier.hash;
}

@end

@implementation GAAlbum

- (instancetype)initWithTitle:(NSString *)title photos:(NSArray<GAPhoto *> *)photos {
  if ((self = [super init])) {
    _title = [title copy];
    _photos = [photos copy];
  }
  return self;
}

@end

@implementation GAPhotoLibrary

+ (GAPhotoLibrary *)sharedLibrary {
  static GAPhotoLibrary *library;
  static dispatch_once_t token;
  dispatch_once(&token, ^{ library = [[self alloc] init]; });
  return library;
}

- (instancetype)init {
  if ((self = [super init])) {
    NSDateComponents *start = [[NSDateComponents alloc] init];
    start.year = 2023;
    start.month = 1;
    start.day = 30;
    start.hour = 9;
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    __auto_type day = [calendar dateFromComponents:start];

    NSArray<GAPhoto *> *charts = @[
      [[GAPhoto alloc] initWithTitle:@"Colour Bars" kind:GAPhotoKindBars seed:0 date:day],
      [[GAPhoto alloc] initWithTitle:@"Blend Modes" kind:GAPhotoKindBlend seed:0 date:day],
      [[GAPhoto alloc] initWithTitle:@"Clip & Turn" kind:GAPhotoKindClip seed:0 date:day],
    ];

    NSArray<NSString *> *names = @[ @"Dunes", @"Harbour", @"Aurora" ];
    NSMutableArray<GAPhoto *> *scenes = [NSMutableArray array];
    for (uint32_t i = 0; i < 48; i++) {
      NSString *title = [NSString stringWithFormat:@"%@ %u", names[i % 3], i / 3 + 1];
      NSDate *date = [calendar dateByAddingUnit:NSCalendarUnitDay value:i + 1 toDate:day options:0];
      [scenes addObject:[[GAPhoto alloc] initWithTitle:title
                                                  kind:GAPhotoKindDunes + (NSInteger)(i % 3)
                                                  seed:i * 7 + 3
                                                  date:date]];
    }
    _albums = @[
      [[GAAlbum alloc] initWithTitle:@"Test Charts" photos:charts],
      [[GAAlbum alloc] initWithTitle:@"Scenes" photos:scenes],
    ];
  }
  return self;
}

- (NSArray<GAPhoto *> *)allPhotos {
  return [self.albums valueForKeyPath:@"@unionOfArrays.photos"];
}

- (NSIndexPath *)indexPathOfPhoto:(GAPhoto *)photo {
  __block NSIndexPath *path = nil;
  [self.albums enumerateObjectsUsingBlock:^(GAAlbum *album, NSUInteger section, BOOL *stop) {
    NSUInteger item = [album.photos indexOfObject:photo];
    if (item != NSNotFound) {
      path = [NSIndexPath indexPathForItem:(NSInteger)item inSection:(NSInteger)section];
      *stop = YES;
    }
  }];
  return path;
}

@end
