// NSBundle: an app's or a framework's folder, its Info.plist, resources and texts. APX_NO_ARC
#import "Foundation_Private.h"
#include <dirent.h>
#include <objc/runtime.h>
#include <sys/stat.h>
#include <unistd.h>

NSNotificationName const NSBundleDidLoadNotification = @"NSBundleDidLoadNotification";
NSString *const NSLoadedClasses = @"NSLoadedClasses";

extern void *dlopen(const char *path, int mode);
extern char *dlerror(void);
extern uint32_t _dyld_image_count(void);
extern const char *_dyld_get_image_name(uint32_t i);
extern const void *_dyld_get_image_header(uint32_t i);
extern intptr_t _dyld_get_image_vmaddr_slide(uint32_t i);

// ---- Texts with plurals: what a .stringsdict entry gives; formatting it chooses the variants ----
@interface __NSLocalizedString : NSString {
  @package
  NSString *_plain;
  NSDictionary *_config;
  NSString *_language;
}
@end
@implementation __NSLocalizedString
- (void)dealloc { [_plain release]; [_config release]; [_language release]; [super dealloc]; }
- (NSUInteger)length { return [_plain length]; }
- (unichar)characterAtIndex:(NSUInteger)i { return [_plain characterAtIndex:i]; }
- (void)getCharacters:(unichar *)out range:(NSRange)r { [_plain getCharacters:out range:r]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end
// The CLDR category of a whole number, for the languages most apps have.
static NSString *plural(NSString *language, unsigned long long n) {
  const char *l = [[language lowercaseString] UTF8String] ?: "en";
  unsigned m10 = n % 10, m100 = n % 100;
  BOOL teens = m100 >= 11 && m100 <= 14, few = m10 >= 2 && m10 <= 4 && !(m100 >= 12 && m100 <= 14);
#define IS(x) (!strncmp(l, x, 2) && (!l[2] || l[2] == '-' || l[2] == '_'))
  if (IS("ja") || IS("zh") || IS("ko") || IS("vi") || IS("th") || IS("id") || IS("ms")) return @"other";
  if (IS("fr") || (IS("pt") && !strstr(l, "pt-pt")) || IS("hi") || IS("bn") || IS("fa"))
    return n <= 1 ? @"one" : @"other";
  if (IS("ru") || IS("uk") || IS("be"))
    return m10 == 1 && m100 != 11 ? @"one" : few ? @"few" : @"many";
  if (IS("sr") || IS("hr") || IS("bs")) return m10 == 1 && m100 != 11 ? @"one" : few ? @"few" : @"other";
  if (IS("pl")) return n == 1 ? @"one" : few ? @"few" : @"many";
  if (IS("cs") || IS("sk")) return n == 1 ? @"one" : n >= 2 && n <= 4 ? @"few" : @"other";
  if (IS("lt")) return m100 >= 11 && m100 <= 19 ? @"other" : m10 == 1 ? @"one" : m10 ? @"few" : @"other";
  if (IS("lv")) return !m10 || (m100 >= 11 && m100 <= 19) ? @"zero" : m10 == 1 ? @"one" : @"other";
  if (IS("ro")) return n == 1 ? @"one" : !n || (m100 >= 1 && m100 <= 19) ? @"few" : @"other";
  if (IS("ar"))
    return n < 3                     ? (n ? n == 1 ? @"one" : @"two" : @"zero")
           : m100 >= 3 && m100 <= 10 ? @"few"
           : m100 >= 11              ? @"many"
                                     : @"other";
  if (IS("he")) return n == 1 ? @"one" : n == 2 ? @"two" : @"other";
  if (IS("sl")) return m100 == 1 ? @"one" : m100 == 2 ? @"two" : m100 == 3 || m100 == 4 ? @"few" : @"other";
  if (IS("is") || IS("mk")) return m10 == 1 && m100 != 11 ? @"one" : @"other";
  (void)teens;
  return n == 1 ? @"one" : @"other";
}
// Writes `format` with every conversion numbered and every %#@name@ replaced by its variant. next: the next argument;
// fixed: the argument all conversions without a number refer to (inside a variant), or -1.
static void expand(APXBuf *b, __NSLocalizedString *s, NSString *format, int *next, int fixed, const int64_t *args,
                   int depth) {
  APXStr f = APXStrOpen(format);
  for (NSUInteger i = 0; i < f.n; i++) {
    uint16_t c = APXAt(&f, i);
    if (c != '%' || i + 1 >= f.n) { APXBufUTF16(b, &c, 1); continue; }
    if (APXAt(&f, i + 1) == '%') { APXBufAscii(b, "%%", 2); i++; continue; }
    NSUInteger j = i + 1, digits = 0;
    int number = 0;
    while (j < f.n && APXAt(&f, j) >= '0' && APXAt(&f, j) <= '9') {
      number = number * 10 + APXAt(&f, j++) - '0';
      digits++;
    }
    BOOL numbered = digits && j < f.n && APXAt(&f, j) == '$';
    if (numbered) j++;
    else j = i + 1;
    int arg = numbered ? number - 1 : fixed >= 0 ? fixed : (*next)++;
    char t[16];
    if (j + 1 < f.n && APXAt(&f, j) == '#' && APXAt(&f, j + 1) == '@') {
      NSRange end = [format rangeOfString:@"@" options:NSLiteralSearch range:NSMakeRange(j + 2, f.n - j - 2)];
      if (end.location != NSNotFound) {
        NSDictionary *v =
            [s->_config objectForKey:[format substringWithRange:NSMakeRange(j + 2, end.location - j - 2)]];
        NSString *type = [v objectForKey:@"NSStringFormatValueTypeKey"] ?: @"d", *variant = nil;
        if ([[v objectForKey:@"NSStringFormatSpecTypeKey"] isEqual:@"NSStringDeviceSpecificRuleType"]) {
          variant = [v objectForKey:@"iphone"];
          if (!numbered && fixed < 0) (*next)--;
        } else {
          int64_t n = args[arg];
          if ([type hasSuffix:@"f"]) { double d; memcpy(&d, &n, 8); n = d == floor(d) ? (int64_t)d : -1; }
          else if ([type isEqualToString:@"@"]) n = [(NSNumber *)(void *)n longLongValue];
          else if (![type hasPrefix:@"l"] && ![type hasPrefix:@"q"] && ![type hasPrefix:@"z"]) n = (int32_t)n;
          if (!n) variant = [v objectForKey:@"zero"];
          if (!variant)
            variant =
                [v objectForKey:n == -1 && [type hasSuffix:@"f"] ? @"other"
                                                                 : plural(s->_language, (unsigned long long)llabs(n))];
        }
        if (!variant) variant = [v objectForKey:@"other"];
        if (variant && depth < 8) expand(b, s, variant, next, arg, args, depth + 1);
        i = end.location;
        continue;
      }
    }
    APXBufAscii(b, t, (NSUInteger)snprintf(t, sizeof t, "%%%d$", arg + 1));
    i = j - 1;
  }
  APXStrClose(&f);
}
// The plain format to use in place of a localized one (NSStringFormat.m). args: the argument area, 8 bytes each.
NSString *APXLocalizedFormat(NSString *format, const void *args) {
  if (object_getClass(format) != [__NSLocalizedString class]) return format;
  APXBuf b = {0};
  int next = 0;
  expand(&b, (__NSLocalizedString *)format, format, &next, -1, args, 0);
  return APXBufString(&b);
}

// ---- NSBundle ----
#define SYSTEM_FRAMEWORKS @"/System/Library/Frameworks/"
// A client can load the pasteboard bundle by path before looking up its
// class. Its code is already in ApksimKit. UNDOCUMENTED: the synthesized
// bundle identifier follows the naming convention of the public frameworks.
#define PASTEBOARD_FRAMEWORK @"/System/Library/PrivateFrameworks/Pasteboard.framework"
static BOOL kitFramework(NSString *path) {
  return [path hasPrefix:SYSTEM_FRAMEWORKS] || [path isEqualToString:PASTEBOARD_FRAMEWORK];
}
NSString *apx_kit_string(NSString *english);  // UIKit's words, in the app's language

@implementation NSBundle {
  NSString *_path, *_inner, *_resources;  // the last two are the folder itself, but for a bundle in the Mac's form
  NSDictionary *_info, *_localizedInfo;
  NSMutableDictionary *_tables, *_folders;
  NSArray *_localizations, *_preferred;
  BOOL _loaded;
}
static BOOL holds(NSString *folder, NSString *name) {
  return !access([[folder stringByAppendingPathComponent:name] fileSystemRepresentation], F_OK);
}
static NSMutableDictionary *bundles;  // path -> bundle
static NSBundle *main_bundle;
+ (void)initialize { if (!bundles) bundles = [[NSMutableDictionary alloc] init]; }
+ (NSBundle *)mainBundle {
  @synchronized(bundles) {
    if (!main_bundle) {
      const char *p = apx_param("bundlePath");
      NSString *path = p && *p ? [NSString stringWithUTF8String:p] : @"/";
      main_bundle = [self _apxAt:path];
      main_bundle->_loaded = YES;
    }
  }
  return main_bundle;
}
+ (NSBundle *)_apxAt:(NSString *)path {  // whether or not the folder is there
  path = [path stringByStandardizingPath];
  @synchronized(bundles) {
    NSBundle *b = [bundles objectForKey:path];
    if (!b) {
      b = [[self alloc] init];
      b->_path = [path copy];
      if ([path isEqualToString:PASTEBOARD_FRAMEWORK]) b->_loaded = YES;
      // The form of the Mac is good on iOS as well, and some libraries come with such bundles. But a book has contents
      // too.
      NSString *inner = [path stringByAppendingPathComponent:@"Contents"];
      BOOL mac = !holds(path, @"Info.plist") && (holds(inner, @"Info.plist") || holds(inner, @"Resources"));
      b->_inner = [mac ? inner : path copy];
      b->_resources = [mac ? [inner stringByAppendingPathComponent:@"Resources"] : path copy];
      [bundles setObject:b forKey:path];
      [b release];
    }
    return b;
  }
}
- (id)init { return [super init]; }
- (id)initWithPath:(NSString *)path {
  struct stat st;
  Class c = [self class];
  [self release];
  if (![path isEqualToString:PASTEBOARD_FRAMEWORK] &&
      (!path || stat([path fileSystemRepresentation], &st) || !S_ISDIR(st.st_mode))) return nil;
  return [[c _apxAt:path] retain];
}
- (id)initWithURL:(NSURL *)url { return [self initWithPath:[url path]]; }
+ (id)bundleWithPath:(NSString *)path { return [[[self alloc] initWithPath:path] autorelease]; }
+ (id)bundleWithURL:(NSURL *)url { return [[[self alloc] initWithPath:[url path]] autorelease]; }
- (void)dealloc {
  [_path release];
  [_inner release];
  [_resources release];
  [_info release];
  [_localizedInfo release];
  [_tables release];
  [_folders release];
  [_localizations release];
  [_preferred release];
  [super dealloc];
}

// The image that has an address, from the segments of the loaded ones.
struct header { uint32_t magic, cpu, sub, type, ncmds, size, flags, reserved; };
struct segment { uint32_t cmd, size; char name[16]; uint64_t addr, vmsize, offset, filesize; };
const char *APXImageOf(const void *address) {
  for (uint32_t i = 0, n = _dyld_image_count(); i < n; i++) {
    const struct header *h = _dyld_get_image_header(i);
    intptr_t slide = _dyld_get_image_vmaddr_slide(i);
    if (!h || h->magic != 0xfeedfacf) continue;
    const char *p = (const char *)(h + 1);
    for (uint32_t c = 0; c < h->ncmds; c++) {
      const struct segment *s = (const struct segment *)p;
      if (s->cmd == 0x19 && s->filesize && (uintptr_t)address - (uintptr_t)(s->addr + (uint64_t)slide) < s->vmsize)
        return _dyld_get_image_name(i);
      p += s->size;
    }
  }
  return NULL;
}
static NSString *framework_folder(NSString *executable) {
  NSString *dir = [executable stringByDeletingLastPathComponent];
  return [@[@"framework", @"app", @"bundle", @"appex", @"xctest"] containsObject:[dir pathExtension]] ? dir : nil;
}
+ (NSBundle *)bundleForClass:(Class)c {
  for (; c; c = class_getSuperclass(c)) {
    const char *image = APXImageOf(c);
    if (!image) continue;  // made at run time
    NSString *path = [NSString stringWithUTF8String:image], *dir = framework_folder(path);
    if (dir) return [self _apxAt:dir];
    if ([path hasPrefix:[[self mainBundle] bundlePath]] || ![[path lastPathComponent] hasPrefix:@"ApksimKit"]) break;
    NSString *file = path.lastPathComponent.stringByDeletingPathExtension;
    if ([file hasPrefix:@"ApksimKit-"])  // a framework in a library of its own
      return [self _apxAt:[NSString stringWithFormat:SYSTEM_FRAMEWORKS @"%@.framework", [file substringFromIndex:10]]];
    const char *name = class_getName(c);
    if (!strcmp(name, "PBServerConnection")) return [self _apxAt:PASTEBOARD_FRAMEWORK];
    BOOL ui = !strncmp(name, "UI", 2) || !strncmp(name, "_UI", 3);
    return [self
        _apxAt:ui ? SYSTEM_FRAMEWORKS @"UIKit.framework" : SYSTEM_FRAMEWORKS @"Foundation.framework"];
  }
  return [self mainBundle];
}
+ (NSArray *)allFrameworks {
  NSMutableArray *a = [NSMutableArray array];
  for (uint32_t i = 0, n = _dyld_image_count(); i < n; i++) {
    NSString *dir = framework_folder([NSString stringWithUTF8String:_dyld_get_image_name(i) ?: ""]);
    if (![[dir pathExtension] isEqualToString:@"framework"]) continue;
    NSBundle *b = [self _apxAt:dir];
    b->_loaded = YES;
    if (![a containsObject:b]) [a addObject:b];
  }
  return a;
}
+ (NSArray *)allBundles {
  NSMutableArray *a = [NSMutableArray arrayWithObject:[self mainBundle]];
  @synchronized(bundles) {
    for (NSString *p in bundles) {
      NSBundle *b = [bundles objectForKey:p];
      if (![[p pathExtension] isEqualToString:@"framework"] && ![a containsObject:b]) [a addObject:b];
    }
  }
  return a;
}
+ (NSBundle *)bundleWithIdentifier:(NSString *)identifier {
  if (!identifier) return nil;
  for (NSBundle *b in [[self allBundles] arrayByAddingObjectsFromArray:[self allFrameworks]])
    if ([[b bundleIdentifier] isEqualToString:identifier]) return b;
  if ([identifier isEqualToString:@"com.apple.UIKit"]) return [self _apxAt:SYSTEM_FRAMEWORKS @"UIKit.framework"];
  if ([identifier isEqualToString:@"com.apple.Foundation"]) return [self _apxAt:SYSTEM_FRAMEWORKS @"Foundation.framework"];
  if ([identifier isEqualToString:@"com.apple.Pasteboard"]) return [self _apxAt:PASTEBOARD_FRAMEWORK];
  return nil;
}

- (NSString *)bundlePath { return _path; }
- (NSURL *)bundleURL { return [NSURL fileURLWithPath:_path isDirectory:YES]; }
- (NSString *)resourcePath { return _resources; }
- (NSURL *)resourceURL { return [NSURL fileURLWithPath:_resources isDirectory:YES]; }
- (NSString *)executablePath {
  NSString *name = [[self infoDictionary] objectForKey:@"CFBundleExecutable"] ?:
                   [[_path lastPathComponent] stringByDeletingPathExtension];
  NSString *p = [self pathForAuxiliaryExecutable:name];
  if (!p && kitFramework(_path)) return [_path stringByAppendingPathComponent:name];
  return p;
}
- (NSURL *)executableURL {
  NSString *p = [self executablePath];
  return p ? [NSURL fileURLWithPath:p isDirectory:NO] : nil;
}
- (NSString *)pathForAuxiliaryExecutable:(NSString *)name {
  NSString *folder = [_inner isEqualToString:_path] ? _path : [_inner stringByAppendingPathComponent:@"MacOS"];
  NSString *p = [folder stringByAppendingPathComponent:name];
  return access([p fileSystemRepresentation], F_OK) ? nil : p;
}
- (NSString *)builtInPlugInsPath { return [_inner stringByAppendingPathComponent:@"PlugIns"]; }
- (NSURL *)builtInPlugInsURL { return [NSURL fileURLWithPath:[self builtInPlugInsPath] isDirectory:YES]; }
- (NSString *)privateFrameworksPath { return [_inner stringByAppendingPathComponent:@"Frameworks"]; }
- (NSURL *)privateFrameworksURL { return [NSURL fileURLWithPath:[self privateFrameworksPath] isDirectory:YES]; }
- (NSURL *)appStoreReceiptURL {
  return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"StoreKit/receipt"] isDirectory:NO];
}
- (BOOL)isLoaded { return _loaded; }
- (BOOL)load { return [self loadAndReturnError:NULL]; }
- (BOOL)unload { return NO; }  // code with Objective-C classes stays
- (BOOL)loadAndReturnError:(NSError **)error {
  if (_loaded) return YES;
  NSString *p = [self executablePath];
  if (p && dlopen([p fileSystemRepresentation], 1)) return _loaded = YES;
  if (error)
    *error = APXCocoaError(p ? NSExecutableNotLoadableError : NSFileNoSuchFileError, p ? @(dlerror() ?: "") : nil);
  return NO;
}

- (NSDictionary *)infoDictionary {
  @synchronized(self) {
    if (!_info) {
      NSData *d = [NSData dataWithContentsOfFile:[_inner stringByAppendingPathComponent:@"Info.plist"]];
      id p = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
      if (!p && kitFramework(_path)) {  // the runner's own: there is no folder
        NSString *name = [[_path lastPathComponent] stringByDeletingPathExtension];
        p = @{@"CFBundleIdentifier" : [@"com.apple." stringByAppendingString:name], @"CFBundleName" : name,
              @"CFBundleExecutable" : name, @"CFBundlePackageType" : @"FMWK"};
      }
      _info = [[p isKindOfClass:[NSDictionary class]] ? p : @{} copy];
    }
  }
  return _info;
}
- (NSString *)bundleIdentifier { return [[self infoDictionary] objectForKey:@"CFBundleIdentifier"]; }
- (NSDictionary *)localizedInfoDictionary {
  @synchronized(self) { if (!_localizedInfo) _localizedInfo = [[self _apxTable:@"InfoPlist"] retain]; }
  return _localizedInfo;
}
- (id)objectForInfoDictionaryKey:(NSString *)key {
  return [[self localizedInfoDictionary] objectForKey:key] ?: [[self infoDictionary] objectForKey:key];
}
- (Class)classNamed:(NSString *)name {
  Class c = NSClassFromString(name);
  return c && [NSBundle bundleForClass:c] == self ? c : Nil;
}
- (Class)principalClass {
  NSString *name = [[self infoDictionary] objectForKey:@"NSPrincipalClass"];
  [self load];
  return name ? NSClassFromString(name) : Nil;
}

// ---- Localizations ----
- (NSArray *)localizations {
  @synchronized(self) {
    if (!_localizations) {
      NSMutableArray *a = [NSMutableArray array];
      for (NSString *name in [[self _apxFolder:@""] allObjects])
        if ([[name pathExtension] isEqualToString:@"lproj"]) [a addObject:[name stringByDeletingPathExtension]];
      for (NSString *name in [[self infoDictionary] objectForKey:@"CFBundleLocalizations"])
        if (![a containsObject:name]) [a addObject:name];
      _localizations = [[a sortedArrayUsingSelector:@selector(compare:)] copy];
    }
  }
  return _localizations;
}
- (NSString *)developmentLocalization { return [[self infoDictionary] objectForKey:@"CFBundleDevelopmentRegion"]; }
static NSString *normal(NSString *language) {
  static NSDictionary *old;
  if (!old)
    old = [@{
      @"english" : @"en",
      @"french" : @"fr",
      @"german" : @"de",
      @"spanish" : @"es",
      @"italian" : @"it",
      @"japanese" : @"ja",
      @"dutch" : @"nl",
      @"zh-cn" : @"zh-hans",
      @"zh-tw" : @"zh-hant",
      @"zh-hk" : @"zh-hant-hk"
    } copy];
  NSString *s = [[language stringByReplacingOccurrencesOfString:@"_" withString:@"-"] lowercaseString];
  return [old objectForKey:s] ?: s;
}
+ (NSArray *)preferredLocalizationsFromArray:(NSArray *)have {
  return [self preferredLocalizationsFromArray:have forPreferences:nil];
}
+ (NSArray *)preferredLocalizationsFromArray:(NSArray *)have forPreferences:(NSArray *)wanted {
  if (!wanted) wanted = [[NSUserDefaults standardUserDefaults] stringArrayForKey:@"AppleLanguages"];
  for (NSString *want in wanted) {
    NSMutableArray *found = [NSMutableArray array];
    // "zh-Hant-TW", then "zh-Hant", then "zh".
    for (NSString *w = normal(want); [w length];) {
      for (NSString *h in have) if ([normal(h) isEqualToString:w] && ![found containsObject:h]) [found addObject:h];
      NSUInteger dash = [w rangeOfString:@"-" options:NSBackwardsSearch].location;
      if (dash == NSNotFound) break;
      w = [w substringToIndex:dash];
    }
    if (![found count]) {  // another region's variety of the language, but not another script's
      NSString *language = [[normal(want) componentsSeparatedByString:@"-"] firstObject];
      for (NSString *h in have) {
        if (![normal(h) hasPrefix:[language stringByAppendingString:@"-"]] || [language isEqualToString:@"zh"])
          continue;
        [found addObject:h];
        break;
      }
    }
    if ([found count]) return found;
  }
  return [have count] ? @[[have objectAtIndex:0]] : @[];
}
- (NSArray *)preferredLocalizations {
  @synchronized(self) {
    if (!_preferred) {
      NSMutableArray *have = [NSMutableArray arrayWithArray:[self localizations]];
      [have removeObject:@"Base"];
      // When no preference matches, the first of these is taken: the language it was developed in.
      NSString *dev = [self developmentLocalization];
      for (NSString *h in [[have copy] autorelease]) {
        if (!dev || ![normal(h) isEqualToString:normal(dev)]) continue;
        [have removeObject:h];
        [have insertObject:h atIndex:0];
      }
      _preferred = [[NSBundle preferredLocalizationsFromArray:have] copy];
    }
  }
  return _preferred;
}

// ---- Resources ----
// Names in a folder, relative to the bundle. Kept: a bundle does not change while it is used.
- (NSSet *)_apxFolder:(NSString *)sub {
  @synchronized(self) {
    NSSet *names = [_folders objectForKey:sub];
    if (names) return names;
    NSMutableSet *all = [NSMutableSet set];
    NSString *path = [_resources stringByAppendingPathComponent:sub];
    DIR *d = opendir([path fileSystemRepresentation]);
    for (struct dirent *e; d && (e = readdir(d));) {
      NSString *name = e->d_name[0] == '.' ? nil : [NSString stringWithUTF8String:e->d_name];
      if (name) [all addObject:name];
    }
    if (d) closedir(d);
    if (!_folders) _folders = [[NSMutableDictionary alloc] init];
    [_folders setObject:all forKey:sub];
    return all;
  }
}
// Folders to look in: the plain one, then those of the languages.
- (NSArray *)_apxPlaces:(NSString *)sub localization:(NSString *)only {
  NSMutableArray *a = [NSMutableArray arrayWithObject:sub ?: @""];
  NSMutableArray *languages = [NSMutableArray array];
  if (only) {
    [languages addObject:only];
  } else {
    [languages addObjectsFromArray:[self preferredLocalizations]];
    [languages addObject:@"Base"];
    if ([self developmentLocalization]) [languages addObject:[self developmentLocalization]];
  }
  for (NSString *l in languages) {
    NSString *dir = [l stringByAppendingString:@".lproj"];
    [a addObject:[sub length] ? [dir stringByAppendingPathComponent:sub] : dir];
  }
  return a;
}
- (NSString *)_apxLook:(NSString *)name type:(NSString *)ext in:(NSString *)sub localization:(NSString *)only {
  if ([ext hasPrefix:@"."]) ext = [ext substringFromIndex:1];
  NSString *inner = [name stringByDeletingLastPathComponent];
  if ([inner length]) {
    sub = [sub length] ? [sub stringByAppendingPathComponent:inner] : inner;
    name = [name lastPathComponent];
  }
  if (![ext length] && [name length]) { ext = [name pathExtension]; name = [name stringByDeletingPathExtension]; }
  for (NSString *place in [self _apxPlaces:sub localization:only]) {
    NSSet *names = [self _apxFolder:place];
    if (![names count]) continue;
    NSString *found = nil;
    if ([name length]) {
      NSString *full = [ext length] ? [NSString stringWithFormat:@"%@.%@", name, ext] : name;
      NSString *phone = [ext length] ? [NSString stringWithFormat:@"%@~iphone.%@", name, ext]
                                     : [name stringByAppendingString:@"~iphone"];
      found = [names member:phone] ?: [names member:full];
    } else {
      for (NSString *n in [[names allObjects] sortedArrayUsingSelector:@selector(compare:)])
        if ([[n pathExtension] isEqualToString:ext]) { found = n; break; }
    }
    if (found) return [[_resources stringByAppendingPathComponent:place] stringByAppendingPathComponent:found];
  }
  return nil;
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
  return [self _apxLook:name type:ext in:nil localization:nil];
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext inDirectory:(NSString *)sub {
  return [self _apxLook:name type:ext in:sub localization:nil];
}
- (NSString *)pathForResource:(NSString *)name
                       ofType:(NSString *)ext
                  inDirectory:(NSString *)sub
              forLocalization:(NSString *)l {
  return [self _apxLook:name type:ext in:sub localization:l];
}
+ (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext inDirectory:(NSString *)path {
  return [[self bundleWithPath:path] pathForResource:name ofType:ext];
}
// UNDOCUMENTED on iOS. Like Foundation on the Mac, return a named resource by absolute URL,
// but keep the containing directory as the base for extension searches and enumerations.
static NSURL *url_of(NSString *path, NSString *name) {
  if (!path) return nil;
  if (name.length) return [NSURL fileURLWithPath:path];
  NSURL *folder = [NSURL fileURLWithPath:path.stringByDeletingLastPathComponent isDirectory:YES];
  return [NSURL fileURLWithPath:path.lastPathComponent relativeToURL:folder];
}
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext {
  return url_of([self pathForResource:name ofType:ext], name);
}
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext subdirectory:(NSString *)sub {
  return url_of([self pathForResource:name ofType:ext inDirectory:sub], name);
}
- (NSURL *)URLForResource:(NSString *)name
            withExtension:(NSString *)ext
             subdirectory:(NSString *)sub
             localization:(NSString *)l {
  return url_of([self _apxLook:name type:ext in:sub localization:l], name);
}
- (NSArray *)pathsForResourcesOfType:(NSString *)ext inDirectory:(NSString *)sub {
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *place in [self _apxPlaces:sub localization:nil])
    for (NSString *n in [[[self _apxFolder:place] allObjects] sortedArrayUsingSelector:@selector(compare:)]) {
      NSString *p = [[_resources stringByAppendingPathComponent:place] stringByAppendingPathComponent:n];
      if ((![ext length] || [[n pathExtension] isEqualToString:ext]) && ![a containsObject:p]) [a addObject:p];
    }
  return a;
}
- (NSArray *)URLsForResourcesWithExtension:(NSString *)ext subdirectory:(NSString *)sub {
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *p in [self pathsForResourcesOfType:ext inDirectory:sub]) [a addObject:url_of(p, nil)];
  return a;
}

// ---- Texts ----
- (NSDictionary *)_apxTable:(NSString *)name {
  @synchronized(self) {
    NSDictionary *t = [_tables objectForKey:name];
    if (t) return t;
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSString *ext in @[@"strings", @"stringsdict"]) {
      NSString *path = [self pathForResource:name ofType:ext];
      NSData *d = path ? [NSData dataWithContentsOfFile:path] : nil;
      id p = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
      if (d && ![p isKindOfClass:[NSDictionary class]]) NSLog(@"NSBundle: %@ is not a strings file", path);
      if (![p isKindOfClass:[NSDictionary class]]) continue;
      if ([ext isEqualToString:@"strings"]) { [all addEntriesFromDictionary:p]; continue; }
      NSString *language = [[[path stringByDeletingLastPathComponent] lastPathComponent] stringByDeletingPathExtension];
      if (![[path stringByDeletingLastPathComponent] hasSuffix:@".lproj"] || [language isEqualToString:@"Base"])
        language = [self developmentLocalization] ?: @"en";
      for (NSString *key in p) {
        NSDictionary *config = [p objectForKey:key];
        if (![config isKindOfClass:[NSDictionary class]]) continue;
        __NSLocalizedString *s = [[__NSLocalizedString alloc] init];
        s->_config = [config copy];
        s->_plain = [[config objectForKey:@"NSStringLocalizedFormatKey"] ?: key copy];
        s->_language = [language copy];
        [all setObject:s forKey:key];
        [s release];
      }
    }
    if (!_tables) _tables = [[NSMutableDictionary alloc] init];
    [_tables setObject:all forKey:name];
    return all;
  }
}
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table {
  NSString *s = key ? [[self _apxTable:[table length] ? table : @"Localizable"] objectForKey:key] : nil;
  if ([s isKindOfClass:[NSString class]]) return s;
  // Many apps take "Done" and "Cancel" from the kit's own table.
  if (key && ![table length] && [_path isEqualToString:SYSTEM_FRAMEWORKS @"UIKit.framework"] && ![(s = apx_kit_string(key)) isEqualToString:key]) return s;
  return [value length] ? value : key ?: @"";
}
- (NSString *)description {
  return [NSString stringWithFormat:@"NSBundle <%@> (%s)", _path, _loaded ? "loaded" : "not yet loaded"];
}
@end

// ---- CFBundle ----
const CFStringRef kCFBundleInfoDictionaryVersionKey = (CFStringRef) @"CFBundleInfoDictionaryVersion",
                  kCFBundleExecutableKey = (CFStringRef) @"CFBundleExecutable",
                  kCFBundleIdentifierKey = (CFStringRef) @"CFBundleIdentifier",
                  kCFBundleVersionKey = (CFStringRef) @"CFBundleVersion",
                  kCFBundleDevelopmentRegionKey = (CFStringRef) @"CFBundleDevelopmentRegion",
                  kCFBundleNameKey = (CFStringRef) @"CFBundleName",
                  kCFBundleLocalizationsKey = (CFStringRef) @"CFBundleLocalizations";
#define B(b) ((NSBundle *)(b))
CFBundleRef CFBundleGetMainBundle(void) { return (CFBundleRef)[NSBundle mainBundle]; }
CFBundleRef CFBundleGetBundleWithIdentifier(CFStringRef name) {
  return (CFBundleRef)[NSBundle bundleWithIdentifier:(NSString *)name];
}
CFTypeRef CFBundleGetValueForInfoDictionaryKey(CFBundleRef b, CFStringRef key) {
  return (CFTypeRef)[B(b) objectForInfoDictionaryKey:(NSString *)key];
}
CFDictionaryRef CFBundleGetInfoDictionary(CFBundleRef b) { return (CFDictionaryRef)[B(b) infoDictionary]; }
CFStringRef CFBundleGetIdentifier(CFBundleRef b) { return (CFStringRef)[B(b) bundleIdentifier]; }
CFURLRef CFBundleCopyBundleURL(CFBundleRef b) { return (CFURLRef)[[B(b) bundleURL] retain]; }
CFURLRef CFBundleCopyResourcesDirectoryURL(CFBundleRef b) { return (CFURLRef)[[B(b) resourceURL] retain]; }
CFURLRef CFBundleCopyResourceURL(CFBundleRef b, CFStringRef name, CFStringRef type, CFStringRef sub) {
  return (CFURLRef)[[B(b) URLForResource:(NSString *)name withExtension:(NSString *)type
                            subdirectory:(NSString *)sub] retain];
}
CFStringRef CFBundleCopyLocalizedString(CFBundleRef b, CFStringRef key, CFStringRef value, CFStringRef table) {
  return (CFStringRef)[[B(b) localizedStringForKey:(NSString *)key value:(NSString *)value
                                             table:(NSString *)table] copy];
}
