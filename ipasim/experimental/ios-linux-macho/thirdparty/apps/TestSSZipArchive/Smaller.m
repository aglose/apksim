// The test of an archive of 4.8 GB, with the same steps for one of 12 MB.
#import <XCTest/XCTest.h>
#import <ZipArchive.h>

@interface SSZipArchiveTests : XCTestCase
- (NSString *)_cachesPath:(NSString *)directory;
@end
@implementation SSZipArchiveTests (Smaller)
- (void)testPayloadSizeCorrectAndUnpackFileNo {
  NSString *path = [[self _cachesPath:@""] stringByAppendingPathComponent:@"TestFile.zip"], *into = [self _cachesPath:@"Unpacked/testFile"];
  NSMutableData *data = [NSMutableData dataWithLength:50000];
  arc4random_buf(data.mutableBytes, data.length);
  SSZipArchive *archive = [[SSZipArchive alloc] initWithPath:path];
  [archive open];
  for (int i = 0; i < 240; i++)
    [archive writeData:data filename:[NSString stringWithFormat:@"File_%i", i] compressionLevel:0 password:@"TestPW" AES:YES];
  XCTAssertTrue([archive close]);
  XCTAssertEqual([SSZipArchive payloadSizeForArchiveAtPath:path error:nil].longLongValue, 240 * 50000);
  [SSZipArchive unzipFileAtPath:path toDestination:into overwrite:YES password:@"TestPW" error:nil];
  XCTAssertEqual([NSFileManager.defaultManager contentsOfDirectoryAtPath:into error:nil].count, 240);
  XCTAssertEqualObjects([NSData dataWithContentsOfFile:[into stringByAppendingPathComponent:@"File_239"]], data);
}
@end
