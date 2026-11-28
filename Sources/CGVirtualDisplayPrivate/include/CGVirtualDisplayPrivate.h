// Declarations of the private CoreGraphics virtual display API.
//
// Based on the header shipped with DeskPad (MIT, see THIRD_PARTY_NOTICES.md), corrected against the
// Objective-C runtime of macOS 27.2.1: the mode's width and height are `unsigned int`, not NSUInteger
// (type encoding `@32@0:8I16I20d24`). Only what TelaExtra uses is declared.
//
// This is a private API: it can change with any macOS update. See NOTES.md, "Depois de atualizar".

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@class CGVirtualDisplay;

@interface CGVirtualDisplayMode : NSObject

@property (readonly, nonatomic) unsigned int width;
@property (readonly, nonatomic) unsigned int height;
@property (readonly, nonatomic) double refreshRate;

- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;

@end

@interface CGVirtualDisplaySettings : NSObject

/// With hiDPI = 1, each mode is given in points and backed by twice as many pixels.
@property (retain, nonatomic) NSArray<CGVirtualDisplayMode *> *modes;
@property (nonatomic) unsigned int hiDPI;

- (instancetype)init;

@end

@interface CGVirtualDisplayDescriptor : NSObject

@property (retain, nonatomic) dispatch_queue_t queue;
@property (retain, nonatomic) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int serialNum;
/// CIE 1931 xy chromaticities.
@property (nonatomic) CGPoint redPrimary;
@property (nonatomic) CGPoint greenPrimary;
@property (nonatomic) CGPoint bluePrimary;
@property (nonatomic) CGPoint whitePoint;
@property (nullable, copy, nonatomic) void (^terminationHandler)(id _Nullable, CGVirtualDisplay * _Nullable);

- (instancetype)init;

@end

@interface CGVirtualDisplay : NSObject

@property (readonly, nonatomic) CGDirectDisplayID displayID;
@property (readonly, nonatomic) unsigned int hiDPI;

/// The display exists while this object is alive.
- (nullable instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;

@end

NS_ASSUME_NONNULL_END
