#import "ACValidator.h"

@implementation ACValidator

+ (NSString *)trimmed:(NSString *)string
{
    return [string ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (nullable NSString *)problemWithName:(NSString *)name
{
    NSUInteger letters = [[[self trimmed:name] componentsSeparatedByCharactersInSet:[[NSCharacterSet letterCharacterSet] invertedSet]] componentsJoinedByString:@""].length;
    return letters >= 2 ? nil : NSLocalizedString(@"Enter your name.", nil);
}

+ (nullable NSString *)problemWithEmail:(NSString *)email
{
    static NSString * const pattern = @"[A-Z0-9._%+-]+@([A-Z0-9-]+\\.)+[A-Z]{2,}";
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"SELF MATCHES[c] %@", pattern];
    return [predicate evaluateWithObject:[self trimmed:email]] ? nil : NSLocalizedString(@"Enter a valid email address.", nil);
}

+ (nullable NSString *)problemWithPassword:(NSString *)password
{
    // Rule, and what to say when it is broken.
    NSArray<NSArray<NSString *> *> *rules = @[
        @[ @"^.{8,}$", NSLocalizedString(@"Use at least 8 characters.", nil) ],
        @[ @"\\p{Lu}", NSLocalizedString(@"Use at least one capital letter.", nil) ],
        @[ @"\\d", NSLocalizedString(@"Use at least one digit.", nil) ],
    ];
    for (NSArray<NSString *> *rule in rules) {
        if (![self string:password ?: @"" matches:rule[0]]) {
            return rule[1];
        }
    }
    return nil;
}

+ (nullable NSString *)problemWithServerAddress:(NSString *)address
{
    NSURLComponents *components = [NSURLComponents componentsWithString:[self trimmed:address]];
    BOOL web = [@[ @"http", @"https" ] containsObject:components.scheme.lowercaseString ?: @""];
    return web && components.host.length > 0 ? nil : NSLocalizedString(@"Enter an address that starts with https://.", nil);
}

+ (ACPasswordStrength)strengthOfPassword:(NSString *)password
{
    if ([self problemWithPassword:password]) {
        return ACPasswordStrengthUnacceptable;
    }
    BOOL strong = password.length >= 12 && [self string:password matches:@"[^\\p{L}\\p{N}]"];
    return strong ? ACPasswordStrengthStrong : ACPasswordStrengthFair;
}

+ (BOOL)string:(NSString *)string matches:(NSString *)pattern
{
    NSError *error = nil;
    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:&error];
    NSAssert(expression, @"%@", error);
    return [expression numberOfMatchesInString:string options:0 range:NSMakeRange(0, string.length)] > 0;
}

@end
