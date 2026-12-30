// Undocumented or awkward macOS calls, wrapped so the Swift side sees simple functions.
// Everything undocumented is looked up at runtime: if macOS drops it, the feature reports failure.
#pragma once
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// The control channel to one external monitor.
@interface DGMonitorLink : NSObject
+ (nullable DGMonitorLink *)linkForDisplay:(CGDirectDisplayID)display onlyExternal:(BOOL)onlyExternal
    NS_SWIFT_NAME(find(display:onlyExternal:));
- (BOOL)write:(NSData *)packet address:(uint8_t)address NS_SWIFT_NAME(send(_:address:));
- (nullable NSData *)readAfterRequest:(NSData *)request address:(uint8_t)address NS_SWIFT_NAME(query(_:address:));
@end

/// A virtual screen. It disappears when this object is released or the app quits.
@interface DGVirtualDisplay : NSObject
@property (readonly) CGDirectDisplayID displayID;
+ (nullable DGVirtualDisplay *)createWithName:(NSString *)name width:(int)width height:(int)height
                                           hz:(double)hz hiDPI:(BOOL)hiDPI serial:(uint32_t)serial
    NS_SWIFT_NAME(make(name:width:height:hz:hiDPI:serial:));
@end

/// Volume, balance and tone for the Mac's current output, for monitors that ignore volume commands. macOS 14.2+.
@interface DGAudioEngine : NSObject
@property (atomic) float gain, balance, bassDB, trebleDB;
- (nullable NSString *)start; // nil on success, otherwise a message
- (void)stop;
@end

NSString *_Nullable DGDisplayUUID(CGDirectDisplayID display);
BOOL DGCanDisconnect(void);
BOOL DGSetDisplayConnected(CGDirectDisplayID display, BOOL connected);
BOOL DGSetProfile(CGDirectDisplayID display, NSURL *_Nullable profile); // nil restores the default
BOOL DGHDRSupported(CGDirectDisplayID display);
BOOL DGHDREnabled(CGDirectDisplayID display);
BOOL DGSetHDR(CGDirectDisplayID display, BOOL on);

NS_ASSUME_NONNULL_END
