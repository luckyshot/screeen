// Screeen: a tiny menu bar screenshot tool for macOS.
// Click the menu bar icon (or press ⇧⌘2), drag an area, then pixelate, draw, copy or save.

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
- (void)toolbarPicked:(NSButton *)button;
@end

typedef NS_ENUM(NSInteger, Action) { ActPixelate, ActPen, ActColor, ActWidth, ActCopy, ActSave };

@interface Toolbar : NSVisualEffectView
@property(weak) id<ToolbarDelegate> delegate;
- (void)refresh;
@end

@implementation Toolbar {
    NSArray<NSButton *> *_tools, *_colors, *_widths, *_actions;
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
               [self symbol:@"pencil.tip" tip:@"Draw (D)" kind:ActPen]];
    NSMutableArray *colors = [NSMutableArray array], *widths = [NSMutableArray array];
    for (NSUInteger i = 0; i < PenColors().count; i++)
        [colors addObject:[self dot:PenColors()[i] size:14 kind:ActColor tag:i]];
    for (NSInteger i = 0; i < 3; i++)
        [widths addObject:[self dot:NSColor.whiteColor size:kWidths[i] + 4 kind:ActWidth tag:i]];
    _colors = colors;
    _widths = widths;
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
    for (NSArray<NSButton *> *group in @[_tools, _colors, _widths, _actions]) {
        BOOL show = pen || (group != _colors && group != _widths);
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
    CGFloat _scale;           // image pixels per point
    CALayer *_imageLayer;
    Toolbar *_bar;
    NSRect _sel;              // selection, in view points
    BOOL _hasSel;
    enum { DragNone, DragSelect, DragEdit } _drag;
    NSPoint _start, _cur, _last;
    CGMutablePathRef _stroke; // pen stroke in progress, view points
}

- (instancetype)initWithImage:(CGImageRef)img screen:(NSScreen *)screen {
    NSRect f = screen.frame;
    self = [super initWithFrame:NSMakeRect(0, 0, f.size.width, f.size.height)];
    _canvas = [[Canvas alloc] initWithImage:img];
    _scale = CGImageGetWidth(img) / f.size.width;

    self.wantsLayer = YES;
    _imageLayer = [CALayer layer];
    _imageLayer.frame = self.bounds;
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
    return CGRectIntegral(CGRectMake(r.origin.x * _scale, r.origin.y * _scale, r.size.width * _scale, r.size.height * _scale));
}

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
            e.width = round(kBlock * _scale);
            if (r.size.width >= 2 && r.size.height >= 2) [_canvas add:e];
        } else {
            CGPathAddLineToPoint(_stroke, NULL, _cur.x, _cur.y);
            CGAffineTransform t = CGAffineTransformMakeScale(_scale, _scale);
            e.path = CGPathCreateCopyByTransformingPath(_stroke, &t);
            e.rect = [self pixels:_sel];
            e.color = PenColors()[_color];
            e.width = kWidths[_width] * _scale;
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
    else if (cmd && [k isEqualToString:@"a"]) [self select:self.bounds];
    else if (!_hasSel) return;
    else if (cmd && [k isEqualToString:@"c"]) [self copyImage];
    else if (cmd && [k isEqualToString:@"s"]) [self saveImage];
    else if (plain && (ev.keyCode == kVK_Return || ev.keyCode == kVK_ANSI_KeypadEnter)) [self copyImage];
    else if (plain && [k isEqualToString:@"p"]) self.tool = ToolPixelate;
    else if (plain && [k isEqualToString:@"d"]) self.tool = ToolPen;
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
    }
}

// Below the selection, else above it, else inside its bottom edge; always on screen.
- (void)placeToolbar {
    [_bar refresh];
    NSSize sz = _bar.frame.size;
    NSRect B = self.bounds;
    NSPoint o = NSMakePoint(NSMaxX(_sel) - sz.width, NSMinY(_sel) - sz.height - 8);
    if (o.y < NSMinY(B) + 4) o.y = NSMaxY(_sel) + 8;
    if (o.y + sz.height > NSMaxY(B) - 4) o.y = NSMinY(_sel) + 8;
    o.x = MAX(NSMinX(B) + 4, MIN(o.x, NSMaxX(B) - sz.width - 4));
    [_bar setFrameOrigin:o];
    _bar.hidden = NO;
}

#pragma mark Output

- (NSData *)png { return [_canvas pngOf:[self pixels:_sel] size:_sel.size]; }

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

- (void)alert:(NSString *)title info:(NSString *)info {
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    a.informativeText = info ?: @"";
    [NSApp activate];
    [a runModal];
}

- (void)capture {
    if (_overlay || _capturing) return;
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
            self->_overlay = [[Overlay alloc] initWithImage:img screen:screen];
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
