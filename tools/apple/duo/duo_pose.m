// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// Opens, closes and turns a simulated iPhone Duo for duo_shots.sh. simctl
// can't, and Apple's UI test call (XCUIDevice.hinge, Xcode 27.3) answers
// "unsupported on this device" on the iOS 27.2 phone (2026-12-31). This runs
// inside the simulator (simctl spawn) and sends the input event Apple's Device
// Hub sends for its hinge slider and its rotate buttons. Which event that is
// comes from serve-sim (github.com/EvanBacon/serve-sim, Apache-2.0,
// Sources/SimDuoHID/main.m). A test tool: never part of the app.
//
// It follows what the app's tour (CiTour._runDuo) writes into
// /tmp/vesper-duo/pose, e.g. "open portrait", and removes the file once the
// event is out. /tmp/vesper-duo/stop ends it.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <objc/message.h>

static NSString *const kDir = @"/tmp/vesper-duo";
static const uint32_t kPage = 0xff61, kUsage = 0x5b;

typedef CFTypeRef (*MakeEvent)(CFAllocatorRef, uint64_t, uint32_t, uint32_t,
                               uint32_t, const void *, CFIndex, uint32_t);

/// What the virtual input device says about itself.
@interface PoseDevice : NSObject
@end
@implementation PoseDevice
- (id)propertyForKey:(NSString *)key forService:(id)service {
  static NSDictionary *about;
  if (!about) {
    about = @{
      @"PrimaryUsagePage" : @(kPage),
      @"PrimaryUsage" : @(kUsage),
      @"DeviceUsagePairs" :
          @[ @{@"DeviceUsagePage" : @(kPage), @"DeviceUsage" : @(kUsage)} ],
      @"Transport" : @"CoreDevice",
      @"Product" : @"Vesper Duo pose",
      @"Built-In" : @NO,
      @"VendorID" : @0,
      @"ProductID" : @0,
      @"VersionNumber" : @0,
      @"ReportInterval" : @8000,
    };
  }
  return about[key];
}
- (BOOL)setProperty:(id)value forKey:(NSString *)key forService:(id)service {
  return YES;
}
- (id)copyEventMatching:(id)matching forService:(id)service {
  return nil;
}
- (BOOL)setOutputEvent:(id)event forService:(id)service {
  return YES;
}
- (void)notification:(uint32_t)type withProperty:(id)property forService:(id)service {
}
@end

/// IOKit's binary form of {provider, source, type, value}: a word with the
/// length and the kind (0x80 = the last one) before each entry.
static void put(NSMutableData *to, uint32_t length, uint8_t kind) {
  uint32_t word = (length & 0xffffff) | ((uint32_t)kind << 24);
  [to appendBytes:&word length:4];
}
static void putText(NSMutableData *to, NSString *text, BOOL key, BOOL last) {
  const char *bytes = text.UTF8String;
  size_t n = strlen(bytes) + (key ? 1 : 0);
  put(to, (uint32_t)n, (key ? 0x08 : 0x09) | (last ? 0x80 : 0));
  [to appendBytes:bytes length:n];
  [to increaseLengthBy:(4 - to.length % 4) % 4];
}
static NSMutableData *control(NSString *source, NSString *type) {
  NSMutableData *data = [NSMutableData data];
  put(data, 0xd3, 0);
  put(data, 4, 0x81);
  for (NSArray *pair in @[
         @[ @"provider", @"com.apple.Virtualization.VirtualMachines" ],
         @[ @"source", source ], @[ @"type", type ]
       ]) {
    putText(data, pair[0], YES, NO);
    putText(data, pair[1], NO, NO);
  }
  putText(data, @"value", YES, NO);
  return data;
}

static id device;
static MakeEvent makeEvent;

static BOOL sendBytes(NSData *data) {
  CFTypeRef event = makeEvent(NULL, mach_absolute_time(), kPage, kUsage, 0,
                              data.bytes, (CFIndex)data.length, 0);
  if (!event) return NO;
  BOOL ok = ((BOOL(*)(id, SEL, id))objc_msgSend)(
      device, sel_registerName("dispatchEvent:"), (__bridge id)event);
  CFRelease(event);
  return ok;
}

static double hinge = 0;

/// The hinge to [degrees] (0 closed, 180 flat), as a hand does it: in steps.
static BOOL fold(double degrees) {
  const double from = hinge;
  BOOL ok = YES;
  for (int i = 1; i <= 40; i++) {
    double at = from + (degrees - from) * i / 40;
    NSMutableData *data = control(@"hinge-slider-control", @"range");
    put(data, 0x3f, 0x84);
    [data appendBytes:&at length:sizeof at];
    ok = sendBytes(data) && ok;
    usleep(16000);
  }
  hinge = degrees;
  return ok;
}
static BOOL turn(NSString *way) {
  NSMutableData *data = control(@"orientation-picker-control", @"enum");
  putText(data, way, NO, YES);
  return sendBytes(data);
}

int main(void) {
  @autoreleasepool {
    dlopen("/System/Library/PrivateFrameworks/HID.framework/HID", RTLD_NOW);
    makeEvent = (MakeEvent)dlsym(
        dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
        "IOHIDEventCreateVendorDefinedEvent");
    Class kind = NSClassFromString(@"HIDVirtualEventService");
    static PoseDevice *about;
    about = [PoseDevice new];
    device = [kind new];
    if (!makeEvent || !device) {
      puts("duo_pose: no virtual input device here");
      return 1;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(device, sel_registerName("setDelegate:"), about);
    ((void (*)(id, SEL, id))objc_msgSend)(device, sel_registerName("setDispatchQueue:"),
                                          dispatch_queue_create("duo_pose", NULL));
    ((void (*)(id, SEL))objc_msgSend)(device, sel_registerName("activate"));
    sleep(1);
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *pose = [kDir stringByAppendingPathComponent:@"pose"];
    [@"ready" writeToFile:[kDir stringByAppendingPathComponent:@"ready"]
               atomically:YES
                 encoding:NSUTF8StringEncoding
                    error:nil];
    puts("duo_pose: ready");
    fflush(stdout);
    while (![files fileExistsAtPath:[kDir stringByAppendingPathComponent:@"stop"]]) {
      @autoreleasepool {
        NSString *wanted = [NSString stringWithContentsOfFile:pose
                                                     encoding:NSUTF8StringEncoding
                                                        error:nil];
        for (NSString *word in [wanted componentsSeparatedByString:@" "]) {
          BOOL ok = NO;
          if ([word isEqual:@"open"]) ok = fold(180);
          else if ([word isEqual:@"half"]) ok = fold(100);
          else if ([word isEqual:@"closed"]) ok = fold(0);
          else if ([word isEqual:@"portrait"]) ok = turn(@"portrait");
          else if ([word isEqual:@"landscape"]) ok = turn(@"landscape-left");
          printf("duo_pose: %s: %s\n", word.UTF8String, ok ? "sent" : "NOT sent");
          fflush(stdout);
          usleep(1200000);
        }
        if (wanted) [files removeItemAtPath:pose error:nil];
        usleep(200000);
      }
    }
  }
  return 0;
}
