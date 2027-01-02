#ifndef APX_NSSORTDESCRIPTOR_H
#define APX_NSSORTDESCRIPTOR_H
#include <Foundation/NSArray.h>
#include <Foundation/NSOrderedSet.h>
#include <Foundation/NSSet.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSSortDescriptor : NSObject <NSSecureCoding, NSCopying>
+ (instancetype)sortDescriptorWithKey:(nullable NSString *)key ascending:(BOOL)ascending;
+ (instancetype)sortDescriptorWithKey:(nullable NSString *)key ascending:(BOOL)ascending selector:(nullable SEL)selector;
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending;
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending selector:(nullable SEL)selector;
@property(nullable, readonly, copy) NSString *key;
@property(readonly) BOOL ascending;
@property(nullable, readonly) SEL selector;
+ (instancetype)sortDescriptorWithKey:(nullable NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)cmptr;
- (instancetype)initWithKey:(nullable NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)cmptr;
@property(readonly) NSComparator comparator;
- (NSComparisonResult)compareObject:(id)object1 toObject:(id)object2;
@property(readonly, retain) id reversedSortDescriptor;
- (void)allowEvaluation;
@end
@interface NSSet<ObjectType> (NSSortDescriptorSorting)
- (NSArray<ObjectType> *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors;
@end
@interface NSArray<ObjectType> (NSSortDescriptorSorting)
- (NSArray<ObjectType> *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors;
@end
@interface NSMutableArray<ObjectType> (NSSortDescriptorSorting)
- (void)sortUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors;
@end
@interface NSOrderedSet<ObjectType> (NSKeyValueSorting)
- (NSArray<ObjectType> *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors;
@end
@interface NSMutableOrderedSet<ObjectType> (NSKeyValueSorting)
- (void)sortUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortDescriptors;
@end
NS_ASSUME_NONNULL_END
#endif
