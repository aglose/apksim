// The recorded requests of GCDWebServer's Run-Tests.sh, against servers that are set up as in its Mac/main.m: every status, header and body
// of a response has to be the one that a Mac gave.
#import <GCDWebServers/GCDWebServers.h>
#import <XCTest/XCTest.h>

@implementation GCDWebDAVServer
- (instancetype)init { return nil; }
@end

@interface GCDWebServer (Testing)
- (NSInteger)runTestsWithOptions:(NSDictionary *)options inDirectory:(NSString *)path;
@end
@interface Recorded : XCTestCase
@end
@implementation Recorded {
  NSString *_root;
}
// The folder of Payload.zip, with the dates that its files had.
- (void)setUp {
  NSFileManager *files = NSFileManager.defaultManager;
  _root = [NSTemporaryDirectory() stringByAppendingPathComponent:@"Payload"];
  [files removeItemAtPath:_root error:NULL];
  XCTAssertTrue([files copyItemAtPath:[NSBundle.mainBundle pathForResource:@"Payload" ofType:nil] toPath:_root error:NULL]);
  NSDictionary *dates = [NSDictionary dictionaryWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"Dates" ofType:@"plist"]];
  for (NSString *path in dates) {
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:[dates[path] doubleValue]];
    NSDictionary *both = @{NSFileModificationDate : date, NSFileCreationDate : date};
    XCTAssertTrue([files setAttributes:both ofItemAtPath:[_root stringByAppendingPathComponent:path] error:NULL]);
  }
}
- (void)run:(GCDWebServer *)server against:(NSString *)recorded {
  [GCDWebServer setLogLevel:2];
  NSString *folder = [[NSBundle.mainBundle pathForResource:@"Recorded" ofType:nil] stringByAppendingPathComponent:recorded];
  NSDictionary *options = @{GCDWebServerOption_Port : @0, GCDWebServerOption_BindToLocalhost : @YES};
  XCTAssertEqual([server runTestsWithOptions:options inDirectory:folder], 0);
}
- (void)testRecordedWebServer {
  GCDWebServer *server = [GCDWebServer new];
  [server addGETHandlerForBasePath:@"/" directoryPath:_root indexFilename:nil cacheAge:0 allowRangeRequests:YES];
  [self run:server against:@"WebServer"];
}
- (void)testRecordedMovie {
  NSString *movie = [_root stringByAppendingPathComponent:@"Sample-Movie.mp4"];
  NSDate *january = [NSDate dateWithTimeIntervalSince1970:1388534400];
  NSDictionary *both = @{NSFileModificationDate : january, NSFileCreationDate : january};
  XCTAssertTrue([NSFileManager.defaultManager copyItemAtPath:[NSBundle.mainBundle pathForResource:@"Sample-Movie" ofType:@"mp4"] toPath:movie error:NULL]);
  XCTAssertTrue([NSFileManager.defaultManager setAttributes:both ofItemAtPath:movie error:NULL]);
  GCDWebServer *server = [GCDWebServer new];
  [server addGETHandlerForBasePath:@"/" directoryPath:_root indexFilename:nil cacheAge:0 allowRangeRequests:YES];
  [self run:server against:@"WebServer-Sample-Movie"];
}
- (void)testRecordedWebUploader { [self run:[[GCDWebUploader alloc] initWithUploadDirectory:_root] against:@"WebUploader"]; }
- (void)testRecordedHTMLForm {
  GCDWebServer *server = [GCDWebServer new];
  [server addHandlerForMethod:@"GET" path:@"/" requestClass:GCDWebServerRequest.class processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) {
    return [GCDWebServerDataResponse responseWithHTML:@" \
            <html><body> \
              <form name=\"input\" action=\"/\" method=\"post\" enctype=\"application/x-www-form-urlencoded\"> \
              Value: <input type=\"text\" name=\"value\"> \
              <input type=\"submit\" value=\"Submit\"> \
              </form> \
            </body></html> \
          "];
  }];
  [server addHandlerForMethod:@"POST" path:@"/" requestClass:GCDWebServerURLEncodedFormRequest.class processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) {
    NSString *value = [(GCDWebServerURLEncodedFormRequest *)request arguments][@"value"];
    return [GCDWebServerDataResponse responseWithHTML:[NSString stringWithFormat:@"<html><body><p>%@</p></body></html>", value]];
  }];
  [self run:server against:@"HTMLForm"];
}
- (void)testRecordedHTMLFileUpload {
  GCDWebServer *server = [GCDWebServer new];
  NSString *form = @" \
          <form name=\"input\" action=\"/\" method=\"post\" enctype=\"multipart/form-data\"> \
          <input type=\"hidden\" name=\"secret\" value=\"42\"> \
          <input type=\"file\" name=\"files\" multiple><br/> \
          <input type=\"submit\" value=\"Submit\"> \
          </form> \
        ";
  [server addHandlerForMethod:@"GET" path:@"/" requestClass:GCDWebServerRequest.class processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) {
    return [GCDWebServerDataResponse responseWithHTML:[NSString stringWithFormat:@"<html><body>%@</body></html>", form]];
  }];
  [server addHandlerForMethod:@"POST" path:@"/" requestClass:GCDWebServerMultiPartFormRequest.class processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) {
    NSMutableString *string = [NSMutableString string];
    for (GCDWebServerMultiPartArgument *argument in [(GCDWebServerMultiPartFormRequest *)request arguments])
      [string appendFormat:@"%@ = %@<br>", argument.controlName, argument.string];
    for (GCDWebServerMultiPartFile *file in [(GCDWebServerMultiPartFormRequest *)request files]) {
      unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:file.temporaryPath error:NULL].fileSize;
      [string appendFormat:@"%@ = &quot;%@&quot; (%@ | %llu %@)<br>", file.controlName, file.fileName, file.mimeType, size >= 1000 ? size / 1000 : size,
                           size >= 1000 ? @"KB" : @"Bytes"];
    }
    return [GCDWebServerDataResponse responseWithHTML:[NSString stringWithFormat:@"<html><body><p>%@</p><hr>%@</body></html>", string, form]];
  }];
  [self run:server against:@"HTMLFileUpload"];
}
@end
