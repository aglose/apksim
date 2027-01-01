#import "XCTestPrivate.h"
#include <stdio.h>

@implementation XCTSourceCodeLocation
- (instancetype)initWithFilePath:(NSString *)path lineNumber:(NSInteger)line {
  return [self initWithFileURL:[NSURL fileURLWithPath:path] lineNumber:line];
}
- (instancetype)initWithFileURL:(NSURL *)url lineNumber:(NSInteger)line {
  if ((self = [super init])) { _fileURL = [url copy]; _lineNumber = line; }
  return self;
}
@end

@implementation XCTSourceCodeContext
- (instancetype)initWithLocation:(XCTSourceCodeLocation *)location {
  if ((self = [super init])) _location = location;
  return self;
}
@end

@implementation XCTIssue
- (instancetype)initWithType:(XCTIssueType)type compactDescription:(NSString *)description {
  return [self initWithType:type compactDescription:description detailedDescription:nil
          sourceCodeContext:[XCTSourceCodeContext new] associatedError:nil attachments:@[]];
}
- (instancetype)initWithType:(XCTIssueType)type compactDescription:(NSString *)description detailedDescription:(NSString *)details
           sourceCodeContext:(XCTSourceCodeContext *)context associatedError:(NSError *)error attachments:(NSArray *)attachments {
  if ((self = [super init])) {
    _type = type;
    _compactDescription = [description copy];
    _detailedDescription = [details copy];
    _sourceCodeContext = context;
    _associatedError = error;
    _attachments = [attachments copy];
  }
  return self;
}
@end

@implementation XCTAttachment {
  NSData *_data;
}
- (instancetype)init {
  if ((self = [super init])) _lifetime = XCTAttachmentLifetimeDeleteOnSuccess;
  return self;
}
+ (instancetype)attachmentWithData:(NSData *)data uniformTypeIdentifier:(NSString *)identifier {
  XCTAttachment *item = [self new];
  item->_data = [data copy];
  item->_uniformTypeIdentifier = [identifier copy];
  return item;
}
+ (instancetype)attachmentWithString:(NSString *)string {
  return [self attachmentWithData:[string dataUsingEncoding:NSUTF8StringEncoding] uniformTypeIdentifier:@"public.plain-text"];
}
- (NSData *)_apxData { return _data; }
+ (instancetype)attachmentWithScreenshot:(XCUIScreenshot *)screenshot { return [self attachmentWithData:screenshot.PNGRepresentation uniformTypeIdentifier:@"public.png"]; }
+ (instancetype)attachmentWithScreenshot:(XCUIScreenshot *)screenshot quality:(XCTImageQuality)quality {
  return quality == XCTImageQualityOriginal ? [self attachmentWithScreenshot:screenshot] : [self attachmentWithImage:screenshot.image quality:quality];
}
+ (instancetype)attachmentWithImage:(UIImage *)image { return [self attachmentWithImage:image quality:XCTImageQualityOriginal]; }
+ (instancetype)attachmentWithImage:(UIImage *)image quality:(XCTImageQuality)quality {
  if (quality == XCTImageQualityOriginal) return [self attachmentWithData:UIImagePNGRepresentation(image) uniformTypeIdentifier:@"public.png"];
  return [self attachmentWithData:UIImageJPEGRepresentation(image, quality == XCTImageQualityMedium ? 0.6 : 0.2) uniformTypeIdentifier:@"public.jpeg"];
}
@end

// A named part of a test. It goes into the log, and what is attached to it is the test's.
@interface _ApxActivity : NSObject <XCTActivity>
@property(nonatomic, copy) NSString *name;
@end
@implementation _ApxActivity
- (void)addAttachment:(XCTAttachment *)attachment { [_XCTCurrentTestCase() addAttachment:attachment]; }
@end
@implementation XCTContext
+ (void)runActivityNamed:(NSString *)name block:(void (NS_NOESCAPE ^)(id<XCTActivity>))block {
  static int depth;
  _ApxActivity *activity = [_ApxActivity new];
  activity.name = name;
  printf("%*s%s\n", 4 + 2 * depth, "", name.UTF8String);
  depth++;
  @try { block(activity); } @finally { depth--; }
}
@end

@interface XCTestObservationCenter ()
- (NSArray *)_apxObservers;
@end
@implementation XCTestObservationCenter {
  NSMutableArray *_observers;
}
+ (XCTestObservationCenter *)sharedTestObservationCenter {
  static XCTestObservationCenter *center;
  @synchronized(self) { if (!center) center = [self new]; }
  return center;
}
- (instancetype)init {
  if ((self = [super init])) _observers = [NSMutableArray array];
  return self;
}
- (void)addTestObserver:(id<XCTestObservation>)observer {
  @synchronized(self) { if (![_observers containsObject:observer]) [_observers addObject:observer]; }
}
- (void)removeTestObserver:(id<XCTestObservation>)observer {
  @synchronized(self) { [_observers removeObjectIdenticalTo:observer]; }
}
- (NSArray *)_apxObservers { @synchronized(self) { return [_observers copy]; } }
@end

void ApxTestEvent(SEL event, id value) {
  for (id<XCTestObservation> o in [XCTestObservationCenter.sharedTestObservationCenter _apxObservers]) {
    if (![o respondsToSelector:event]) continue;
    XCTest *test = [value isKindOfClass:XCTest.class] ? value : nil;
    @try {
      ((void (*)(id, SEL, id))[(NSObject *)o methodForSelector:event])(o, event, value);
    } @catch (NSException *e) {  // the rest of the tests runs all the same
      if (!test) @throw;
      [test.testRun recordFailureWithDescription:[NSString stringWithFormat:@"%@ in an observer: %@", e.name, e.reason] inFile:nil atLine:0 expected:NO];
    }
  }
}

// Escape attribute values, including line breaks. XML 1.0 excludes unpaired surrogates and most controls.
static NSString *xml(NSString *value) {
  NSMutableString *out = [NSMutableString string];
  NSUInteger begin = 0, length = value.length;
  for (NSUInteger i = 0; i < length; i++) {
    unichar c = [value characterAtIndex:i];
    NSString *replacement = nil;
    switch (c) {
      case '&': replacement = @"&amp;"; break;
      case '<': replacement = @"&lt;"; break;
      case '>': replacement = @"&gt;"; break;
      case '"': replacement = @"&quot;"; break;
      case '\'': replacement = @"&apos;"; break;
      case '\n': replacement = @"&#10;"; break;
      case '\r': replacement = @"&#13;"; break;
      case '\t': replacement = @"&#9;"; break;
      default:
        if (c >= 0xd800 && c <= 0xdbff && i + 1 < length) {
          unichar low = [value characterAtIndex:i + 1];
          if (low >= 0xdc00 && low <= 0xdfff) { i++; continue; }
        }
        if (c < 32 || (c >= 0xd800 && c <= 0xdfff) || c >= 0xfffe) replacement = @"\uFFFD";
    }
    if (replacement) {
      [out appendString:[value substringWithRange:NSMakeRange(begin, i - begin)]];
      [out appendString:replacement];
      begin = i + 1;
    }
  }
  if (begin < length) [out appendString:[value substringFromIndex:begin]];
  return out;
}
// The issue as the JUnit report has it.
static NSString *reported(XCTIssue *issue, NSString *tag) {
  XCTSourceCodeLocation *loc = issue.sourceCodeContext.location;
  NSString *at = loc ? [NSString stringWithFormat:@"%@:%ld: ", xml(loc.fileURL.path), (long)loc.lineNumber] : @"";
  return [NSString stringWithFormat:@"<%@ message=\"%@\">%@%@</%@>", tag, xml(issue.compactDescription), at, xml(issue.detailedDescription ?: issue.compactDescription), tag];
}

static BOOL unexpected(XCTIssue *issue) {
  return issue.type == XCTIssueTypeUncaughtException || issue.type == XCTIssueTypeThrownError || issue.type == XCTIssueTypeSystem;
}

@implementation XCTestRun {
  __weak XCTest *_owner;  // the test keeps its latest run
  NSMutableArray<XCTIssue *> *_issues;
  double _begin;
  ApxCase *_case;
}
- (void)_apxReport:(NSString *)cls name:(NSString *)name { _case = apx_report_begin(xml(cls).UTF8String, xml(name).UTF8String); }
- (void)_apxReported:(BOOL)keep { apx_report_end(_case, self.testDuration, self._apxSkip ? xml(self._apxSkip).UTF8String : NULL, keep); }
+ (instancetype)testRunWithTest:(XCTest *)test { return [[self alloc] initWithTest:test]; }
- (instancetype)initWithTest:(XCTest *)test {
  if ((self = [super init])) { _owner = test; _issues = [NSMutableArray array]; }
  return self;
}
- (XCTest *)test { return _owner; }
- (NSArray *)_apxIssues { @synchronized(self) { return [_issues copy]; } }
- (void)start {
  _startDate = [NSDate date];
  _begin = NSProcessInfo.processInfo.systemUptime;
}
- (void)stop {
  _stopDate = [NSDate date];
  _totalDuration = NSProcessInfo.processInfo.systemUptime - _begin;
}
- (NSTimeInterval)testDuration { return _totalDuration; }
- (NSUInteger)testCaseCount { return self.test.testCaseCount; }
- (NSUInteger)executionCount { return _stopDate ? 1 : 0; }
- (NSUInteger)skipCount { return self._apxSkip && !self.totalFailureCount ? 1 : 0; }
- (NSUInteger)totalFailureCount { return self.failureCount + self.unexpectedExceptionCount; }
- (BOOL)hasSucceeded { return _stopDate && !self.totalFailureCount; }
- (BOOL)hasBeenSkipped { return self.skipCount && self.skipCount == self.executionCount; }
- (void)recordFailureWithDescription:(NSString *)text inFile:(NSString *)file atLine:(NSInteger)line expected:(BOOL)expected {
  XCTSourceCodeLocation *location = file ? [[XCTSourceCodeLocation alloc] initWithFilePath:file lineNumber:line] : nil;
  [self recordIssue:[[XCTIssue alloc] initWithType:expected ? XCTIssueTypeAssertionFailure : XCTIssueTypeUncaughtException
      compactDescription:text detailedDescription:nil sourceCodeContext:[[XCTSourceCodeContext alloc] initWithLocation:location]
      associatedError:nil attachments:@[]]];
}
- (void)recordIssue:(XCTIssue *)issue {
  @synchronized(self) {
    [_issues addObject:issue];
    if (unexpected(issue)) _unexpectedExceptionCount++; else _failureCount++;
    if (_case) apx_report_issue(_case, unexpected(issue), reported(issue, unexpected(issue) ? @"error" : @"failure").UTF8String);
  }
  XCTSourceCodeLocation *where = issue.sourceCodeContext.location;
  NSString *file = where.fileURL.path, *text = issue.compactDescription;
  XCTest *test = self.test;
  if (file) printf("%s:%ld: ", file.UTF8String, (long)where.lineNumber);
  printf("error: %s : %s\n", test.name.UTF8String, text.UTF8String);
  for (id<XCTestObservation> o in [XCTestObservationCenter.sharedTestObservationCenter _apxObservers]) {
    if ([test isKindOfClass:XCTestCase.class]) {
      if ([o respondsToSelector:@selector(testCase:didRecordIssue:)]) [o testCase:(XCTestCase *)test didRecordIssue:issue];
      else if ([o respondsToSelector:@selector(testCase:didFailWithDescription:inFile:atLine:)])
        [o testCase:(XCTestCase *)test didFailWithDescription:text inFile:file atLine:where.lineNumber];
    } else if ([test isKindOfClass:XCTestSuite.class]) {
      if ([o respondsToSelector:@selector(testSuite:didRecordIssue:)]) [o testSuite:(XCTestSuite *)test didRecordIssue:issue];
      else if ([o respondsToSelector:@selector(testSuite:didFailWithDescription:inFile:atLine:)])
        [o testSuite:(XCTestSuite *)test didFailWithDescription:text inFile:file atLine:where.lineNumber];
    }
  }
}
@end

@implementation XCTestCaseRun
@end

@implementation XCTestSuiteRun {
  NSMutableArray<XCTestRun *> *_runs;
}
- (instancetype)initWithTest:(XCTest *)test {
  if ((self = [super initWithTest:test])) _runs = [NSMutableArray array];
  return self;
}
- (void)addTestRun:(XCTestRun *)run { [_runs addObject:run]; }
- (NSArray *)testRuns { return [_runs copy]; }
- (NSUInteger)executionCount { NSUInteger n = 0; for (XCTestRun *r in _runs) n += r.executionCount; return n; }
- (NSUInteger)skipCount { NSUInteger n = 0; for (XCTestRun *r in _runs) n += r.skipCount; return n; }
- (NSUInteger)failureCount { NSUInteger n = super.failureCount; for (XCTestRun *r in _runs) n += r.failureCount; return n; }
- (NSUInteger)unexpectedExceptionCount {
  NSUInteger n = super.unexpectedExceptionCount;
  for (XCTestRun *r in _runs) n += r.unexpectedExceptionCount;
  return n;
}
- (NSTimeInterval)testDuration { double t = 0; for (XCTestRun *r in _runs) t += r.testDuration; return t; }
@end
