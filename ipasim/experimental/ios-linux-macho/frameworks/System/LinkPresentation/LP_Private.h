#pragma once
#import <Foundation/Foundation.h>

// What a page's HTML says, with whole addresses.
@interface ApxLinkPage : NSObject
@property(nonatomic, copy) NSString *title;
@property(nonatomic, strong) NSURL *image, *icon, *video;
@end
BOOL ApxLinkAllows(NSURL *url);                         // that a page names it
NSString *ApxLinkText(NSData *data, NSString *charset);  // charset: what the server says, if anything
ApxLinkPage *ApxLinkRead(NSString *html, NSURL *base);
NSItemProvider *ApxLinkProvider(NSData *data, NSString *type);
