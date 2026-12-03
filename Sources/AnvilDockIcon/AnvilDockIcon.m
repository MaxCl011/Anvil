#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

// Weak-linked AppKit forward declarations so non-GUI helpers (like wineserver) never load AppKit.
@class NSImage;
@class NSApplication;

static IMP gOrigSetAppIconIMP = NULL;
static atomic_bool gHookInstalled = false;
static _Thread_local BOOL gInHook = NO;

/// Renders a CGImage into a 512x512 macOS squircle icon if the source icon is an opaque square.
/// Leaves icons with transparent backgrounds (shaped icons like Schedule I) completely untouched.
static CGImageRef AnvilCreateSquircleCGImageIfOpaqueSquare(CGImageRef src) {
    if (!src) return NULL;

    const size_t w = CGImageGetWidth(src);
    const size_t h = CGImageGetHeight(src);
    if (w < 16 || h < 16) return NULL;

    // Normalize into an RGBA8 premultiplied buffer to inspect alpha & content bounds accurately
    const size_t bytesPerRow = w * 4;
    uint8_t *pixels = (uint8_t *)calloc(h, bytesPerRow);
    if (!pixels) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef probeCtx = CGBitmapContextCreate(
        pixels, w, h, 8, bytesPerRow, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big
    );
    if (!probeCtx) {
        free(pixels);
        CGColorSpaceRelease(cs);
        return NULL;
    }

    CGContextSetInterpolationQuality(probeCtx, kCGInterpolationHigh);
    CGContextDrawImage(probeCtx, CGRectMake(0, 0, w, h), src);
    CGContextRelease(probeCtx);

    // Find tight bounding box of non-transparent pixels (alpha > 25)
    size_t minX = w, minY = h, maxX = 0, maxY = 0;
    BOOL hasOpaque = NO;
    for (size_t y = 0; y < h; y++) {
        const uint8_t *row = pixels + y * bytesPerRow;
        for (size_t x = 0; x < w; x++) {
            if (row[x * 4 + 3] > 25) {
                hasOpaque = YES;
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
            }
        }
    }

    if (!hasOpaque || maxX <= minX || maxY <= minY) {
        free(pixels);
        CGColorSpaceRelease(cs);
        return NULL;
    }

    const size_t bw = maxX - minX + 1;
    const size_t bh = maxY - minY + 1;
    const double aspect = (double)bw / (double)bh;

    // Sample the 4 corners of the content bounding box (slightly inset by 3% to avoid 1px AA fringes)
    const size_t padX = (size_t)(bw * 0.03);
    const size_t padY = (size_t)(bh * 0.03);
    const size_t sx0 = minX + padX;
    const size_t sx1 = (maxX > padX) ? (maxX - padX) : maxX;
    const size_t sy0 = minY + padY;
    const size_t sy1 = (maxY > padY) ? (maxY - padY) : maxY;

    uint8_t aTL = pixels[sy0 * bytesPerRow + sx0 * 4 + 3];
    uint8_t aTR = pixels[sy0 * bytesPerRow + sx1 * 4 + 3];
    uint8_t aBL = pixels[sy1 * bytesPerRow + sx0 * 4 + 3];
    uint8_t aBR = pixels[sy1 * bytesPerRow + sx1 * 4 + 3];

    int opaqueCorners = 0;
    if (aTL >= 180) opaqueCorners++;
    if (aTR >= 180) opaqueCorners++;
    if (aBL >= 180) opaqueCorners++;
    if (aBR >= 180) opaqueCorners++;

    free(pixels);

    // If corners are transparent (clear-background shaped icon like Schedule I), keep original!
    if (opaqueCorners < 3 || aspect < 0.80 || aspect > 1.25) {
        CGColorSpaceRelease(cs);
        return NULL;
    }

    // Crop source to the tight content square so any uneven padding is eliminated
    CGRect cropRect = CGRectMake((CGFloat)minX, (CGFloat)minY, (CGFloat)bw, (CGFloat)bh);
    CGImageRef cropped = CGImageCreateWithImageInRect(src, cropRect);
    if (!cropped) {
        CGColorSpaceRelease(cs);
        return NULL;
    }

    // Render onto an official macOS 512x512 icon grid (Apple 824/1024 squircle proportion + soft Dock shadow)
    const size_t canvas = 512;
    CGContextRef outCtx = CGBitmapContextCreate(
        NULL, canvas, canvas, 8, canvas * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big
    );
    if (!outCtx) {
        CGImageRelease(cropped);
        CGColorSpaceRelease(cs);
        return NULL;
    }

    const CGFloat inset = 50.0; // ~9.76% standard macOS icon inset
    const CGRect cardRect = CGRectMake(inset, inset, canvas - inset * 2.0, canvas - inset * 2.0);
    const CGFloat cornerRadius = cardRect.size.width * 0.2237;

    // Continuous-feel macOS rounded squircle path
    CGPathRef squirclePath = CGPathCreateWithRoundedRect(cardRect, cornerRadius, cornerRadius, NULL);

    // 1. Subtle macOS Dock drop shadow beneath the squircle
    CGContextSaveGState(outCtx);
    CGColorRef shadowColor = CGColorCreateGenericRGB(0.0, 0.0, 0.0, 0.34);
    CGContextSetShadowWithColor(outCtx, CGSizeMake(0.0, -7.0), 14.0, shadowColor);
    CGColorRelease(shadowColor);
    CGContextSetRGBFillColor(outCtx, 0.0, 0.0, 0.0, 1.0);
    CGContextAddPath(outCtx, squirclePath);
    CGContextFillPath(outCtx);
    CGContextRestoreGState(outCtx);

    // 2. Clipped high-quality icon artwork
    CGContextSaveGState(outCtx);
    CGContextAddPath(outCtx, squirclePath);
    CGContextClip(outCtx);
    CGContextSetInterpolationQuality(outCtx, kCGInterpolationHigh);
    CGContextDrawImage(outCtx, cardRect, cropped);
    CGContextRestoreGState(outCtx);

    // 3. Subtle hairline rim for crispness on both light and dark Docks
    CGContextSaveGState(outCtx);
    CGContextAddPath(outCtx, squirclePath);
    CGContextSetRGBStrokeColor(outCtx, 1.0, 1.0, 1.0, 0.16);
    CGContextSetLineWidth(outCtx, 2.0);
    CGContextStrokePath(outCtx);
    CGContextRestoreGState(outCtx);

    CGImageRef finalCG = CGBitmapContextCreateImage(outCtx);

    CGPathRelease(squirclePath);
    CGContextRelease(outCtx);
    CGImageRelease(cropped);
    CGColorSpaceRelease(cs);

    return finalCG;
}

static void AnvilSetApplicationIconImage(id self, SEL _cmd, id image) {
    void (*origFn)(id, SEL, id) = (void (*)(id, SEL, id))gOrigSetAppIconIMP;
    if (!origFn) return;

    if (!image || gInHook) {
        origFn(self, _cmd, image);
        return;
    }

    gInHook = YES;

    @autoreleasepool {
        id imageToSet = image;
        @try {
            // Request highest-resolution CGImage representation from NSImage
            CGRect proposed = CGRectMake(0, 0, 512, 512);
            SEL cgSel = sel_registerName("CGImageForProposedRect:context:hints:");
            if ([image respondsToSelector:cgSel]) {
                CGImageRef (*getCG)(id, SEL, CGRect *, id, id) =
                    (CGImageRef (*)(id, SEL, CGRect *, id, id))objc_msgSend;
                CGImageRef rawCG = getCG(image, cgSel, &proposed, nil, nil);
                if (rawCG) {
                    CGImageRef squircleCG = AnvilCreateSquircleCGImageIfOpaqueSquare(rawCG);
                    if (squircleCG) {
                        Class nsImageCls = objc_getClass("NSImage");
                        SEL initSel = sel_registerName("initWithCGImage:size:");
                        if (nsImageCls && [nsImageCls instancesRespondToSelector:initSel]) {
                            id allocImg = ((id (*)(id, SEL))objc_msgSend)(nsImageCls, sel_registerName("alloc"));
                            CGSize iconSize = CGSizeMake(512.0, 512.0);
                            id newImg = ((id (*)(id, SEL, CGImageRef, CGSize))objc_msgSend)(allocImg, initSel, squircleCG, iconSize);
                            if (newImg) {
                                imageToSet = newImg;
                            }
                        }
                        CGImageRelease(squircleCG);
                    }
                }
            }
        } @catch (NSException *ignored) {
            (void)ignored;
            imageToSet = image;
        }
        origFn(self, _cmd, imageToSet);
    }

    gInHook = NO;
}

static void AnvilTryInstallHook(void) {
    if (atomic_load(&gHookInstalled)) return;

    Class appClass = objc_getClass("NSApplication");
    if (!appClass) return;

    Method m = class_getInstanceMethod(appClass, sel_registerName("setApplicationIconImage:"));
    if (!m) return;

    bool expected = false;
    if (!atomic_compare_exchange_strong(&gHookInstalled, &expected, true)) {
        return;
    }

    gOrigSetAppIconIMP = method_setImplementation(m, (IMP)AnvilSetApplicationIconImage);
}

static void AnvilImageAddedCallback(const struct mach_header *mh, intptr_t vmaddr_slide) {
    (void)mh;
    (void)vmaddr_slide;
    if (!atomic_load(&gHookInstalled)) {
        AnvilTryInstallHook();
    }
}

__attribute__((constructor))
static void AnvilDockIconInit(void) {
    const char *enabled = getenv("ANVIL_SQUIRCLE_DOCK_ICON");
    if (!enabled || enabled[0] != '1') return;

    AnvilTryInstallHook();
    if (!atomic_load(&gHookInstalled)) {
        _dyld_register_func_for_add_image(AnvilImageAddedCallback);
    }
}
