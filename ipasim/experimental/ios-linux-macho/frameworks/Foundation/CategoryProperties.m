// The properties that Foundation's headers declare in categories, while the methods are in the classes themselves: without an
// @implementation of the category no metadata would say so, and class_getProperty would not find -[NSString pathExtension]. APX_NO_ARC
#import "Foundation_Private.h"
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"

@implementation NSAttributedString (NSExtendedAttributedString)
@end
@implementation NSMutableAttributedString (NSExtendedMutableAttributedString)
@end
@implementation NSCoder (NSExtendedCoder)
@end
@implementation NSDate (NSExtendedDate)
@end
@implementation NSDate (NSDateCreation)
@end
@implementation NSObject (NSDiscardableContentProxy)
@end
@implementation NSString (NSStringExtensionMethods)
@end
@implementation NSURLRequest (NSHTTPURLRequest)
@end
@implementation NSMutableURLRequest (NSMutableHTTPURLRequest)
@end
@implementation NSXMLParser (NSXMLParserLocatorAdditions)
@end
