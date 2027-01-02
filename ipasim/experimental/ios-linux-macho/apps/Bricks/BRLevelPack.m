#import "BRLevelPack.h"

@implementation BRLevelPack

static UIColor *ColorFromString(NSString *hex)
{
  unsigned int value = 0;
  if (![[NSScanner scannerWithString:hex] scanHexInt:&value])
    return [UIColor magentaColor];
  return [UIColor colorWithRed:(value >> 16) / 255.0f green:((value >> 8) & 255) / 255.0f blue:(value & 255) / 255.0f alpha:1.0f];
}

+ (BRLevelPack *)mainPack
{
  static BRLevelPack *pack = nil;
  @synchronized(self) {
    if (pack == nil)
      pack = [[self alloc] init];
  }
  return pack;
}

- (id)init
{
  if ((self = [super init])) {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"Levels" ofType:@"plist"];
    NSDictionary *file = [NSDictionary dictionaryWithContentsOfFile:path];
    levels = [[file objectForKey:@"Levels"] retain];
    NSAssert([levels count] > 0, @"Levels.plist is missing or empty");

    NSMutableDictionary *parsed = [[NSMutableDictionary alloc] init];
    NSDictionary *strings = [file objectForKey:@"Colors"];
    NSEnumerator *keys = [strings keyEnumerator];
    NSString *key;
    while ((key = [keys nextObject]) != nil)
      [parsed setObject:ColorFromString([strings objectForKey:key]) forKey:key];
    colors = [parsed copy];
    [parsed release];
  }
  return self;
}

- (void)dealloc
{
  [levels release];
  [colors release];
  [super dealloc];
}

- (NSUInteger)count
{
  return [levels count];
}

- (NSDictionary *)level:(NSUInteger)number
{
  return [levels objectAtIndex:(number - 1) % [levels count]];
}

- (NSString *)nameOfLevel:(NSUInteger)number
{
  return [[self level:number] objectForKey:@"Name"];
}

- (void)loadLevel:(NSUInteger)number intoWorld:(BRWorld *)world
{
  NSDictionary *level = [self level:number];
  /* Each round through all the levels is a tenth faster. */
  float speed = [[level objectForKey:@"Speed"] floatValue] * powf(1.1f, (number - 1) / [levels count]);
  BRWorldReset(world, speed);
  int row = 0;
  for (NSString *bricks in [level objectForKey:@"Rows"])
    BRWorldAddRow(world, row++, [bricks cStringUsingEncoding:NSASCIIStringEncoding]);
}

- (UIColor *)colorOfBrick:(char)kind
{
  UIColor *color = [colors objectForKey:[NSString stringWithFormat:@"%c", kind]];
  return color ? color : [UIColor whiteColor];
}

@end
