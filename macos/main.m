// Screeen: a tiny menu bar screenshot tool for macOS.
// Click the menu bar icon (or press ⇧⌘2), drag an area, then pixelate, draw, copy or save.
// Scroll capture (S) scrolls the area and stitches it into one long image.

#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static const CGFloat kBlock = 12;              // pixelate block size, in points
static const CGFloat kWidths[] = {2, 4, 8};    // pen widths, in points
static const uint32_t kBitmapInfo = kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little;

static NSArray<NSColor *> *PenColors(void) {
    static NSArray *colors;
    if (!colors) colors = @[NSColor.systemRedColor, NSColor.systemYellowColor, NSColor.systemGreenColor,
                            NSColor.systemBlueColor, NSColor.blackColor, NSColor.whiteColor];
    return colors;
}

typedef NS_ENUM(NSInteger, Tool) { ToolPixelate, ToolPen };

#pragma mark - Canvas

// One change to the picture, in image pixels (origin bottom-left), so undo can replay it.
@interface Edit : NSObject
@property Tool tool;
@property CGRect rect;      // pixelate: the area; pen: the clip
@property CGPathRef path;   // pen
@property(strong) NSColor *color;
@property CGFloat width;    // pixelate: block size; pen: line width
@end

@implementation Edit
- (void)dealloc { CGPathRelease(_path); }
@end

// The frozen screen plus the edits applied to it.
@interface Canvas : NSObject
@property(readonly) CGImageRef image;  // current result
@end

@implementation Canvas {
    CGImageRef _base, _image;
    CGContextRef _ctx;
    NSMutableArray<Edit *> *_edits;
}

- (instancetype)initWithImage:(CGImageRef)img {
    self = [super init];
    _base = CGImageRetain(img);
    _edits = [NSMutableArray array];
    CGColorSpaceRef cs = CGImageGetColorSpace(img);
    cs = cs && CGColorSpaceGetModel(cs) == kCGColorSpaceModelRGB ? CGColorSpaceRetain(cs)
                                                                 : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _ctx = CGBitmapContextCreate(NULL, CGImageGetWidth(img), CGImageGetHeight(img), 8, 0, cs, kBitmapInfo);
    CGColorSpaceRelease(cs);
    [self replay];
    return self;
}

- (void)dealloc {
    CGImageRelease(_base);
    CGImageRelease(_image);
    CGContextRelease(_ctx);
}

- (void)add:(Edit *)e { [_edits addObject:e]; [self apply:e]; [self snapshot]; }

- (void)undo {
    if (!_edits.count) return;
    [_edits removeLastObject];
    [self replay];
}

- (void)replay {
    CGContextDrawImage(_ctx, [self bounds], _base);
    for (Edit *e in _edits) [self apply:e];
    [self snapshot];
}

- (CGRect)bounds { return CGRectMake(0, 0, CGBitmapContextGetWidth(_ctx), CGBitmapContextGetHeight(_ctx)); }

- (void)snapshot {
    CGImageRelease(_image);
    _image = CGBitmapContextCreateImage(_ctx);  // copy-on-write, cheap until the next edit
}

// Replaces each block of the area with its average colour. Blocks stretch slightly so they
// fill the area exactly, so no sharp pixels survive at the edges.
- (void)pixelate:(CGRect)r block:(CGFloat)block {
    r = CGRectIntersection(CGRectIntegral(r), [self bounds]);
    if (CGRectIsEmpty(r)) return;
    size_t bpr = CGBitmapContextGetBytesPerRow(_ctx), H = CGBitmapContextGetHeight(_ctx);
    uint8_t *data = CGBitmapContextGetData(_ctx);
    size_t x0 = r.origin.x, y0 = H - (size_t)CGRectGetMaxY(r), w = r.size.width, h = r.size.height;  // rows run top-down
    size_t nx = MAX(1, (size_t)round(w / block)), ny = MAX(1, (size_t)round(h / block));
    for (size_t by = 0; by < ny; by++) {
        size_t ya = y0 + by * h / ny, yb = y0 + (by + 1) * h / ny;
        for (size_t bx = 0; bx < nx; bx++) {
            size_t xa = x0 + bx * w / nx, xb = x0 + (bx + 1) * w / nx;
            uint64_t sum[4] = {0}, n = (xb - xa) * (yb - ya);
            for (size_t y = ya; y < yb; y++)
                for (uint8_t *p = data + y * bpr + xa * 4, *end = data + y * bpr + xb * 4; p < end; p += 4)
                    for (int c = 0; c < 4; c++) sum[c] += p[c];
            uint8_t avg[4];
            for (int c = 0; c < 4; c++) avg[c] = (uint8_t)((sum[c] + n / 2) / n);
            for (size_t y = ya; y < yb; y++)
                for (uint8_t *p = data + y * bpr + xa * 4, *end = data + y * bpr + xb * 4; p < end; p += 4)
                    memcpy(p, avg, 4);
        }
    }
}

- (void)apply:(Edit *)e {
    if (e.tool == ToolPixelate) {
        [self pixelate:e.rect block:e.width];
    } else {
        CGContextSaveGState(_ctx);
        CGContextClipToRect(_ctx, e.rect);
        CGContextSetLineCap(_ctx, kCGLineCapRound);
        CGContextSetLineJoin(_ctx, kCGLineJoinRound);
        CGContextSetLineWidth(_ctx, e.width);
        CGContextSetStrokeColorWithColor(_ctx, e.color.CGColor);
        CGContextAddPath(_ctx, e.path);
        CGContextStrokePath(_ctx);
        CGContextRestoreGState(_ctx);
    }
}

// PNG of an area of the result. `size` is its size in points, so Retina shots keep their on-screen size.
- (NSData *)pngOf:(CGRect)r size:(NSSize)size {
    r.origin.y = CGImageGetHeight(_image) - CGRectGetMaxY(r);  // CGImage rects are top-left based
    CGImageRef crop = CGImageCreateWithImageInRect(_image, r);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:crop];
    CGImageRelease(crop);
    rep.size = size;
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

@end

#pragma mark - Toolbar

@protocol ToolbarDelegate
@property(readonly) Tool tool;
@property(readonly) NSInteger color, width;
@property(readonly) BOOL canScroll;
- (void)toolbarPicked:(NSButton *)button;
@end

typedef NS_ENUM(NSInteger, Action) { ActPixelate, ActPen, ActColor, ActWidth, ActCopy, ActSave, ActScroll };

@interface Toolbar : NSVisualEffectView
@property(weak) id<ToolbarDelegate> delegate;
- (void)refresh;
@end

@implementation Toolbar {
    NSArray<NSButton *> *_tools, *_colors, *_widths, *_scroll, *_actions;
}

- (instancetype)init {
    self = [super initWithFrame:NSZeroRect];
    self.material = NSVisualEffectMaterialHUDWindow;
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.state = NSVisualEffectStateActive;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 9;
    self.hidden = YES;

    _tools = @[[self symbol:@"checkerboard.rectangle" tip:@"Pixelate (P)" kind:ActPixelate],
               [self symbol:@"pencil" tip:@"Draw (D)" kind:ActPen]];
    NSMutableArray *colors = [NSMutableArray array], *widths = [NSMutableArray array];
    for (NSUInteger i = 0; i < PenColors().count; i++)
        [colors addObject:[self dot:PenColors()[i] size:14 kind:ActColor tag:i]];
    for (NSInteger i = 0; i < 3; i++)
        [widths addObject:[self dot:NSColor.whiteColor size:kWidths[i] + 4 kind:ActWidth tag:i]];
    _colors = colors;
    _widths = widths;
    _scroll = @[[self symbol:@"arrow.down.doc" tip:@"Scroll capture (S)" kind:ActScroll]];
    _actions = @[[self symbol:@"doc.on.doc" tip:@"Copy to clipboard (⌘C or Return)" kind:ActCopy],
                 [self symbol:@"square.and.arrow.down" tip:@"Save as PNG (⌘S)" kind:ActSave]];
    return self;
}

- (NSButton *)button:(Action)kind tag:(NSInteger)tag width:(CGFloat)w {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, w, 30)];
    b.bordered = NO;
    b.title = @"";
    b.target = self;
    b.action = @selector(picked:);
    b.identifier = [NSString stringWithFormat:@"%ld", (long)kind];
    b.tag = tag;
    b.wantsLayer = YES;
    b.layer.cornerRadius = 6;
    [self addSubview:b];
    return b;
}

- (NSButton *)symbol:(NSString *)name tip:(NSString *)tip kind:(Action)kind {
    NSButton *b = [self button:kind tag:0 width:34];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightMedium];
    b.image = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:tip] imageWithSymbolConfiguration:cfg];
    b.contentTintColor = NSColor.whiteColor;
    b.toolTip = tip;
    return b;
}

- (NSButton *)dot:(NSColor *)color size:(CGFloat)d kind:(Action)kind tag:(NSInteger)tag {
    NSButton *b = [self button:kind tag:tag width:24];
    CALayer *l = [CALayer layer];
    l.frame = CGRectMake((24 - d) / 2, (30 - d) / 2, d, d);
    l.cornerRadius = d / 2;
    l.backgroundColor = color.CGColor;
    l.borderColor = [NSColor colorWithWhite:1 alpha:0.6].CGColor;
    [b.layer addSublayer:l];
    return b;
}

- (void)picked:(NSButton *)b { [_delegate toolbarPicked:b]; }

// Shows the pen options only while drawing, highlights the current choices and resizes to fit.
- (void)refresh {
    BOOL pen = _delegate.tool == ToolPen;
    CGFloat x = 5;
    for (NSArray<NSButton *> *group in @[_tools, _colors, _widths, _scroll, _actions]) {
        BOOL show = group == _scroll ? _delegate.canScroll : pen || (group != _colors && group != _widths);
        for (NSButton *b in group) {
            b.hidden = !show;
            if (!show) continue;
            [b setFrameOrigin:NSMakePoint(x, 4)];
            x += b.frame.size.width;
        }
        if (show) x += 8;
    }
    [self setFrameSize:NSMakeSize(x - 3, 38)];

    for (NSButton *b in _tools)
        b.layer.backgroundColor = ([_tools indexOfObject:b] == (NSUInteger)_delegate.tool
                                   ? NSColor.controlAccentColor : NSColor.clearColor).CGColor;
    for (NSButton *b in _colors) b.layer.sublayers.firstObject.borderWidth = b.tag == _delegate.color ? 2.5 : 1;
    for (NSButton *b in _widths)
        b.layer.sublayers.firstObject.backgroundColor =
            [NSColor colorWithWhite:1 alpha:b.tag == _delegate.width ? 1 : 0.4].CGColor;
}

- (void)mouseDown:(NSEvent *)e {}  // clicks between buttons must not reach the overlay
@end

#pragma mark - Overlay

@class Overlay;
@protocol OverlayDelegate
- (void)overlayDidClose:(Overlay *)overlay;
- (void)overlay:(Overlay *)overlay scrollCapture:(NSRect)area screen:(NSScreen *)screen;
@end

@interface OverlayWindow : NSWindow
@end
@implementation OverlayWindow
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// A full-screen window showing the frozen screen, where the area is picked and edited.
@interface Overlay : NSView <ToolbarDelegate>
@property(weak) id<OverlayDelegate> delegate;
@property(nonatomic) Tool tool;
@property NSInteger color, width;
@end

@implementation Overlay {
    OverlayWindow *_win;
    Canvas *_canvas;
    NSScreen *_screen;
    NSRect _imageRect;        // where the image is shown, in view points
    BOOL _result;             // showing a scroll capture: the selection is the whole image
    CGFloat _scale;           // image pixels per view point
    CALayer *_imageLayer;
    Toolbar *_bar;
    NSRect _sel;              // selection, in view points
    BOOL _hasSel;
    enum { DragNone, DragSelect, DragEdit } _drag;
    NSPoint _start, _cur, _last;
    CGMutablePathRef _stroke; // pen stroke in progress, view points
}

- (instancetype)initWithImage:(CGImageRef)img screen:(NSScreen *)screen result:(BOOL)result {
    NSRect f = screen.frame;
    self = [super initWithFrame:NSMakeRect(0, 0, f.size.width, f.size.height)];
    _canvas = [[Canvas alloc] initWithImage:img];
    _screen = screen;
    _result = result;
    CGFloat w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    if (result) {
        // Shrink the long image to fit, leaving room for the toolbar on its right.
        NSRect room = NSInsetRect(self.bounds, 70, 24);
        _scale = MAX(screen.backingScaleFactor, MAX(w / room.size.width, h / room.size.height));
        NSSize sz = NSMakeSize(w / _scale, h / _scale);
        _imageRect = NSMakeRect(round(NSMidX(room) - sz.width / 2), round(NSMidY(room) - sz.height / 2), sz.width, sz.height);
    } else {
        _scale = w / f.size.width;
        _imageRect = self.bounds;
    }

    self.wantsLayer = YES;
    if (result) self.layer.backgroundColor = [NSColor colorWithWhite:0.12 alpha:1].CGColor;
    _imageLayer = [CALayer layer];
    _imageLayer.frame = _imageRect;
    _imageLayer.magnificationFilter = kCAFilterTrilinear;
    _imageLayer.minificationFilter = kCAFilterTrilinear;
    _imageLayer.zPosition = -1;
    [self.layer addSublayer:_imageLayer];
    [self showCanvas];

    _bar = [Toolbar new];
    _bar.delegate = self;
    [self addSubview:_bar];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseMoved | NSTrackingCursorUpdate | NSTrackingActiveAlways | NSTrackingInVisibleRect
        owner:self userInfo:nil]];

    _win = [[OverlayWindow alloc] initWithContentRect:f styleMask:NSWindowStyleMaskBorderless
                                              backing:NSBackingStoreBuffered defer:NO screen:screen];
    _win.level = NSScreenSaverWindowLevel;
    _win.releasedWhenClosed = NO;
    _win.hasShadow = NO;
    _win.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    _win.contentView = self;
    [_win setFrame:f display:NO];  // initWithContentRect may move it below the menu bar
    if (result) [self select:_imageRect];
    return self;
}

- (void)dealloc { CGPathRelease(_stroke); }

- (void)show {
    [NSApp activate];
    [_win makeKeyAndOrderFront:nil];
    [_win makeFirstResponder:self];
    [NSCursor.crosshairCursor set];
}

- (void)close {
    [_win orderOut:nil];
    _win.contentView = nil;  // the window holds this view and this view holds the window
    _win = nil;
    [NSCursor.arrowCursor set];
    [_delegate overlayDidClose:self];
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

- (void)showCanvas {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _imageLayer.contents = (__bridge id)_canvas.image;
    [CATransaction commit];
}

- (CGRect)pixels:(NSRect)r {
    CGFloat x = r.origin.x - _imageRect.origin.x, y = r.origin.y - _imageRect.origin.y;
    return CGRectIntegral(CGRectMake(x * _scale, y * _scale, r.size.width * _scale, r.size.height * _scale));
}

- (BOOL)canScroll { return !_result; }

- (NSRect)dragRect {
    NSRect r = NSMakeRect(MIN(_start.x, _cur.x), MIN(_start.y, _cur.y), fabs(_cur.x - _start.x), fabs(_cur.y - _start.y));
    return NSIntersectionRect(r, _drag == DragEdit ? _sel : self.bounds);
}

- (NSRect)shownSel { return _drag == DragSelect ? [self dragRect] : _sel; }

#pragma mark Cursor

- (NSCursor *)penCursor {
    CGFloat d = MAX(kWidths[_width], 4) + 4;
    NSColor *color = PenColors()[_color];
    CGFloat brightness = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace].brightnessComponent;
    NSImage *img = [NSImage imageWithSize:NSMakeSize(d, d) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, 1, 1)];
        [color setFill];
        [p fill];
        [[NSColor colorWithWhite:brightness > 0.6 ? 0 : 1 alpha:0.9] setStroke];
        [p stroke];
        return YES;
    }];
    return [[NSCursor alloc] initWithImage:img hotSpot:NSMakePoint(d / 2, d / 2)];
}

- (void)updateCursorAt:(NSPoint)p {
    if (!_bar.hidden && NSPointInRect(p, _bar.frame)) [NSCursor.arrowCursor set];
    else if (_hasSel && _tool == ToolPen && NSPointInRect(p, _sel)) [[self penCursor] set];
    else [NSCursor.crosshairCursor set];
}

- (void)mouseMoved:(NSEvent *)e { [self updateCursorAt:[self convertPoint:e.locationInWindow fromView:nil]]; }
- (void)cursorUpdate:(NSEvent *)e { [self mouseMoved:e]; }

#pragma mark Drawing

- (void)drawRect:(NSRect)dirty {
    CGContextRef c = NSGraphicsContext.currentContext.CGContext;
    NSRect s = [self shownSel];
    BOOL anySel = _hasSel || _drag == DragSelect;

    CGContextSetRGBFillColor(c, 0, 0, 0, 0.45);  // dim everything outside the selection
    CGContextAddRect(c, self.bounds);
    if (anySel) CGContextAddRect(c, s);
    CGContextEOFillPath(c);

    if (!anySel) {
        [self label:@"Drag to select an area  ·  Esc to cancel"
                 at:NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds)) centered:YES];
        return;
    }
    CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.9);
    CGContextSetLineWidth(c, 1);
    CGContextStrokeRect(c, NSInsetRect(s, -0.5, -0.5));

    if (_drag == DragSelect) {
        NSString *size = [NSString stringWithFormat:@"%.0f × %.0f", s.size.width, s.size.height];
        CGFloat y = NSMaxY(s) + 24 < NSMaxY(self.bounds) ? NSMaxY(s) + 4 : NSMaxY(s) - 24;
        [self label:size at:NSMakePoint(NSMinX(s), y) centered:NO];
    } else if (_drag == DragEdit && _tool == ToolPixelate) {
        CGFloat dash[] = {4, 4};
        CGContextSetLineDash(c, 0, dash, 2);
        CGContextStrokeRect(c, [self dragRect]);
    } else if (_drag == DragEdit && _stroke) {
        CGContextClipToRect(c, _sel);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextSetLineWidth(c, kWidths[_width]);
        CGContextSetStrokeColorWithColor(c, PenColors()[_color].CGColor);
        CGContextAddPath(c, _stroke);
        CGContextStrokePath(c);
    }
}

- (void)label:(NSString *)text at:(NSPoint)p centered:(BOOL)centered {
    NSDictionary *a = @{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:centered ? 13 : 11 weight:NSFontWeightMedium],
                        NSForegroundColorAttributeName: NSColor.whiteColor};
    NSSize ts = [text sizeWithAttributes:a];
    CGFloat pad = centered ? 10 : 5;
    NSRect box = NSMakeRect(p.x, p.y, ts.width + 2 * pad, ts.height + pad);
    if (centered) box.origin = NSMakePoint(p.x - box.size.width / 2, p.y - box.size.height / 2);
    [[NSColor colorWithWhite:0 alpha:0.7] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:box xRadius:box.size.height / 2.5 yRadius:box.size.height / 2.5] fill];
    [text drawAtPoint:NSMakePoint(box.origin.x + pad, box.origin.y + pad / 2) withAttributes:a];
}

#pragma mark Mouse

- (void)mouseDown:(NSEvent *)ev {
    _start = _cur = _last = [self convertPoint:ev.locationInWindow fromView:nil];
    if (_hasSel && NSPointInRect(_start, _sel)) {
        _drag = DragEdit;
        if (_tool == ToolPen) {
            CGPathRelease(_stroke);
            _stroke = CGPathCreateMutable();
            CGPathMoveToPoint(_stroke, NULL, _start.x, _start.y);
            CGPathAddLineToPoint(_stroke, NULL, _start.x, _start.y);  // a click leaves a dot
        }
    } else if (_result) {
        return;  // a scroll capture keeps its selection
    } else {
        _drag = DragSelect;
        _bar.hidden = YES;
    }
    self.needsDisplay = YES;
}

- (void)mouseDragged:(NSEvent *)ev {
    _cur = [self convertPoint:ev.locationInWindow fromView:nil];
    if (_drag == DragEdit && _tool == ToolPen) {
        // Curve through the midpoints between mouse samples, so strokes look smooth.
        NSPoint mid = NSMakePoint((_last.x + _cur.x) / 2, (_last.y + _cur.y) / 2);
        CGPathAddQuadCurveToPoint(_stroke, NULL, _last.x, _last.y, mid.x, mid.y);
        _last = _cur;
    }
    self.needsDisplay = YES;
}

- (void)mouseUp:(NSEvent *)ev {
    _cur = [self convertPoint:ev.locationInWindow fromView:nil];
    if (_drag == DragSelect) {
        NSRect r = [self dragRect];
        if (r.size.width >= 4 && r.size.height >= 4) [self select:r];
        else if (_hasSel) [self placeToolbar];  // a stray click keeps the old selection
    } else if (_drag == DragEdit) {
        Edit *e = [Edit new];
        e.tool = _tool;
        if (_tool == ToolPixelate) {
            NSRect r = [self dragRect];
            e.rect = [self pixels:r];
            e.width = round(kBlock * _screen.backingScaleFactor);
            if (r.size.width >= 2 && r.size.height >= 2) [_canvas add:e];
        } else {
            CGPathAddLineToPoint(_stroke, NULL, _cur.x, _cur.y);
            CGAffineTransform t = CGAffineTransformMake(_scale, 0, 0, _scale,
                                                        -_imageRect.origin.x * _scale, -_imageRect.origin.y * _scale);
            e.path = CGPathCreateCopyByTransformingPath(_stroke, &t);
            e.rect = [self pixels:_sel];
            e.color = PenColors()[_color];
            e.width = kWidths[_width] * _screen.backingScaleFactor;
            [_canvas add:e];
            CGPathRelease(_stroke);
            _stroke = NULL;
        }
        [self showCanvas];
    }
    _drag = DragNone;
    [self updateCursorAt:_cur];
    self.needsDisplay = YES;
}

- (void)select:(NSRect)r {
    _sel = r;
    _hasSel = YES;
    [self placeToolbar];
    self.needsDisplay = YES;
}

#pragma mark Keys

- (void)keyDown:(NSEvent *)ev {
    NSString *k = ev.charactersIgnoringModifiers.lowercaseString;
    NSEventModifierFlags mods = ev.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift |
                                                    NSEventModifierFlagOption | NSEventModifierFlagControl);
    BOOL cmd = mods == NSEventModifierFlagCommand, plain = mods == 0;
    if (ev.keyCode == kVK_Escape) [self close];
    else if (_drag != DragNone) return;
    else if (cmd && [k isEqualToString:@"z"]) { [_canvas undo]; [self showCanvas]; }
    else if (cmd && [k isEqualToString:@"a"]) [self select:_imageRect];
    else if (!_hasSel) return;
    else if (cmd && [k isEqualToString:@"c"]) [self copyImage];
    else if (cmd && [k isEqualToString:@"s"]) [self saveImage];
    else if (plain && (ev.keyCode == kVK_Return || ev.keyCode == kVK_ANSI_KeypadEnter)) [self copyImage];
    else if (plain && [k isEqualToString:@"p"]) self.tool = ToolPixelate;
    else if (plain && [k isEqualToString:@"d"]) self.tool = ToolPen;
    else if (plain && [k isEqualToString:@"s"] && !_result) [self scrollCapture];
}

- (void)scrollCapture {
    NSRect area = NSIntegralRect(_sel);
    NSScreen *screen = _screen;
    id<OverlayDelegate> d = _delegate;
    [self close];
    [d overlay:self scrollCapture:area screen:screen];
}

#pragma mark Toolbar

- (void)setTool:(Tool)t {
    _tool = t;
    if (_hasSel) [self placeToolbar];
}

- (void)toolbarPicked:(NSButton *)b {
    switch ((Action)b.identifier.integerValue) {
        case ActPixelate: self.tool = ToolPixelate; break;
        case ActPen:      self.tool = ToolPen; break;
        case ActColor:    _color = b.tag; self.tool = ToolPen; break;
        case ActWidth:    _width = b.tag; self.tool = ToolPen; break;
        case ActCopy:     [self copyImage]; break;
        case ActSave:     [self saveImage]; break;
        case ActScroll:   [self scrollCapture]; break;
    }
}

// Below the selection, else above it, else inside its bottom edge; always on screen.
- (void)placeToolbar {
    [_bar refresh];
    NSSize sz = _bar.frame.size;
    NSRect B = self.bounds;
    NSPoint o = NSMakePoint(NSMaxX(_sel) - sz.width, NSMinY(_sel) - sz.height - 8);
    if (_result && o.y < NSMinY(B) + 4) o = NSMakePoint(NSMaxX(_sel) + 8, NSMinY(_sel));  // no room below a tall image
    if (o.y < NSMinY(B) + 4) o.y = NSMaxY(_sel) + 8;
    if (o.y + sz.height > NSMaxY(B) - 4) o.y = NSMinY(_sel) + 8;
    o.x = MAX(NSMinX(B) + 4, MIN(o.x, NSMaxX(B) - sz.width - 4));
    [_bar setFrameOrigin:o];
    _bar.hidden = NO;
}

#pragma mark Output

- (NSData *)png {
    CGRect px = [self pixels:_sel];
    CGFloat k = _screen.backingScaleFactor;
    return [_canvas pngOf:px size:NSMakeSize(px.size.width / k, px.size.height / k)];
}

- (void)copyImage {
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    [pb clearContents];
    [pb setData:[self png] forType:NSPasteboardTypePNG];
    [self close];
}

- (void)saveImage {
    NSData *data = [self png];
    // Same folder and naming as macOS's own screenshots.
    NSString *dir = [[[NSUserDefaults alloc] initWithSuiteName:@"com.apple.screencapture"] stringForKey:@"location"];
    dir = dir.length ? dir.stringByExpandingTildeInPath : [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyy-MM-dd 'at' HH.mm.ss";

    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[UTTypePNG];
    panel.directoryURL = [NSURL fileURLWithPath:dir isDirectory:YES];
    panel.nameFieldStringValue = [NSString stringWithFormat:@"Screenshot %@.png", [df stringFromDate:NSDate.date]];
    [panel beginSheetModalForWindow:_win completionHandler:^(NSModalResponse res) {
        if (res != NSModalResponseOK) { [self->_win makeFirstResponder:self]; return; }
        NSError *err;
        if ([data writeToURL:panel.URL options:NSDataWritingAtomic error:&err]) [self close];
        else [[NSAlert alertWithError:err] beginSheetModalForWindow:self->_win completionHandler:nil];
    }];
}

@end

#pragma mark - Scroll capture

static const size_t kMaxHeight = 30000;  // pixels; a longer capture stops here

static uint64_t RowHash(const uint8_t *p, size_t n) {
    uint64_t h = 1469598103934665603ULL;
    for (size_t i = 0; i < n; i++) h = (h ^ p[i]) * 1099511628211ULL;
    return h;
}

// How many pixel rows the content moved up between two frames, comparing rows in [top, end)
// that aren't one flat colour. -1 if no offset matches well enough.
static long FindShift(const uint64_t *prev, const uint64_t *cur, const bool *flat, long top, long end, long expect) {
    long best = -1;
    double bestScore = 0;
    for (long dy = 0; dy <= end - top - 8; dy++) {
        long n = 0, hit = 0;
        for (long r = top; r < end - dy; r++) {
            if (flat[r]) continue;
            n++;
            hit += cur[r] == prev[r + dy];
        }
        if (n < 4 || hit < 4) continue;
        double score = (double)hit / n;
        // Repeating content can match at several offsets: prefer the one nearest the scroll we asked for.
        if (score > bestScore + 0.02 || (score > bestScore - 0.02 && labs(dy - expect) < labs(best - expect))) {
            best = dy;
            bestScore = MAX(score, bestScore);
        }
    }
    return bestScore >= 0.6 ? best : -1;
}

// Scrolls an area of the screen and stitches what passes through it into one long image.
@interface ScrollCapture : NSObject
@property(atomic) BOOL stopped;
- (instancetype)initWithArea:(NSRect)area screen:(NSScreen *)screen done:(void (^)(CGImageRef img, NSString *error))done;
- (void)start;
@end

@implementation ScrollCapture {
    NSRect _area;              // view points, as picked on the overlay
    NSScreen *_screen;
    void (^_done)(CGImageRef, NSString *);
    SCContentFilter *_filter;
    SCStreamConfiguration *_cfg;
    CGColorSpaceRef _cs;
    size_t _W, _H;             // frame size, in pixels
    CGPoint _center, _mouse;   // global, top-left origin
    NSPanel *_panel;
    NSTextField *_label;
    id _keys;
}

- (instancetype)initWithArea:(NSRect)area screen:(NSScreen *)screen done:(void (^)(CGImageRef, NSString *))done {
    self = [super init];
    _area = area;
    _screen = screen;
    _done = done;
    CGFloat k = screen.backingScaleFactor, top = NSScreen.screens.firstObject.frame.size.height;
    _W = (size_t)round(area.size.width * k);
    _H = (size_t)round(area.size.height * k);
    NSPoint c = NSMakePoint(screen.frame.origin.x + NSMidX(area), screen.frame.origin.y + NSMidY(area));
    _center = CGPointMake(c.x, top - c.y);
    _mouse = CGPointMake(NSEvent.mouseLocation.x, top - NSEvent.mouseLocation.y);
    return self;
}

- (void)dealloc { CGColorSpaceRelease(_cs); }

- (void)start {
    [self showPanel];
    _keys = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^(NSEvent *e) {
        if (e.keyCode == kVK_Escape) self.stopped = YES;
    }];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [self run]; });
}

- (void)stop:(id)sender { self.stopped = YES; }

// A small "Stop" pill next to the area. It is left out of the capture.
- (void)showPanel {
    NSRect f = _screen.frame;
    NSSize ps = NSMakeSize(250, 38);
    NSPoint o = NSMakePoint(f.origin.x + NSMidX(_area) - ps.width / 2, f.origin.y + NSMinY(_area) - ps.height - 10);
    if (o.y < NSMinY(f) + 4) o.y = f.origin.y + NSMaxY(_area) + 10;
    if (o.y + ps.height > NSMaxY(f) - 4) o.y = f.origin.y + NSMinY(_area) + 10;
    o.x = MAX(NSMinX(f) + 4, MIN(o.x, NSMaxX(f) - ps.width - 4));

    _panel = [[NSPanel alloc] initWithContentRect:(NSRect){o, ps}
                                        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                          backing:NSBackingStoreBuffered defer:NO];
    _panel.level = NSScreenSaverWindowLevel;
    _panel.releasedWhenClosed = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;

    NSVisualEffectView *v = [[NSVisualEffectView alloc] initWithFrame:(NSRect){NSZeroPoint, ps}];
    v.material = NSVisualEffectMaterialHUDWindow;
    v.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    v.state = NSVisualEffectStateActive;
    v.wantsLayer = YES;
    v.layer.cornerRadius = 9;
    _label = [NSTextField labelWithString:@"Scroll capturing…"];
    _label.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    _label.textColor = NSColor.whiteColor;
    _label.frame = NSMakeRect(12, 10, 150, 18);
    NSButton *stop = [NSButton buttonWithTitle:@"Stop (Esc)" target:self action:@selector(stop:)];
    stop.frame = NSMakeRect(ps.width - 96, 5, 90, 28);
    [v addSubview:_label];
    [v addSubview:stop];
    _panel.contentView = v;
    [_panel orderFrontRegardless];
}

// Called on a background queue from here on.

- (NSString *)prepare {
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    __block SCShareableContent *content;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *c, NSError *e) { content = c; dispatch_semaphore_signal(s); }];
    dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    CGDirectDisplayID displayID = [_screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    SCDisplay *display = nil;
    for (SCDisplay *d in content.displays) if (d.displayID == displayID) display = d;
    if (!display) return @"Couldn't find the display to capture.";
    NSMutableArray *me = [NSMutableArray array];  // leave our own Stop panel out
    for (SCRunningApplication *a in content.applications) if (a.processID == getpid()) [me addObject:a];
    _filter = [[SCContentFilter alloc] initWithDisplay:display excludingApplications:me exceptingWindows:@[]];
    _cfg = [SCStreamConfiguration new];
    _cfg.sourceRect = CGRectMake(_area.origin.x, _screen.frame.size.height - NSMaxY(_area), _area.size.width, _area.size.height);
    _cfg.width = _W;
    _cfg.height = _H;
    _cfg.showsCursor = NO;
    _cfg.captureResolution = SCCaptureResolutionBest;
    return nil;
}

// One frame of the area as tightly packed BGRA rows, top row first.
- (NSData *)grab {
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    __block CGImageRef img = NULL;
    [SCScreenshotManager captureImageWithFilter:_filter configuration:_cfg completionHandler:^(CGImageRef i, NSError *e) {
        img = CGImageRetain(i);
        dispatch_semaphore_signal(s);
    }];
    dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    if (!img) return nil;
    if (!_cs) {
        CGColorSpaceRef cs = CGImageGetColorSpace(img);
        _cs = cs && CGColorSpaceGetModel(cs) == kCGColorSpaceModelRGB ? CGColorSpaceRetain(cs)
                                                                       : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    }
    NSMutableData *d = [NSMutableData dataWithLength:_W * _H * 4];
    CGContextRef ctx = CGBitmapContextCreate(d.mutableBytes, _W, _H, 8, _W * 4, _cs, kBitmapInfo);
    CGContextSetBlendMode(ctx, kCGBlendModeCopy);
    CGContextDrawImage(ctx, CGRectMake(0, 0, _W, _H), img);
    CGContextRelease(ctx);
    CGImageRelease(img);
    return d;
}

// Waits, then captures until two frames in a row match, so smooth scrolling has finished.
- (NSData *)settledFrame:(useconds_t)wait {
    usleep(wait);
    NSData *a = [self grab];
    for (int i = 0; a && i < 8; i++) {
        usleep(80000);
        NSData *b = [self grab];
        if ([a isEqualToData:b]) return b;
        a = b;
    }
    return a;
}

- (void)scroll:(int)points {
    CGWarpMouseCursorPosition(_center);  // scrolling goes to whatever is under the pointer
    for (int left = points; left > 0 && !self.stopped;) {
        int d = MIN(left, 40);
        left -= d;
        CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, -d);
        CGEventSetIntegerValueField(e, kCGScrollWheelEventIsContinuous, 1);
        CGEventSetLocation(e, _center);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
        usleep(8000);
    }
}

- (void)hashes:(NSData *)frame into:(uint64_t *)h flat:(bool *)flat {
    const uint8_t *p = frame.bytes;
    for (size_t r = 0; r < _H; r++) {
        const uint8_t *row = p + r * _W * 4;
        h[r] = RowHash(row, _W * 4);
        if (!flat) continue;
        const uint32_t *px = (const uint32_t *)row;
        size_t x = 1;
        while (x < _W && px[x] == px[0]) x++;
        flat[r] = x == _W;
    }
}

- (void)run {
    NSString *err = [self prepare];
    NSData *prev = err ? nil : [self settledFrame:100000];
    if (!prev) return [self finish:nil error:err ?: @"Couldn't capture the screen."];

    size_t bpr = _W * 4, H = _H;
    NSMutableData *out = [NSMutableData dataWithData:prev];
    size_t rows = H, frames = 1;
    uint64_t *ph = malloc(H * sizeof *ph), *ch = malloc(H * sizeof *ch);
    bool *flat = malloc(H);
    [self hashes:prev into:ph flat:NULL];
    int step = MAX(20, (int)(_area.size.height * 0.75));  // points; keeps a quarter of the area as overlap
    long expect = lround(step * _screen.backingScaleFactor);

    while (!self.stopped && rows < kMaxHeight) {
        [self scroll:step];
        NSData *cur = [self settledFrame:150000];
        if (!cur) break;
        [self hashes:cur into:ch flat:flat];

        // Rows the same at the top and bottom of both frames are fixed headers and footers.
        size_t top = 0, foot = 0;
        while (top < H && ph[top] == ch[top]) top++;
        if (top == H) break;  // nothing moved: the end of the page
        while (foot < H - top && ph[H - 1 - foot] == ch[H - 1 - foot]) foot++;
        long dy = FindShift(ph, ch, flat, (long)top, (long)(H - foot), expect);
        if (dy <= 0) break;   // didn't move, or lost track of the content

        // The result ends with the last frame's footer: swap it for the new rows plus this frame's footer.
        out.length -= foot * bpr;
        [out appendBytes:(const uint8_t *)cur.bytes + (H - foot - dy) * bpr length:(foot + dy) * bpr];
        rows += dy;
        frames++;
        prev = cur;
        uint64_t *t = ph; ph = ch; ch = t;
        NSString *text = [NSString stringWithFormat:@"Captured %zu screens…", frames];
        dispatch_async(dispatch_get_main_queue(), ^{ self->_label.stringValue = text; });
    }
    free(ph);
    free(ch);
    free(flat);

    rows = MIN(rows, kMaxHeight);
    CGDataProviderRef dp = CGDataProviderCreateWithCFData((__bridge CFDataRef)out);
    CGImageRef img = CGImageCreate(_W, rows, 8, 32, bpr, _cs, kBitmapInfo, dp, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(dp);
    [self finish:img error:nil];
    CGImageRelease(img);
}

- (void)finish:(CGImageRef)img error:(NSString *)err {
    CGImageRetain(img);
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSEvent removeMonitor:self->_keys];
        [self->_panel orderOut:nil];
        CGWarpMouseCursorPosition(self->_mouse);
        self->_done(img, err);
        CGImageRelease(img);
    });
}

@end

#pragma mark - App

@interface App : NSObject <NSApplicationDelegate, OverlayDelegate>
- (void)capture;
@end

static OSStatus HotKeyPressed(EventHandlerCallRef next, EventRef event, void *app) {
    [(__bridge App *)app capture];
    return noErr;
}

@implementation App {
    NSStatusItem *_item;
    Overlay *_overlay;
    ScrollCapture *_scroller;
    BOOL _capturing;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _item.button.image = [NSImage imageWithSystemSymbolName:@"viewfinder" accessibilityDescription:@"Screeen"];
    _item.button.toolTip = @"Take a screenshot (⇧⌘2)";
    _item.button.target = self;
    _item.button.action = @selector(clicked:);
    [_item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];

    // ⇧⌘2 from anywhere. Carbon hot keys need no Accessibility permission.
    EventTypeSpec spec = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallApplicationEventHandler(HotKeyPressed, 1, &spec, (__bridge void *)self, NULL);
    EventHotKeyRef ref;
    RegisterEventHotKey(kVK_ANSI_2, cmdKey | shiftKey, (EventHotKeyID){'scrn', 1}, GetApplicationEventTarget(), 0, &ref);
}

- (void)clicked:(id)sender {
    NSEvent *e = NSApp.currentEvent;
    if (e.type == NSEventTypeRightMouseUp || (e.modifierFlags & NSEventModifierFlagControl)) {
        NSMenu *m = [NSMenu new];
        NSMenuItem *shot = [m addItemWithTitle:@"Take Screenshot" action:@selector(capture) keyEquivalent:@"2"];
        shot.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
        shot.target = self;
        NSMenuItem *login = [m addItemWithTitle:@"Open at Login" action:@selector(toggleLogin) keyEquivalent:@""];
        login.target = self;
        login.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled;
        [m addItemWithTitle:@"Check for Updates…" action:@selector(checkForUpdates) keyEquivalent:@""].target = self;
        [m addItem:NSMenuItem.separatorItem];
        [m addItemWithTitle:@"Quit Screeen" action:@selector(terminate:) keyEquivalent:@"q"];
        _item.menu = m;               // a menu set on the item opens on the next click...
        [_item.button performClick:nil];
        _item.menu = nil;             // ...so remove it, or left clicks would open it too
    } else {
        // Give the menu bar button time to un-highlight before the screen is frozen.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self capture]; });
    }
}

- (void)toggleLogin {
    SMAppService *s = SMAppService.mainAppService;
    NSError *err;
    BOOL ok = s.status == SMAppServiceStatusEnabled ? [s unregisterAndReturnError:&err] : [s registerAndReturnError:&err];
    if (!ok) [self alert:@"Couldn't change Open at Login" info:err.localizedDescription];
}

// Only when asked: Screeen makes no other network requests.
- (void)checkForUpdates {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://api.github.com/repos/luckyshot/screeen/releases/latest"]];
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    req.timeoutInterval = 15;
    [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *res, NSError *err) {
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        id tag = [json isKindOfClass:NSDictionary.class] ? json[@"tag_name"] : nil;
        NSString *latest = [tag isKindOfClass:NSString.class] && [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ [self showUpdate:latest error:err]; });
    }] resume];
}

- (void)showUpdate:(NSString *)latest error:(NSError *)err {
    NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0";
    if (!latest) {
        [self alert:@"Couldn't check for updates"
               info:err.localizedDescription ?: @"GitHub didn't return the latest release. Try again later."];
        return;
    }
    if ([latest compare:current options:NSNumericSearch] != NSOrderedDescending) {
        [self alert:@"Screeen is up to date" info:[NSString stringWithFormat:@"You have version %@, the latest.", current]];
        return;
    }
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"Screeen %@ is available", latest];
    a.informativeText = [NSString stringWithFormat:@"You have version %@. Download the new version from GitHub, "
                                                    "then quit Screeen and replace it in Applications.", current];
    [a addButtonWithTitle:@"Download"];
    [a addButtonWithTitle:@"Later"];
    [NSApp activate];
    if ([a runModal] == NSAlertFirstButtonReturn)
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/luckyshot/screeen/releases/latest"]];
}

- (void)alert:(NSString *)title info:(NSString *)info {
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    a.informativeText = info ?: @"";
    [NSApp activate];
    [a runModal];
}

- (void)capture {
    if (_overlay || _capturing || _scroller) return;
    if (!CGPreflightScreenCaptureAccess()) {
        CGRequestScreenCaptureAccess();
        NSAlert *a = [NSAlert new];
        a.messageText = @"Screeen needs Screen Recording permission";
        a.informativeText = @"Turn on Screeen in System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen Screeen.";
        [a addButtonWithTitle:@"Open System Settings"];
        [a addButtonWithTitle:@"Cancel"];
        [NSApp activate];
        if ([a runModal] == NSAlertFirstButtonReturn)
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
                @"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
        return;
    }
    _capturing = YES;

    // Capture the display the mouse is on.
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *s in NSScreen.screens) if (NSMouseInRect(NSEvent.mouseLocation, s.frame, NO)) screen = s;
    CGDirectDisplayID displayID = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    SCStreamConfiguration *cfg = [SCStreamConfiguration new];
    cfg.width = (size_t)(screen.frame.size.width * screen.backingScaleFactor);
    cfg.height = (size_t)(screen.frame.size.height * screen.backingScaleFactor);
    cfg.showsCursor = NO;
    cfg.captureResolution = SCCaptureResolutionBest;

    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *err) {
        SCDisplay *display = nil;
        for (SCDisplay *d in content.displays) if (d.displayID == displayID) display = d;
        if (!display) { [self captured:NULL screen:nil error:err]; return; }
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
        [SCScreenshotManager captureImageWithFilter:filter configuration:cfg
            completionHandler:^(CGImageRef img, NSError *err2) { [self captured:img screen:screen error:err2]; }];
    }];
}

// Called on a background queue.
- (void)captured:(CGImageRef)img screen:(NSScreen *)screen error:(NSError *)err {
    CGImageRetain(img);
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_capturing = NO;
        if (img) {
            self->_overlay = [[Overlay alloc] initWithImage:img screen:screen result:NO];
            self->_overlay.delegate = self;
            [self->_overlay show];
            CGImageRelease(img);
        } else {
            [self alert:@"Couldn't take a screenshot" info:err.localizedDescription];
        }
    });
}

- (void)overlayDidClose:(Overlay *)overlay {
    _overlay = nil;
    [NSApp hide:nil];  // give focus back to the previous app
}

- (void)overlay:(Overlay *)overlay scrollCapture:(NSRect)area screen:(NSScreen *)screen {
    // Sending scroll events needs Accessibility permission. Only scroll capture needs it, so ask here.
    if (!AXIsProcessTrusted()) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Scroll capture needs Accessibility permission";
        a.informativeText = @"Screeen uses it only to scroll the page for you while it captures. "
                             "Turn on Screeen in System Settings › Privacy & Security › Accessibility, then try again.";
        [a addButtonWithTitle:@"Open System Settings"];
        [a addButtonWithTitle:@"Cancel"];
        [NSApp activate];
        if ([a runModal] == NSAlertFirstButtonReturn) {
            AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @NO});
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
                @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
        }
        [NSApp hide:nil];
        return;
    }
    _scroller = [[ScrollCapture alloc] initWithArea:area screen:screen done:^(CGImageRef img, NSString *err) {
        self->_scroller = nil;
        if (!img) { [self alert:@"Couldn't take a scroll capture" info:err]; return; }
        self->_overlay = [[Overlay alloc] initWithImage:img screen:screen result:YES];
        self->_overlay.delegate = self;
        [self->_overlay show];
    }];
    // Let the previous app take focus back before scrolling it.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self->_scroller start]; });
}

@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        App *delegate = [App new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
