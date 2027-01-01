#pragma once
#import <Intents/Intents.h>
@interface INVoiceShortcut ()
- (instancetype)_initApx:(INShortcut *)shortcut phrase:(NSString *)phrase identifier:(NSUUID *)identifier;
@end
@interface INVoiceShortcutCenter ()
- (void)_apxKeep:(NSUUID *)identifier as:(INVoiceShortcut *)shortcut;  // nil: removes it
- (INVoiceShortcut *)_apxFor:(INShortcut *)shortcut;  // the one that the user made of it, or nil
@end
