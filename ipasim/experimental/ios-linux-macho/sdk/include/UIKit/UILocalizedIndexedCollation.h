#ifndef APX_UILOCALIZEDINDEXEDCOLLATION_H
#define APX_UILOCALIZEDINDEXEDCOLLATION_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface UILocalizedIndexedCollation : NSObject
+ (instancetype)currentCollation;
@property (nonatomic, readonly) NSArray<NSString *> *sectionTitles;
@property (nonatomic, readonly) NSArray<NSString *> *sectionIndexTitles;
- (NSInteger)sectionForSectionIndexTitleAtIndex:(NSInteger)indexTitleIndex;
- (NSInteger)sectionForObject:(id)object collationStringSelector:(SEL)selector;
- (NSArray *)sortedArrayFromArray:(NSArray *)array collationStringSelector:(SEL)selector;
@end
NS_ASSUME_NONNULL_END
#endif
