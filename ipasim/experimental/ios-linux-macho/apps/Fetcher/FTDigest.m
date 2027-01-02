#import "FTDigest.h"
#import <CommonCrypto/CommonCrypto.h>
#import <os/lock.h>

NSString *FTDigestOfFile(NSURL *file, NSError **error) {
	NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:file error:error];
	if (!handle) return nil;
	CC_SHA256_CTX context;
	CC_SHA256_Init(&context);
	BOOL more = YES;
	while (more) {
		@autoreleasepool {
			NSData *piece = [handle readDataOfLength:256 * 1024];
			CC_SHA256_Update(&context, piece.bytes, (CC_LONG)piece.length);
			more = piece.length > 0;
		}
	}
	[handle closeFile];
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256_Final(digest, &context);
	char text[CC_SHA256_DIGEST_LENGTH * 2 + 1];
	for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(text + 2 * i, 3, "%02x", digest[i]);
	return @(text);
}

@implementation FTFileInspector {
	dispatch_queue_t _cacheQueue;	// many readers or one writer (barrier)
	dispatch_queue_t _workQueue;
	dispatch_semaphore_t _slots;	// reading more files at once only makes the disk slower
	NSMutableDictionary<NSString *, NSString *> *_digests;
}

+ (FTFileInspector *)sharedInspector {
	static FTFileInspector *inspector;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		inspector = [[FTFileInspector alloc] init];
	});
	return inspector;
}

- (instancetype)init {
	self = [super init];
	if (self) {
		_cacheQueue = dispatch_queue_create("dev.apksim.tests.Fetcher.digests", DISPATCH_QUEUE_CONCURRENT);
		_workQueue = dispatch_queue_create("dev.apksim.tests.Fetcher.inspect",
			dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_UTILITY, 0));
		_slots = dispatch_semaphore_create(2);
		_digests = [NSMutableDictionary dictionary];
	}
	return self;
}

/// Path, size and time: another file under the same name has another key.
static NSString *FTCacheKey(NSURL *file) {
	NSDictionary *values = [file resourceValuesForKeys:@[NSURLFileSizeKey, NSURLContentModificationDateKey] error:NULL];
	return [NSString stringWithFormat:@"%@|%@|%f", file.path, values[NSURLFileSizeKey], [values[NSURLContentModificationDateKey] timeIntervalSince1970]];
}

- (void)digestOfFile:(NSURL *)file completion:(void (^)(NSString *))completion {
	dispatch_async(_workQueue, ^{
		NSString *key = FTCacheKey(file);
		__block NSString *digest;
		dispatch_sync(self->_cacheQueue, ^{
			digest = self->_digests[key];
		});
		if (!digest) {
			dispatch_semaphore_wait(self->_slots, DISPATCH_TIME_FOREVER);
			digest = FTDigestOfFile(file, NULL);
			dispatch_semaphore_signal(self->_slots);
			if (digest) {
				dispatch_barrier_async(self->_cacheQueue, ^{
					self->_digests[key] = digest;
				});
			}
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			completion(digest);
		});
	});
}

- (void)measureFolder:(NSURL *)folder completion:(void (^)(NSUInteger, unsigned long long))completion {
	dispatch_group_t group = dispatch_group_create();
	__block os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
	__block NSUInteger files = 0;
	__block unsigned long long bytes = 0;
	NSFileManager *manager = NSFileManager.defaultManager;
	NSArray *keys = @[NSURLIsDirectoryKey, NSURLFileSizeKey];
	NSArray<NSURL *> *entries = [manager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:keys options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL];
	for (NSURL *entry in entries) {
		dispatch_group_async(group, _workQueue, ^{
			NSUInteger count = 0;
			unsigned long long sum = 0;
			NSNumber *isFolder = nil, *size = nil;
			[entry getResourceValue:&isFolder forKey:NSURLIsDirectoryKey error:NULL];
			if (isFolder.boolValue) {
				for (NSURL *file in [manager enumeratorAtURL:entry includingPropertiesForKeys:keys options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]) {
					[file getResourceValue:&isFolder forKey:NSURLIsDirectoryKey error:NULL];
					if (isFolder.boolValue) continue;
					[file getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
					count++;
					sum += size.unsignedLongLongValue;
				}
			} else {
				[entry getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
				count = 1;
				sum = size.unsignedLongLongValue;
			}
			os_unfair_lock_lock(&lock);
			files += count;
			bytes += sum;
			os_unfair_lock_unlock(&lock);
		});
	}
	dispatch_group_notify(group, dispatch_get_main_queue(), ^{
		completion(files, bytes);
	});
}

@end
