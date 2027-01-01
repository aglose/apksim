// An app that logs through CocoaLumberjack: to the console, to the system's log and to files that roll; and shows the files.
@import UIKit;
#define LOG_LEVEL_DEF ddLogLevel
#import <CocoaLumberjack/CocoaLumberjack.h>
#import <CocoaLumberjack/DDContextFilterLogFormatter.h>
#import <CocoaLumberjack/DDDispatchQueueLogFormatter.h>
#import <CocoaLumberjack/DDMultiFormatter.h>

static DDLogLevel ddLogLevel = DDLogLevelInfo;

// "W 14:02:11 main.m:42 text", as an app's own format is.
@interface LineFormatter : NSObject <DDLogFormatter>
@end
@implementation LineFormatter {
  NSDateFormatter *_time;
}
- (instancetype)init {
  if ((self = [super init])) {
    _time = [NSDateFormatter new];
    _time.dateFormat = @"HH:mm:ss";
  }
  return self;
}
- (NSString *)formatLogMessage:(DDLogMessage *)m {
  const char *flag = m.flag & DDLogFlagError ? "E" : m.flag & DDLogFlagWarning ? "W" : m.flag & DDLogFlagInfo ? "I" : m.flag & DDLogFlagDebug ? "D" : "V";
  return [NSString stringWithFormat:@"%s %@ %@:%lu %@", flag, [_time stringFromDate:m.timestamp], m.fileName, (unsigned long)m.line, m.message];
}
@end

// Keeps what it was given, on its own queue.
@interface MemoryLogger : DDAbstractLogger <DDLogger>
@property (nonatomic, readonly) NSMutableArray<NSString *> *lines;
@end
@implementation MemoryLogger
- (instancetype)init {
  if ((self = [super init])) _lines = [NSMutableArray array];
  return self;
}
- (void)logMessage:(DDLogMessage *)m { [_lines addObject:_logFormatter ? [_logFormatter formatLogMessage:m] ?: @"(filtered)" : m.message]; }
@end

@interface LogViewController : UIViewController
@property (nonatomic, strong) DDFileLogger *files;
@end

@implementation LogViewController {
  UITextView *_text;
  int _count;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Messages";
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _text = [[UITextView alloc] initWithFrame:self.view.bounds];
  _text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _text.editable = NO;
  _text.font = [UIFont fontWithName:@"Menlo" size:10];
  [self.view addSubview:_text];
  NSMutableArray *items = [NSMutableArray array];
  for (NSArray *b in @[ @[ @"Log", @"log" ], @[ @"Many", @"many" ], @[ @"Roll", @"roll" ], @[ @"Level", @"level" ], @[ @"Trials", @"trials" ] ])
    [items addObject:[[UIBarButtonItem alloc] initWithTitle:b[0] style:UIBarButtonItemStylePlain target:self action:NSSelectorFromString(b[1])]];
  self.toolbarItems = items;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  self.navigationController.toolbarHidden = NO;
}
- (void)show:(NSString *)said {
  [DDLog flushLog];
  NSArray<DDLogFileInfo *> *all = self.files.logFileManager.sortedLogFileInfos;
  NSString *newest = [NSString stringWithContentsOfFile:all.firstObject.filePath encoding:NSUTF8StringEncoding error:NULL];
  NSArray *lines = [newest componentsSeparatedByString:@"\n"];
  self.title = [NSString stringWithFormat:@"%@, %lu files, %lu lines", said, (unsigned long)all.count, (unsigned long)lines.count - 1];
  _text.text = newest;
}
- (void)log {
  _count++;
  DDLogError(@"error %d", _count);
  DDLogWarn(@"warning %d: %@ of %.1f%%", _count, @"disk", 81.25);
  DDLogInfo(@"info %d with ünïcode 🙂", _count);
  DDLogDebug(@"debug %d", _count);
  DDLogVerbose(@"verbose %d", _count);
  [self show:@"logged"];
}
- (void)many {
  dispatch_apply(4, dispatch_get_global_queue(0, 0), ^(size_t i) {
    for (int k = 0; k < 250; k++) DDLogInfo(@"thread %zu line %03d %@", i, k, [@"" stringByPaddingToLength:40 withString:@"." startingAtIndex:0]);
  });
  [self show:@"many"];
}
- (void)roll {
  [self.files rollLogFileWithCompletionBlock:^{
    DDLogInfo(@"first line of a new file");
    dispatch_async(dispatch_get_main_queue(), ^{ [self show:@"rolled"]; });
  }];
}
- (void)level {
  ddLogLevel = ddLogLevel == DDLogLevelInfo ? DDLogLevelVerbose : DDLogLevelInfo;
  self.title = ddLogLevel == DDLogLevelInfo ? @"level info" : @"level verbose";
}
- (void)trials {
  NSMutableArray *wrong = [NSMutableArray array];
#define TRY(...) \
  if (!(__VA_ARGS__)) [wrong addObject:@(#__VA_ARGS__)]
  MemoryLogger *memory = [MemoryLogger new], *strict = [MemoryLogger new];
  [DDLog addLogger:memory withLevel:DDLogLevelAll];
  [DDLog addLogger:strict withLevel:DDLogLevelWarning];
  TRY([DDLog.allLoggers containsObject:memory] && DDLog.allLoggersWithLevel.count == DDLog.allLoggers.count);
  DDContextWhitelistFilterLogFormatter *context = [DDContextWhitelistFilterLogFormatter new];
  [context addToWhitelist:7];
  dispatch_queue_t queue = dispatch_queue_create("trial.queue", DISPATCH_QUEUE_SERIAL);
  DDLogInfo(@"one %@", @{@"k" : @1});
  DDLogWarn(@"two");
  dispatch_sync(queue, ^{ DDLogError(@"three"); });
  LOG_MAYBE(NO, DDLogLevelAll, DDLogFlagError, 9, @"tag", __PRETTY_FUNCTION__, @"with context");
  [DDLog flushLog];
  TRY([memory.lines isEqual:@[ @"one {\n    k = 1;\n}", @"two", @"three", @"with context" ]]);
  TRY([strict.lines isEqual:@[ @"two", @"three", @"with context" ]]);
  // Formatters, alone and one after the other.
  DDLogMessage *m = [[DDLogMessage alloc] initWithFormat:@"%d apples" formatted:@"3 apples" level:DDLogLevelAll flag:DDLogFlagInfo context:7 file:@"/a/b/Tree.m"
                                                function:@"-[Tree fall]" line:12 tag:nil options:0 timestamp:[NSDate dateWithTimeIntervalSince1970:0]];
  TRY([m.fileName isEqual:@"Tree"] && [m.file isEqual:@"/a/b/Tree.m"] && m.threadID.length && [m.queueLabel isEqual:@"com.apple.main-thread"]);
  TRY([[context formatLogMessage:m] isEqual:@"3 apples"]);
  [context removeFromWhitelist:7];
  TRY(![context formatLogMessage:m]);
  DDDispatchQueueLogFormatter *queues = [DDDispatchQueueLogFormatter new];
  queues.minQueueLength = 4;
  queues.maxQueueLength = 4;
  [queues setReplacementString:@"main" forQueueLabel:@"com.apple.main-thread"];
  NSString *line = [queues formatLogMessage:m];
  TRY([line hasPrefix:@"1970-01-01 "] && [line hasSuffix:@"[main (QOS:UI)] 3 apples"]);
  DDMultiFormatter *both = [DDMultiFormatter new];
  [both addFormatter:queues];
  [both addFormatter:[LineFormatter new]];
  TRY([[both formatLogMessage:m] containsString:@"Tree:12 "] && both.formatters.count == 2);
  memory.logFormatter = [LineFormatter new];
  DDLogInfo(@"formatted");
  [DDLog flushLog];
  TRY([memory.lines.lastObject containsString:@" main:"] && [memory.lines.lastObject hasSuffix:@" formatted"] && [memory.lines.lastObject hasPrefix:@"I "]);
  // The file's attributes, which the manager keeps in an extended attribute, and its limits.
  DDLogFileInfo *current = self.files.currentLogFileInfo;
  [current reset];  // it was asked when the file was new and empty
  TRY(current && !current.isArchived && current.fileSize > 0 && current.age >= 0 && [current.fileName hasSuffix:@".log"]);
  DDLogFileManagerDefault *manager = self.files.logFileManager;
  TRY(manager.maximumNumberOfLogFiles == 4 && [manager isLogFile:current.fileName] && ![manager isLogFile:@"other.log"]);
  TRY([current.creationDate timeIntervalSinceNow] <= 0);
  // A thousand messages from many threads arrive once each, in each thread's order.
  [memory.lines removeAllObjects];
  memory.logFormatter = nil;
  dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t i) {
    for (int k = 0; k < 125; k++) DDLogWarn(@"%zu %03d", i, k);
  });
  [DDLog flushLog];
  BOOL ordered = YES;
  NSMutableDictionary *last = [NSMutableDictionary dictionary];
  for (NSString *s in memory.lines) {
    NSArray *parts = [s componentsSeparatedByString:@" "];
    ordered &= [parts[1] intValue] == [last[parts[0]] ?: @-1 intValue] + 1;
    last[parts[0]] = parts[1];
  }
  TRY(memory.lines.count == 1000 && ordered && last.count == 8);
  [DDLog removeLogger:memory];
  [DDLog removeLogger:strict];
  DDLogWarn(@"unheard");
  [DDLog flushLog];
  TRY(memory.lines.count == 1000);
  DDAssertCondition(wrong != nil);
  _text.text = wrong.count ? [wrong componentsJoinedByString:@"\n"] : @"All trials pass";
  self.title = @"tried";
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  [DDLog addLogger:DDOSLogger.sharedInstance];
  DDTTYLogger *tty = DDTTYLogger.sharedInstance;
  if (tty) {
    tty.logFormatter = [LineFormatter new];
    [DDLog addLogger:tty withLevel:DDLogLevelWarning];
  }
  DDFileLogger *files = [DDFileLogger new];
  files.maximumFileSize = 32 * 1024;
  files.rollingFrequency = 24 * 60 * 60;
  files.logFileManager.maximumNumberOfLogFiles = 4;
  files.logFormatter = [LineFormatter new];
  [DDLog addLogger:files];
  LogViewController *log = [LogViewController new];
  log.files = files;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:log];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
