#pragma once
#import <Foundation/Foundation.h>
enum { NSWindowStyleMaskBorderless = 0, NSBackingStoreBuffered = 2, NSScreenSaverWindowLevel = 1000, NSEventTypeLeftMouseDown = 1, NSEventTypeKeyDown = 10, NSViewWidthSizable = 2, NSViewHeightSizable = 16 };
enum { NSWindowCollectionBehaviorCanJoinAllSpaces = 1, NSWindowCollectionBehaviorStationary = 16, NSWindowCollectionBehaviorFullScreenAuxiliary = 256 };
extern NSString *const NSApplicationDidChangeScreenParametersNotification;
@interface NSColor : NSObject + (NSColor *)blackColor; @end
@interface NSEvent : NSObject @property (readonly) NSUInteger type; @end
@interface NSView : NSObject @property NSRect frame; @property NSUInteger autoresizingMask; @end
@interface NSScreen : NSObject @property (class, readonly, copy) NSArray<NSScreen *> *screens; @property (class, readonly) NSScreen *mainScreen; @property (readonly) NSRect frame; @property (readonly, copy) NSDictionary<NSString *, id> *deviceDescription; @end
@interface NSWindow : NSObject - (instancetype)initWithContentRect:(NSRect)r styleMask:(NSUInteger)s backing:(NSUInteger)b defer:(BOOL)d; - (void)sendEvent:(NSEvent *)e;
- (void)setFrame:(NSRect)f display:(BOOL)d; - (void)orderOut:(id)s; - (void)close; - (void)makeKeyAndOrderFront:(id)s; - (void)orderFrontRegardless;
@property (strong) NSColor *backgroundColor; @property BOOL opaque, hasShadow, releasedWhenClosed, canBecomeVisibleWithoutLogin, hidesOnDeactivate; @property NSInteger level; @property NSUInteger collectionBehavior;
@property (strong) NSView *contentView; @property (readonly, getter=isVisible) BOOL visible; @property (readonly) NSScreen *screen; @property (readonly) BOOL canBecomeKeyWindow, canBecomeMainWindow; @end
@interface NSApplication : NSObject - (void)activate; - (void)activateIgnoringOtherApps:(BOOL)f __attribute__((deprecated)); @end
extern NSApplication *NSApp;
