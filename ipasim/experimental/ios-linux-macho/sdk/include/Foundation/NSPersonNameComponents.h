#ifndef APX_NSPERSONNAMECOMPONENTS_H
#define APX_NSPERSONNAMECOMPONENTS_H
#include <Foundation/NSObject.h>
@class NSString;
NS_ASSUME_NONNULL_BEGIN
@interface NSPersonNameComponents : NSObject <NSCopying, NSSecureCoding>
@property (copy, nullable) NSString *namePrefix;
@property (copy, nullable) NSString *givenName;
@property (copy, nullable) NSString *middleName;
@property (copy, nullable) NSString *familyName;
@property (copy, nullable) NSString *nameSuffix;
@property (copy, nullable) NSString *nickname;
@property (copy, nullable) NSPersonNameComponents *phoneticRepresentation;
@end
NS_ASSUME_NONNULL_END
#endif
