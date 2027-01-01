#pragma once
#import <QuickLook/QuickLook.h>
UIView *ApxFilePreviewView(NSURL *url, NSString *name);  // UIDocumentInteractionController.m
NSBundle *ApxQLExtensionFor(NSURL *url);  // of the app's preview extensions, the one for this file, or nil
// Later or at once, on the main thread: a view, with its controller if it has one, or neither and why.
void ApxQLExtensionShow(NSBundle *bundle, NSURL *url, void (^done)(UIViewController *controller, UIView *view, NSString *title, NSError *error));
