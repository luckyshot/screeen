// Renders the README screenshots by driving the real app code over a made-up desktop,
// so no real screen content ends up in the repo. Run: scripts/make-screenshots.sh
#define main screeen_main
#include "../macos/main.m"
#undef main

@interface Overlay (Screenshots)
- (NSData *)png;
@end

static const CGFloat W = 1440, H = 900, S = 2;  // points, pixels per point

static void Text(NSString *s, CGFloat x, CGFloat y, CGFloat size, NSFontWeight weight, NSColor *color) {
    [s drawAtPoint:NSMakePoint(x, y) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:size weight:weight],
                                                      NSForegroundColorAttributeName: color}];
}

// A fake desktop: wallpaper, menu bar and an "Account" window full of private-looking details.
static CGImageRef FakeDesktop(void) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:W * S pixelsHigh:H * S
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = NSMakeSize(W, H);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];

    [[[NSGradient alloc] initWithColors:@[[NSColor colorWithSRGBRed:0.20 green:0.16 blue:0.48 alpha:1],
                                          [NSColor colorWithSRGBRed:0.05 green:0.45 blue:0.55 alpha:1]]]
        drawInRect:NSMakeRect(0, 0, W, H) angle:-35];
    [[NSColor colorWithWhite:1 alpha:0.25] setFill];
    NSRectFill(NSMakeRect(0, H - 28, W, 28));
    NSColor *ink = [NSColor colorWithWhite:0.08 alpha:1], *grey = [NSColor colorWithWhite:0.45 alpha:1];
    Text(@"Settings     File     Edit     View     Window     Help", 20, H - 22, 13, NSFontWeightMedium, ink);
    Text(@"Fri 11 Dec  10:42", W - 140, H - 22, 13, NSFontWeightMedium, ink);

    NSRect win = NSMakeRect(370, 210, 700, 470);
    NSShadow *sh = [NSShadow new];
    sh.shadowBlurRadius = 30; sh.shadowOffset = NSMakeSize(0, -10); sh.shadowColor = [NSColor colorWithWhite:0 alpha:0.45];
    [NSGraphicsContext saveGraphicsState];
    [sh set];
    [NSColor.whiteColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:win xRadius:12 yRadius:12] fill];
    [NSGraphicsContext restoreGraphicsState];
    NSArray *lights = @[NSColor.systemRedColor, NSColor.systemYellowColor, NSColor.systemGreenColor];
    for (int i = 0; i < 3; i++) {
        [lights[i] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(win) + 18 + i * 20, NSMaxY(win) - 26, 12, 12)] fill];
    }
    Text(@"Account", NSMidX(win) - 30, NSMaxY(win) - 29, 13, NSFontWeightSemibold, ink);
    Text(@"Your account", NSMinX(win) + 40, NSMaxY(win) - 95, 26, NSFontWeightBold, ink);

    NSArray *rows = @[@[@"Name", @"Alex Rivera"], @[@"Email", @"alex.rivera@example.com"], @[@"Phone", @"+1 555 0142 337"],
                      @[@"API key", @"sk_live_51Hq8ZxT4mVb2KpR9fK2"], @[@"Plan", @"Pro · renews 1 March 2027"]];
    for (NSUInteger i = 0; i < rows.count; i++) {
        CGFloat y = NSMaxY(win) - 160 - i * 54;
        Text(rows[i][0], NSMinX(win) + 40, y, 15, NSFontWeightRegular, grey);
        Text(rows[i][1], NSMinX(win) + 170, y, 15, NSFontWeightMedium, ink);
        [[NSColor colorWithWhite:0.9 alpha:1] setFill];
        NSRectFill(NSMakeRect(NSMinX(win) + 40, y - 18, win.size.width - 80, 1));
    }
    [NSColor.systemBlueColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMaxX(win) - 150, NSMinY(win) + 28, 110, 34) xRadius:8 yRadius:8] fill];
    Text(@"Share", NSMaxX(win) - 116, NSMinY(win) + 36, 15, NSFontWeightSemibold, NSColor.whiteColor);

    [NSGraphicsContext restoreGraphicsState];
    return CGImageRetain(rep.CGImage);
}

static void Mouse(NSView *v, NSEventType type, CGFloat x, CGFloat y) {
    NSEvent *e = [NSEvent mouseEventWithType:type location:NSMakePoint(x, y) modifierFlags:0 timestamp:0
                                windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1];
    if (type == NSEventTypeLeftMouseDown) [v mouseDown:e];
    else if (type == NSEventTypeLeftMouseDragged) [v mouseDragged:e];
    else [v mouseUp:e];
}

static void Drag(NSView *v, NSArray<NSValue *> *points) {
    NSPoint p = points.firstObject.pointValue;
    Mouse(v, NSEventTypeLeftMouseDown, p.x, p.y);
    for (NSValue *val in points) { p = val.pointValue; Mouse(v, NSEventTypeLeftMouseDragged, p.x, p.y); }
    Mouse(v, NSEventTypeLeftMouseUp, p.x, p.y);
}

static void DragRect(NSView *v, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    Drag(v, @[[NSValue valueWithPoint:NSMakePoint(x0, y0)], [NSValue valueWithPoint:NSMakePoint(x1, y1)]]);
}

static void Save(NSData *png, NSString *name) {
    [png writeToFile:[@"assets" stringByAppendingPathComponent:name] atomically:YES];
    printf("wrote assets/%s\n", name.UTF8String);
}

// Composes what the screen shows: the frozen screen, the overlay's drawing (dimming, outline,
// labels) and the toolbar. Layers don't draw themselves offscreen, so each part is drawn here.
// `crop` is in points, origin bottom-left; the result is at `scale` pixels per point.
static NSData *Render(Overlay *v, NSRect crop, CGFloat scale) {
    [v displayIfNeeded];
    [CATransaction flush];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:crop.size.width * scale pixelsHigh:crop.size.height * scale bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    CGContextRef c = g.CGContext;
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGContextScaleCTM(c, scale, scale);
    CGContextTranslateCTM(c, -crop.origin.x, -crop.origin.y);
    for (CALayer *l in v.layer.sublayers)
        if (l.zPosition == -1) CGContextDrawImage(c, v.bounds, (__bridge CGImageRef)l.contents);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = g;
    [v drawRect:v.bounds];
    [NSGraphicsContext restoreGraphicsState];
    for (NSView *bar in v.subviews) {
        if (bar.hidden) continue;
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, bar.frame.origin.x, bar.frame.origin.y);
        [bar.layer renderInContext:c];
        CGContextRestoreGState(c);
    }
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        CGImageRef img = FakeDesktop();
        // The overlay sizes itself to a screen; any screen works since the view is resized below.
        Overlay *ov = [[Overlay alloc] initWithImage:img screen:NSScreen.mainScreen];
        CGImageRelease(img);
        [ov setFrame:NSMakeRect(0, 0, W, H)];
        [ov setValue:@(S) forKey:@"scale"];
        for (CALayer *l in ov.layer.sublayers) if (l.zPosition == -1) l.frame = ov.bounds;
        for (NSView *sub in ov.subviews)  // the live HUD blur doesn't render offscreen; approximate it
            if ([sub isKindOfClass:Toolbar.class]) sub.layer.backgroundColor = [NSColor colorWithWhite:0.16 alpha:0.96].CGColor;

        DragRect(ov, 350, 190, 1090, 700);              // select the window
        DragRect(ov, 535, 465, 760, 495);              // pixelate the email
        DragRect(ov, 535, 357, 790, 387);              // pixelate the API key
        Save(Render(ov, NSMakeRect(250, 90, 940, 650), 1.5), @"screenshot-pixelate.png");

        ov.width = 1;
        ov.tool = ToolPen;                              // circle the plan
        NSMutableArray *pts = [NSMutableArray array];
        for (int i = 0; i <= 64; i++) {
            double t = -0.4 + i * (2 * M_PI + 0.5) / 64;
            [pts addObject:[NSValue valueWithPoint:NSMakePoint(640 + 135 * cos(t), 312 + 26 * sin(t) + i * 0.08)]];
        }
        Drag(ov, pts);
        Save(Render(ov, NSMakeRect(250, 90, 940, 650), 1.5), @"screenshot-draw.png");
        Save([ov png], @"screenshot-result.png");
    }
    return 0;
}
