#ifndef APX_NSFILEHANDLE_H
#define APX_NSFILEHANDLE_H
#include <Foundation/NSObject.h>
#include <Foundation/NSRunLoop.h>
@class NSString, NSData, NSError, NSURL, NSArray<ObjectType>;
NS_ASSUME_NONNULL_BEGIN
@interface NSFileHandle : NSObject
@property(readonly, copy) NSData *availableData;
- (instancetype)initWithFileDescriptor:(int)fd closeOnDealloc:(BOOL)closeopt NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFileDescriptor:(int)fd;
@property(class, readonly, strong) NSFileHandle *fileHandleWithStandardInput;
@property(class, readonly, strong) NSFileHandle *fileHandleWithStandardOutput;
@property(class, readonly, strong) NSFileHandle *fileHandleWithStandardError;
@property(class, readonly, strong) NSFileHandle *fileHandleWithNullDevice;
+ (nullable instancetype)fileHandleForReadingAtPath:(NSString *)path;
+ (nullable instancetype)fileHandleForWritingAtPath:(NSString *)path;
+ (nullable instancetype)fileHandleForUpdatingAtPath:(NSString *)path;
+ (nullable instancetype)fileHandleForReadingFromURL:(NSURL *)url error:(NSError **)error;
+ (nullable instancetype)fileHandleForWritingToURL:(NSURL *)url error:(NSError **)error;
+ (nullable instancetype)fileHandleForUpdatingURL:(NSURL *)url error:(NSError **)error;
- (nullable NSData *)readDataToEndOfFileAndReturnError:(NSError **)error NS_REFINED_FOR_SWIFT;
- (nullable NSData *)readDataUpToLength:(NSUInteger)length error:(NSError **)error NS_REFINED_FOR_SWIFT;
- (BOOL)writeData:(NSData *)data error:(NSError **)error NS_REFINED_FOR_SWIFT;
- (BOOL)getOffset:(nullable unsigned long long *)offsetInFile error:(NSError **)error NS_REFINED_FOR_SWIFT;
- (BOOL)seekToEndReturningOffset:(nullable unsigned long long *)offsetInFile error:(NSError **)error NS_REFINED_FOR_SWIFT;
- (BOOL)seekToOffset:(unsigned long long)offset error:(NSError **)error;
- (BOOL)truncateAtOffset:(unsigned long long)offset error:(NSError **)error;
- (BOOL)synchronizeAndReturnError:(NSError **)error;
- (BOOL)closeAndReturnError:(NSError **)error;
- (NSData *)readDataToEndOfFile;
- (NSData *)readDataOfLength:(NSUInteger)length;
- (void)writeData:(NSData *)data;
@property(readonly) unsigned long long offsetInFile;
- (unsigned long long)seekToEndOfFile;
- (void)seekToFileOffset:(unsigned long long)offset;
- (void)truncateFileAtOffset:(unsigned long long)offset;
- (void)synchronizeFile;
- (void)closeFile;
@property(readonly) int fileDescriptor;
@property(nullable, copy) void (^readabilityHandler)(NSFileHandle *);
@property(nullable, copy) void (^writeabilityHandler)(NSFileHandle *);
- (void)readInBackgroundAndNotifyForModes:(nullable NSArray<NSRunLoopMode> *)modes;
- (void)readInBackgroundAndNotify;
- (void)readToEndOfFileInBackgroundAndNotifyForModes:(nullable NSArray<NSRunLoopMode> *)modes;
- (void)readToEndOfFileInBackgroundAndNotify;
- (void)waitForDataInBackgroundAndNotifyForModes:(nullable NSArray<NSRunLoopMode> *)modes;
- (void)waitForDataInBackgroundAndNotify;
@end
@interface NSPipe : NSObject
@property(readonly, retain) NSFileHandle *fileHandleForReading;
@property(readonly, retain) NSFileHandle *fileHandleForWriting;
+ (NSPipe *)pipe;
@end
FOUNDATION_EXPORT NSString *const NSFileHandleOperationException;
FOUNDATION_EXPORT NSString *const NSFileHandleReadCompletionNotification;
FOUNDATION_EXPORT NSString *const NSFileHandleReadToEndOfFileCompletionNotification;
FOUNDATION_EXPORT NSString *const NSFileHandleDataAvailableNotification;
FOUNDATION_EXPORT NSString *const NSFileHandleNotificationDataItem;
NS_ASSUME_NONNULL_END
#endif
