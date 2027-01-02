#ifndef APX_UILEXICON_H
#define APX_UILEXICON_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UILexiconEntry : NSObject <NSCopying>
@property (nonatomic, readonly) NSString *documentText, *userInput;
@end
// Words that a keyboard can offer beside its own: here the names of the contacts, if the app may read them. There is no list of shortcuts and no dictionary.
NS_SWIFT_UI_ACTOR
@interface UILexicon : NSObject <NSCopying>
@property (nonatomic, readonly) NSArray<UILexiconEntry *> *entries;
@end
NS_ASSUME_NONNULL_END
#endif
