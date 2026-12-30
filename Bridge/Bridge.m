#import "Bridge.h"
#import <IOKit/IOKitLib.h>
#import <ColorSync/ColorSync.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <dlfcn.h>
#import <math.h>

static void *DGSymbol(const char *name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    });
    return dlsym(RTLD_DEFAULT, name);
}

#pragma mark - Monitor link (DDC/CI)

typedef CFTypeRef (*AVCreateFn)(CFAllocatorRef, io_service_t);
typedef IOReturn (*AVReadFn)(CFTypeRef, uint32_t, uint32_t, void *, uint32_t);
typedef IOReturn (*AVWriteFn)(CFTypeRef, uint32_t, uint32_t, void *, uint32_t);
typedef CFDictionaryRef (*InfoFn)(CGDirectDisplayID);

@implementation DGMonitorLink {
    CFTypeRef _service;
    AVReadFn _read;
    AVWriteFn _write;
}

+ (DGMonitorLink *)linkForDisplay:(CGDirectDisplayID)display onlyExternal:(BOOL)onlyExternal {
    AVCreateFn create = (AVCreateFn)DGSymbol("IOAVServiceCreateWithService");
    AVReadFn readFn = (AVReadFn)DGSymbol("IOAVServiceReadI2C");
    AVWriteFn writeFn = (AVWriteFn)DGSymbol("IOAVServiceWriteI2C");
    InfoFn info = (InfoFn)DGSymbol("CoreDisplay_DisplayCreateInfoDictionary");
    if (!create || !readFn || !writeFn) return nil;

    NSString *wanted = nil;
    if (info) {
        NSDictionary *d = CFBridgingRelease(info(display));
        id path = d[@"IODisplayLocation"];
        if ([path isKindOfClass:NSString.class]) wanted = path;
    }

    io_iterator_t it = IO_OBJECT_NULL;
    if (IORegistryEntryCreateIterator(IORegistryGetRootEntry(kIOMainPortDefault), kIOServicePlane,
                                      kIORegistryIterateRecursively, &it) != KERN_SUCCESS) return nil;

    // Each external AV service follows the framebuffer it belongs to.
    NSString *framebuffer = nil;
    CFTypeRef matched = NULL, only = NULL;
    int externals = 0;
    io_service_t entry;
    while ((entry = IOIteratorNext(it))) {
        io_name_t name;
        if (IORegistryEntryGetName(entry, name) == KERN_SUCCESS) {
            if (!strcmp(name, "AppleCLCD2") || !strcmp(name, "IOMobileFramebufferShim")) {
                CFStringRef path = IORegistryEntryCopyPath(entry, kIOServicePlane);
                framebuffer = path ? CFBridgingRelease(path) : nil;
            } else if (!strcmp(name, "DCPAVServiceProxy")) {
                id location = CFBridgingRelease(IORegistryEntryCreateCFProperty(entry, CFSTR("Location"), kCFAllocatorDefault, 0));
                if ([location isEqual:@"External"]) {
                    CFTypeRef service = create(kCFAllocatorDefault, entry);
                    if (service) {
                        externals++;
                        if (!matched && wanted && [wanted isEqualToString:framebuffer]) matched = CFRetain(service);
                        if (!only) only = CFRetain(service);
                        CFRelease(service);
                    }
                }
            }
        }
        IOObjectRelease(entry);
    }
    IOObjectRelease(it);

    // Guess only when there is nothing to confuse: one monitor and one channel.
    CFTypeRef chosen = matched;
    if (!chosen && onlyExternal && externals == 1 && only) chosen = CFRetain(only);
    if (only) CFRelease(only);
    if (!chosen) return nil;

    DGMonitorLink *link = [DGMonitorLink new];
    link->_service = chosen;
    link->_read = readFn;
    link->_write = writeFn;
    return link;
}

- (void)dealloc { if (_service) CFRelease(_service); }

- (BOOL)write:(NSData *)packet address:(uint8_t)address {
    NSMutableData *copy = [packet mutableCopy];
    BOOL ok = NO;
    for (int i = 0; i < 2; i++) { // monitors often miss the first message
        usleep(10000);
        ok = _write(_service, 0x37, address, copy.mutableBytes, (uint32_t)copy.length) == kIOReturnSuccess || ok;
    }
    return ok;
}

- (NSData *)readAfterRequest:(NSData *)request address:(uint8_t)address {
    if (![self write:request address:address]) return nil;
    usleep(50000);
    uint8_t reply[12] = {0};
    if (_read(_service, 0x37, address, reply, sizeof reply) != kIOReturnSuccess) return nil;
    return [NSData dataWithBytes:reply length:sizeof reply];
}
@end

#pragma mark - Virtual screens

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h refreshRate:(CGFloat)hz;
@end
@interface CGVirtualDisplaySettings : NSObject
@property (retain, nonatomic) NSArray *modes;
@property (nonatomic) unsigned int hiDPI;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property (retain, nonatomic) NSString *name;
@property (nonatomic) unsigned int maxPixelsHigh, maxPixelsWide, serialNum, productID, vendorID;
@property (nonatomic) CGSize sizeInMillimeters;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end
@interface CGVirtualDisplay : NSObject
@property (readonly, nonatomic) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

@implementation DGVirtualDisplay { CGVirtualDisplay *_display; }

+ (DGVirtualDisplay *)createWithName:(NSString *)name width:(int)width height:(int)height
                                  hz:(double)hz hiDPI:(BOOL)hiDPI serial:(uint32_t)serial {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!descriptorClass || !displayClass || !settingsClass || !modeClass) return nil;
    @try {
        int scale = hiDPI ? 2 : 1;
        CGVirtualDisplayDescriptor *d = [descriptorClass new];
        [d setDispatchQueue:dispatch_get_main_queue()];
        d.name = name;
        d.maxPixelsWide = width * scale;
        d.maxPixelsHigh = height * scale;
        d.sizeInMillimeters = CGSizeMake(width * 0.2628, height * 0.2628); // about the LG's own density
        d.vendorID = 0x4447;
        d.productID = 0x0001;
        d.serialNum = serial;
        CGVirtualDisplay *display = [[displayClass alloc] initWithDescriptor:d];
        if (!display) return nil;
        CGVirtualDisplaySettings *s = [settingsClass new];
        s.hiDPI = hiDPI ? 1 : 0;
        s.modes = @[[[modeClass alloc] initWithWidth:width height:height refreshRate:hz]];
        if (![display applySettings:s] || display.displayID == 0) return nil;
        DGVirtualDisplay *result = [DGVirtualDisplay new];
        result->_display = display;
        return result;
    } @catch (NSException *e) {
        NSLog(@"DeskGlow: virtual screen failed: %@", e);
        return nil;
    }
}
- (CGDirectDisplayID)displayID { return _display.displayID; }
@end

#pragma mark - Displays

NSString *DGDisplayUUID(CGDirectDisplayID display) {
    CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
    if (!uuid) return nil;
    NSString *text = CFBridgingRelease(CFUUIDCreateString(NULL, uuid));
    CFRelease(uuid);
    return text;
}

typedef CGError (*EnableFn)(CGDisplayConfigRef, CGDirectDisplayID, bool);

BOOL DGCanDisconnect(void) { return DGSymbol("CGSConfigureDisplayEnabled") != NULL; }

BOOL DGSetDisplayConnected(CGDirectDisplayID display, BOOL connected) {
    EnableFn enable = (EnableFn)DGSymbol("CGSConfigureDisplayEnabled");
    CGDisplayConfigRef config = NULL;
    if (!enable || CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) return NO;
    if (enable(config, display, connected) != kCGErrorSuccess) {
        CGCancelDisplayConfiguration(config);
        return NO;
    }
    // For this app only: macOS brings the display back when DeskGlow quits.
    return CGCompleteDisplayConfiguration(config, kCGConfigureForAppOnly) == kCGErrorSuccess;
}

BOOL DGSetProfile(CGDirectDisplayID display, NSURL *profile) {
    CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
    if (!uuid) return NO;
    NSDictionary *info = @{
        (__bridge id)kColorSyncDeviceDefaultProfileID: profile ?: (id)NSNull.null,
        (__bridge id)kColorSyncProfileUserScope: (__bridge id)kCFPreferencesCurrentUser,
    };
    BOOL ok = ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass, uuid, (__bridge CFDictionaryRef)info);
    CFRelease(uuid);
    return ok;
}

// The same private framework the Displays settings pane uses.
static id DGPanelDisplay(CGDirectDisplayID display) {
    static id manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/MonitorPanel.framework"] load];
        manager = [NSClassFromString(@"MPDisplayMgr") new];
    });
    @try {
        for (id d in [manager valueForKey:@"displays"])
            if ([[d valueForKey:@"displayID"] unsignedIntValue] == display) return d;
    } @catch (NSException *e) { }
    return nil;
}

static BOOL DGPanelFlag(CGDirectDisplayID display, NSString *key) {
    @try { return [[DGPanelDisplay(display) valueForKey:key] boolValue]; }
    @catch (NSException *e) { return NO; }
}

BOOL DGHDRSupported(CGDirectDisplayID display) { return DGPanelFlag(display, @"hasHDRModes"); }
BOOL DGHDREnabled(CGDirectDisplayID display) { return DGPanelFlag(display, @"preferHDRModes"); }
BOOL DGSetHDR(CGDirectDisplayID display, BOOL on) {
    if (!DGHDRSupported(display)) return NO;
    @try { [DGPanelDisplay(display) setValue:@(on) forKey:@"preferHDRModes"]; }
    @catch (NSException *e) { return NO; }
    return DGHDREnabled(display) == on;
}

#pragma mark - Audio

typedef struct { double b0, b1, b2, a1, a2, z1[2], z2[2]; } DGShelf;

// Audio EQ Cookbook shelf, slope 1.
static void DGShelfSet(DGShelf *s, BOOL high, double db, double hz, double rate) {
    double A = pow(10, db / 40), w = 2 * M_PI * hz / rate, c = cos(w);
    double k = 2 * sqrt(A) * (sin(w) / 2 * M_SQRT2), sgn = high ? 1 : -1;
    double a0 = (A + 1) - sgn * (A - 1) * c + k;
    s->b0 = A * ((A + 1) + sgn * (A - 1) * c + k) / a0;
    s->b1 = -sgn * 2 * A * ((A - 1) + sgn * (A + 1) * c) / a0;
    s->b2 = A * ((A + 1) + sgn * (A - 1) * c - k) / a0;
    s->a1 = sgn * 2 * ((A - 1) - sgn * (A + 1) * c) / a0;
    s->a2 = ((A + 1) - sgn * (A - 1) * c - k) / a0;
}

static inline double DGShelfRun(DGShelf *s, int ch, double x) {
    double y = s->b0 * x + s->z1[ch];
    s->z1[ch] = s->b1 * x - s->a1 * y + s->z2[ch];
    s->z2[ch] = s->b2 * x - s->a2 * y;
    return y;
}

// Shared with the audio thread, which must not call Objective-C.
typedef struct {
    _Atomic float gain, balance, bass, treble;
    float level[2], lastBass, lastTreble;
    double rate;
    DGShelf low, high;
} DGAudioState;

static OSStatus DGRender(AudioObjectID dev, const AudioTimeStamp *now, const AudioBufferList *input,
                         const AudioTimeStamp *inTime, AudioBufferList *output, const AudioTimeStamp *outTime, void *context) {
    DGAudioState *s = context;
    float bass = s->bass, treble = s->treble, gain = s->gain, balance = s->balance;
    if (bass != s->lastBass) { DGShelfSet(&s->low, NO, bass, 150, s->rate); s->lastBass = bass; }
    if (treble != s->lastTreble) { DGShelfSet(&s->high, YES, treble, 5000, s->rate); s->lastTreble = treble; }
    float target[2] = { gain * fminf(1, 1 - balance), gain * fminf(1, 1 + balance) };

    for (UInt32 i = 0; i < output->mNumberBuffers; i++) memset(output->mBuffers[i].mData, 0, output->mBuffers[i].mDataByteSize);
    if (!input || input->mNumberBuffers == 0) return noErr;
    // The tap is the last input stream; any before it belong to the device itself.
    const AudioBuffer *in = &input->mBuffers[input->mNumberBuffers - 1];
    if (!in->mData || in->mNumberChannels == 0) return noErr;
    UInt32 frames = in->mDataByteSize / (sizeof(float) * in->mNumberChannels);
    const float *src = in->mData;

    for (int ch = 0; ch < 2; ch++) {
        // Find output channel ch, whether the device is interleaved or not.
        UInt32 seen = 0; float *dst = NULL; UInt32 stride = 1, room = 0;
        for (UInt32 i = 0; i < output->mNumberBuffers; i++) {
            AudioBuffer *b = &output->mBuffers[i];
            if ((UInt32)ch < seen + b->mNumberChannels) {
                dst = (float *)b->mData + (ch - seen); stride = b->mNumberChannels;
                room = b->mDataByteSize / (sizeof(float) * stride);
                break;
            }
            seen += b->mNumberChannels;
        }
        if (!dst) continue;
        UInt32 from = (UInt32)ch < in->mNumberChannels ? ch : 0, count = frames < room ? frames : room;
        for (UInt32 f = 0; f < count; f++) {
            s->level[ch] += (target[ch] - s->level[ch]) * 0.002f; // smooth, so changes don't click
            double x = DGShelfRun(&s->high, ch, DGShelfRun(&s->low, ch, src[f * in->mNumberChannels + from]));
            dst[f * stride] = (float)fmax(-1, fmin(1, x * s->level[ch]));
        }
    }
    return noErr;
}

static AudioObjectPropertyAddress DGAddress(AudioObjectPropertySelector selector) {
    return (AudioObjectPropertyAddress){ selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
}

@implementation DGAudioEngine {
    DGAudioState *_state;
    AudioObjectID _tap, _aggregate;
    AudioDeviceIOProcID _proc;
}
@dynamic gain, balance, bassDB, trebleDB;

- (instancetype)init {
    if ((self = [super init])) { _state = calloc(1, sizeof(DGAudioState)); }
    return self;
}
- (void)dealloc { [self stop]; free(_state); }
- (float)gain { return _state->gain; }
- (void)setGain:(float)v { _state->gain = fmaxf(0, fminf(1, v)); }
- (float)balance { return _state->balance; }
- (void)setBalance:(float)v { _state->balance = fmaxf(-1, fminf(1, v)); }
- (float)bassDB { return _state->bass; }
- (void)setBassDB:(float)v { _state->bass = fmaxf(-12, fminf(12, v)); }
- (float)trebleDB { return _state->treble; }
- (void)setTrebleDB:(float)v { _state->treble = fmaxf(-12, fminf(12, v)); }

- (NSString *)start {
    [self stop];
    if (@available(macOS 14.2, *)) {
        AudioObjectID device = kAudioObjectUnknown;
        UInt32 size = sizeof device;
        AudioObjectPropertyAddress a = DGAddress(kAudioHardwarePropertyDefaultOutputDevice);
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, &device) || device == kAudioObjectUnknown)
            return @"No sound output was found.";
        CFStringRef uidRef = NULL;
        size = sizeof uidRef;
        a = DGAddress(kAudioDevicePropertyDeviceUID);
        if (AudioObjectGetPropertyData(device, &a, 0, NULL, &size, &uidRef) || !uidRef) return @"The sound output could not be read.";
        NSString *uid = CFBridgingRelease(uidRef);
        Float64 rate = 48000;
        size = sizeof rate;
        a = DGAddress(kAudioDevicePropertyNominalSampleRate);
        AudioObjectGetPropertyData(device, &a, 0, NULL, &size, &rate);

        // Our own output must be left out of the tap, or it would feed back into itself.
        pid_t pid = getpid();
        AudioObjectID me = kAudioObjectUnknown;
        size = sizeof me;
        a = DGAddress(kAudioHardwarePropertyTranslatePIDToProcessObject);
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof pid, &pid, &size, &me) || me == kAudioObjectUnknown)
            return @"macOS did not identify DeskGlow's own audio, so software volume was not started.";

        CATapDescription *description = [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[@(me)]];
        description.name = @"DeskGlow";
        description.privateTap = YES;
        description.muteBehavior = CATapMutedWhenTapped;
        if (AudioHardwareCreateProcessTap(description, &_tap)) { _tap = 0; return @"macOS did not allow DeskGlow to adjust the sound."; }

        NSDictionary *aggregate = @{
            @kAudioAggregateDeviceNameKey: @"DeskGlow",
            @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
            @kAudioAggregateDeviceMainSubDeviceKey: uid,
            @kAudioAggregateDeviceIsPrivateKey: @YES,
            @kAudioAggregateDeviceIsStackedKey: @NO,
            @kAudioAggregateDeviceTapAutoStartKey: @YES,
            @kAudioAggregateDeviceSubDeviceListKey: @[@{ @kAudioSubDeviceUIDKey: uid }],
            @kAudioAggregateDeviceTapListKey: @[@{ @kAudioSubTapUIDKey: description.UUID.UUIDString,
                                                  @kAudioSubTapDriftCompensationKey: @YES }],
        };
        if (AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregate, &_aggregate)) {
            _aggregate = 0; [self stop]; return @"The sound path could not be created.";
        }
        _state->rate = rate > 0 ? rate : 48000;
        _state->lastBass = _state->lastTreble = NAN;
        memset(&_state->low, 0, sizeof(DGShelf));
        memset(&_state->high, 0, sizeof(DGShelf));
        if (AudioDeviceCreateIOProcID(_aggregate, DGRender, _state, &_proc) || AudioDeviceStart(_aggregate, _proc)) {
            [self stop]; return @"The sound path could not be started.";
        }
        return nil;
    }
    return @"Software volume needs macOS 14.2 or later.";
}

- (void)stop {
    if (_proc) { AudioDeviceStop(_aggregate, _proc); AudioDeviceDestroyIOProcID(_aggregate, _proc); _proc = NULL; }
    if (_aggregate) { AudioHardwareDestroyAggregateDevice(_aggregate); _aggregate = 0; }
    if (@available(macOS 14.2, *)) { if (_tap) { AudioHardwareDestroyProcessTap(_tap); _tap = 0; } }
}
@end
