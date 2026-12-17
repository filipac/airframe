#import "private.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// The compiler supplies the expected encodings, including the ABI's argument sizes and offsets.
// Only send typed Objective-C messages when both runtime methods match this contract exactly.
@protocol AirframeSpaceMoveOperation <NSObject>
- (instancetype)initWithWindows:(NSArray<NSNumber *> *)windows spaceID:(uint64_t)spaceID;
- (void)performWithWMBridgeDelegate;
@end

static bool MatchesOperationMethod(Class cls, SEL selector) {
    Method implementation = class_getInstanceMethod(cls, selector);
    if (!implementation) return false;
    const char *actual = method_getTypeEncoding(implementation);
    const char *expected = protocol_getMethodDescription(@protocol(AirframeSpaceMoveOperation), selector, YES, YES).types;
    return actual && expected && strcmp(actual, expected) == 0;
}

static Class SpaceMoveOperationClass(void) {
    // The read-only inventory has already loaded SkyLight. Missing or changed APIs are unsupported.
    Class cls = objc_lookUpClass("SLSBridgedMoveWindowsToManagedSpaceOperation");
    if (!cls) return Nil;
    Class parent = class_getSuperclass(cls);
    if (!parent || strcmp(class_getName(parent), "SLSAsynchronousBridgedWindowManagementOperation") != 0) return Nil;
    const char *image = class_getImageName(cls);
    static const char framework[] = "/System/Library/PrivateFrameworks/SkyLight.framework/";
    if (!image || strncmp(image, framework, sizeof(framework) - 1) != 0) return Nil;
    if (!MatchesOperationMethod(cls, @selector(initWithWindows:spaceID:)) ||
        !MatchesOperationMethod(cls, @selector(performWithWMBridgeDelegate))) return Nil;
    return cls;
}

bool AirframeRequestNativeSpaceMove(uint32_t windowID, uint64_t destination) {
    if (!windowID || !destination || ![NSThread isMainThread]) return false;
    @autoreleasepool {
        @try {
            Class cls = SpaceMoveOperationClass();
            if (!cls) return false;
            id<AirframeSpaceMoveOperation> instance = [cls alloc];
            id<AirframeSpaceMoveOperation> operation = [instance initWithWindows:@[@(windowID)] spaceID:destination];
#if !__has_feature(objc_arc)
            [operation autorelease];
#endif
            if (!operation || object_getClass(operation) != cls) return false;
            [operation performWithWMBridgeDelegate];
            return true;
        } @catch (NSException *exception) {
            return false;
        }
    }
}
