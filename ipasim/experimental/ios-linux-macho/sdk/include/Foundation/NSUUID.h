#ifndef APX_NSUUID_H
#define APX_NSUUID_H
#include <Foundation/NSObject.h>
#include <uuid/uuid.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSUUID : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)UUID;
- (instancetype)init;
- (nullable instancetype)initWithUUIDString:(NSString *)string;
- (instancetype)initWithUUIDBytes:(const uuid_t _Nullable)bytes;
- (void)getUUIDBytes:(uuid_t _Nonnull)uuid;
@property(readonly, copy) NSString *UUIDString;
- (NSComparisonResult)compare:(NSUUID *)otherUUID;
@end
NS_ASSUME_NONNULL_END
#endif
