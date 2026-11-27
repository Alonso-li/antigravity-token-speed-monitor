#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <signal.h>
#include <unistd.h>

static const CGFloat kPadX = 2.0;
static const CGFloat kPadY = 2.0;

@interface HudCanvasView : NSView
@property (nonatomic, assign) BOOL isDark;
@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) BOOL isHovered;
@property (nonatomic, assign) NSInteger detailLevel; // 2 = pro (default), 1 = standard, 0 = minimal
@property (nonatomic, assign) BOOL dockedTabStyle;
@property (nonatomic, assign) BOOL cardSurface;
@property (nonatomic, assign) CGFloat fontScale;
@property (nonatomic, assign) double pulsePhase;

@property (nonatomic, copy) NSArray<NSNumber *> *sparkValues;
@property (nonatomic, copy) NSString *heroNumber;
@property (nonatomic, copy) NSString *heroUnit;
@property (nonatomic, copy) NSString *peakSubText;   // e.g. "峰405"
@property (nonatomic, copy) NSString *liveTimerText; // e.g. "4.8s"
@property (nonatomic, copy) NSString *stepActivityText; // e.g. "第3步 · run_command"

@property (nonatomic, copy) NSString *contextText;   // e.g. "389k (39%)"
@property (nonatomic, assign) NSInteger contextPct;  // 0..100
@property (nonatomic, copy) NSString *cacheText;     // e.g. "緩存 99%"
@property (nonatomic, assign) NSInteger cachePct;

@property (nonatomic, copy) NSString *outTokensText; // e.g. "24.6k"
@property (nonatomic, copy) NSString *turnMetaText;  // e.g. "7步 · 3m15s"
@property (nonatomic, copy) NSString *todayOutText;  // e.g. "今日 ↑312k"
@property (nonatomic, copy) NSString *modelBadge;    // e.g. "Carbon·H"
@property (nonatomic, assign) double latestTps;

@property (nonatomic, copy) void (^onDragDelta)(CGFloat dx, CGFloat dy, BOOL ended);
@property (nonatomic, copy) void (^onDoubleClick)(void);
@property (nonatomic, copy) NSMenu *(^menuProvider)(void);

- (CGFloat)barHeight;
- (CGFloat)preferredWindowHeight;
- (CGFloat)preferredWindowWidth;
@end

@implementation HudCanvasView {
  NSPoint _lastScreenPt;
  BOOL _dragging;
  NSTrackingArea *_trackingArea;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
  self = [super initWithFrame:frameRect];
  if (self) {
    _fontScale = 1.0;
    _detailLevel = 2;
    _cardSurface = YES;
    _dockedTabStyle = YES;
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
  }
  return self;
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  if (self.window && self.layer) {
    CGFloat sc = self.window.backingScaleFactor > 0 ? self.window.backingScaleFactor : 2.0;
    self.layer.contentsScale = sc;
  }
}

- (void)viewDidChangeBackingProperties {
  [super viewDidChangeBackingProperties];
  if (self.window && self.layer) {
    self.layer.contentsScale = self.window.backingScaleFactor;
    [self setNeedsDisplay:YES];
  }
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (CGFloat)scale { return (_fontScale > 0.5) ? _fontScale : 1.0; }
- (CGFloat)barHeight { return round(30.0 * [self scale]); }
- (CGFloat)preferredWindowHeight { return [self barHeight] + kPadY * 2.0; }

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_trackingArea) [self removeTrackingArea:_trackingArea];
  _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                               options:(NSTrackingMouseEnteredAndExited |
                                                        NSTrackingActiveAlways |
                                                        NSTrackingInVisibleRect)
                                                 owner:self
                                              userInfo:nil];
  [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent *)event {
  self.isHovered = YES;
  [[NSCursor openHandCursor] push];
  [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
  self.isHovered = NO;
  [NSCursor pop];
  [self setNeedsDisplay:YES];
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
  return self.menuProvider ? self.menuProvider() : nil;
}

- (void)mouseDown:(NSEvent *)event {
  if (event.clickCount >= 2) {
    if (self.onDoubleClick) self.onDoubleClick();
    return;
  }
  _lastScreenPt = [NSEvent mouseLocation];
  _dragging = NO;
  [[NSCursor closedHandCursor] set];
}

- (void)mouseDragged:(NSEvent *)event {
  NSPoint cur = [NSEvent mouseLocation];
  CGFloat dx = cur.x - _lastScreenPt.x;
  CGFloat dy = cur.y - _lastScreenPt.y;
  if (fabs(dx) > 0.4 || fabs(dy) > 0.4) {
    _dragging = YES;
    _lastScreenPt = cur;
    if (self.onDragDelta) self.onDragDelta(dx, dy, NO);
  }
}

- (void)mouseUp:(NSEvent *)event {
  if (self.isHovered) [[NSCursor openHandCursor] set];
  else [[NSCursor arrowCursor] set];
  if (_dragging) {
    _dragging = NO;
    if (self.onDragDelta) self.onDragDelta(0, 0, YES);
  }
}

// High-clarity native Antigravity Composer palette
- (NSColor *)fgHero {
  return self.isDark
      ? [NSColor colorWithSRGBRed:0.98 green:0.99 blue:1.00 alpha:1.0]
      : [NSColor colorWithSRGBRed:0.04 green:0.06 blue:0.10 alpha:1.0];
}

- (NSColor *)fgPrimaryMeta {
  return self.isDark
      ? [NSColor colorWithSRGBRed:0.86 green:0.89 blue:0.94 alpha:1.0]
      : [NSColor colorWithSRGBRed:0.13 green:0.17 blue:0.23 alpha:1.0];
}

- (NSColor *)fgSubtle {
  return self.isDark
      ? [NSColor colorWithSRGBRed:0.64 green:0.69 blue:0.76 alpha:1.0]
      : [NSColor colorWithSRGBRed:0.32 green:0.37 blue:0.45 alpha:1.0];
}

- (NSColor *)fgSeparator {
  return self.isDark
      ? [NSColor colorWithWhite:1.0 alpha:0.18]
      : [NSColor colorWithSRGBRed:0.08 green:0.12 blue:0.18 alpha:0.18];
}

- (NSColor *)accentGreen {
  return self.isDark
      ? [NSColor colorWithSRGBRed:0.22 green:0.86 blue:0.54 alpha:1.0]
      : [NSColor colorWithSRGBRed:0.04 green:0.56 blue:0.34 alpha:1.0];
}

- (NSColor *)accentAmber {
  return self.isDark
      ? [NSColor colorWithSRGBRed:0.98 green:0.75 blue:0.18 alpha:1.0]
      : [NSColor colorWithSRGBRed:0.84 green:0.48 blue:0.04 alpha:1.0];
}

- (NSColor *)accentDanger {
  return self.isDark
      ? [NSColor colorWithSRGBRed:0.97 green:0.44 blue:0.44 alpha:1.0]
      : [NSColor colorWithSRGBRed:0.84 green:0.20 blue:0.20 alpha:1.0];
}

- (NSColor *)contextColor {
  if (self.contextPct >= 80) return [self accentDanger];
  if (self.contextPct >= 55) return [self accentAmber];
  return [self accentGreen];
}

- (NSDictionary *)heroAttrs {
  return @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(13.5 * [self scale] * 2.0) * 0.5 weight:NSFontWeightBold],
    NSForegroundColorAttributeName : [self fgHero],
  };
}

- (NSDictionary *)timerAttrs {
  return @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(13.0 * [self scale] * 2.0) * 0.5 weight:NSFontWeightBold],
    NSForegroundColorAttributeName : [self accentGreen],
  };
}

- (NSDictionary *)unitAttrs {
  return @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(11.5 * [self scale] * 2.0) * 0.5 weight:NSFontWeightMedium],
    NSForegroundColorAttributeName : [self fgSubtle],
  };
}

- (NSDictionary *)metaAttrs {
  return @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(12.0 * [self scale] * 2.0) * 0.5 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : [self fgPrimaryMeta],
  };
}

- (NSDictionary *)cacheGoodAttrs {
  return @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(12.0 * [self scale] * 2.0) * 0.5 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : (self.cachePct >= 80 ? [self accentGreen] : [self fgPrimaryMeta]),
  };
}

- (NSDictionary *)modelAttrs {
  return @{
    NSFontAttributeName : [NSFont systemFontOfSize:round(11.5 * [self scale] * 2.0) * 0.5 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : [self fgPrimaryMeta],
  };
}

- (BOOL)showSparkline {
  return !self.isRunning && self.sparkValues.count >= 3;
}

- (NSBezierPath *)barShapeForRect:(NSRect)r topRadius:(CGFloat)tr bottomRadius:(CGFloat)br {
  if (fabs(tr - br) < 0.2) {
    return [NSBezierPath bezierPathWithRoundedRect:r xRadius:tr yRadius:tr];
  }
  CGFloat minX = NSMinX(r), maxX = NSMaxX(r);
  CGFloat minY = NSMinY(r), maxY = NSMaxY(r);
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint:NSMakePoint(minX + br, minY)];
  [p lineToPoint:NSMakePoint(maxX - br, minY)];
  if (br > 0) [p appendBezierPathWithArcWithCenter:NSMakePoint(maxX - br, minY + br) radius:br startAngle:270 endAngle:360 clockwise:NO];
  [p lineToPoint:NSMakePoint(maxX, maxY - tr)];
  [p appendBezierPathWithArcWithCenter:NSMakePoint(maxX - tr, maxY - tr) radius:tr startAngle:0 endAngle:90 clockwise:NO];
  [p lineToPoint:NSMakePoint(minX + tr, maxY)];
  [p appendBezierPathWithArcWithCenter:NSMakePoint(minX + tr, maxY - tr) radius:tr startAngle:90 endAngle:180 clockwise:NO];
  [p lineToPoint:NSMakePoint(minX, minY + br)];
  if (br > 0) [p appendBezierPathWithArcWithCenter:NSMakePoint(minX + br, minY + br) radius:br startAngle:180 endAngle:270 clockwise:NO];
  [p closePath];
  return p;
}

- (CGFloat)dividerAdvance {
  CGFloat s = [self scale];
  return round(8.0 * s) * 2.0 + 1.0;
}

- (CGFloat)drawDividerAtX:(CGFloat)x midY:(CGFloat)midY {
  CGFloat s = [self scale];
  CGFloat pad = round(8.0 * s);
  CGFloat h = round(13.0 * s);
  [[self fgSeparator] setFill];
  NSRectFillUsingOperation(NSMakeRect(round(x + pad), round(midY - h * 0.5), 1.0, h), NSCompositingOperationSourceOver);
  return pad * 2.0 + 1.0;
}

- (CGFloat)dotAdvance {
  return round(11.0 * [self scale]);
}

- (CGFloat)drawSepDotAtX:(CGFloat)x midY:(CGFloat)midY {
  CGFloat w = [self dotAdvance];
  [[self fgSeparator] setFill];
  [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + w * 0.5 - 1.3, midY - 1.3, 2.6, 2.6)] fill];
  return w;
}

- (void)drawUpArrowAtX:(CGFloat)x midY:(CGFloat)midY color:(NSColor *)color {
  CGFloat s = [self scale];
  NSBezierPath *p = [NSBezierPath bezierPath];
  p.lineWidth = 1.45 * s;
  p.lineCapStyle = NSLineCapStyleRound;
  p.lineJoinStyle = NSLineJoinStyleRound;
  CGFloat cx = x + 3.8 * s;
  CGFloat halfH = 4.0 * s;
  [p moveToPoint:NSMakePoint(cx, midY - halfH)];
  [p lineToPoint:NSMakePoint(cx, midY + halfH)];
  [p moveToPoint:NSMakePoint(cx - 2.8 * s, midY + halfH - 2.9 * s)];
  [p lineToPoint:NSMakePoint(cx, midY + halfH)];
  [p lineToPoint:NSMakePoint(cx + 2.8 * s, midY + halfH - 2.9 * s)];
  [color setStroke];
  [p stroke];
}

- (CGFloat)drawContextBarAtX:(CGFloat)x midY:(CGFloat)midY {
  CGFloat s = [self scale];
  CGFloat bw = round(30.0 * s);
  CGFloat bh = round(5.5 * s);
  NSRect track = NSMakeRect(round(x), round(midY - bh * 0.5), bw, bh);
  NSColor *trackCol = self.isDark
      ? [NSColor colorWithWhite:1.0 alpha:0.13]
      : [NSColor colorWithSRGBRed:0.08 green:0.12 blue:0.18 alpha:0.11];
  [trackCol setFill];
  [[NSBezierPath bezierPathWithRoundedRect:track xRadius:bh * 0.5 yRadius:bh * 0.5] fill];

  CGFloat frac = fmax(0.06, fmin(1.0, (CGFloat)self.contextPct / 100.0));
  NSRect fillRect = NSMakeRect(track.origin.x, track.origin.y, round(bw * frac), bh);
  [[self contextColor] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:bh * 0.5 yRadius:bh * 0.5] fill];
  return bw;
}

- (void)drawDragGripAtX:(CGFloat)x midY:(CGFloat)midY {
  NSColor *c = [[self fgSubtle] colorWithAlphaComponent:(self.isHovered ? 0.65 : 0.28)];
  [c setFill];
  for (int row = -1; row <= 1; row++) {
    for (int col = 0; col <= 1; col++) {
      NSRect d = NSMakeRect(x + col * 3.5, midY + row * 3.5 - 0.8, 1.6, 1.6);
      [[NSBezierPath bezierPathWithOvalInRect:d] fill];
    }
  }
}

- (CGFloat)drawText:(NSString *)str x:(CGFloat)x midY:(CGFloat)midY attrs:(NSDictionary *)attrs {
  if (!str.length) return 0;
  NSSize sz = [str sizeWithAttributes:attrs];
  CGFloat y = round(midY - sz.height * 0.5);
  [str drawAtPoint:NSMakePoint(round(x), y) withAttributes:attrs];
  return ceil(sz.width);
}

- (CGFloat)measureBarWidth {
  CGFloat s = [self scale];
  CGFloat w = round(11.0 * s); // left pad
  w += round(8.0 * s) + round(7.0 * s); // dot + gap

  if (self.isRunning) {
    NSString *curT = self.liveTimerText ?: @"0.0s";
    NSString *sampleTimer = (curT.length <= 4) ? @"9.9s" : ((curT.length == 5) ? @"99.9s" : @"99m59s");
    w += ceil([sampleTimer sizeWithAttributes:[self timerAttrs]].width) + [self dotAdvance];
    if (self.stepActivityText.length && self.detailLevel >= 1) {
      w += ceil([self.stepActivityText sizeWithAttributes:[self metaAttrs]].width) + [self dotAdvance];
    }
  }

  NSString *hn = self.heroNumber ?: @"—";
  w += ceil([hn sizeWithAttributes:[self heroAttrs]].width);
  if (self.heroUnit.length) {
    w += round(3.0 * s) + ceil([self.heroUnit sizeWithAttributes:[self unitAttrs]].width);
  }
  if (!self.isRunning && self.detailLevel >= 2 && self.peakSubText.length) {
    w += round(5.0 * s) + ceil([self.peakSubText sizeWithAttributes:[self unitAttrs]].width);
  }
  if ([self showSparkline]) {
    w += round(7.0 * s) + round(32.0 * s);
  }

  if (self.detailLevel >= 2) {
    // Module 2: Context Window Meter + Cache
    if (self.contextText.length) {
      w += [self dividerAdvance];
      w += ceil([@"上下文" sizeWithAttributes:[self unitAttrs]].width) + round(5.0 * s);
      w += round(30.0 * s) + round(5.0 * s);
      w += ceil([self.contextText sizeWithAttributes:[self metaAttrs]].width);
    }
    if (self.cacheText.length) {
      w += [self dotAdvance];
      w += ceil([self.cacheText sizeWithAttributes:[self cacheGoodAttrs]].width);
    }

    // Module 3: Turn Output + Steps/Dur + Today Total
    if (self.outTokensText.length || self.turnMetaText.length || self.todayOutText.length) {
      w += [self dividerAdvance];
      BOOL first = YES;
      if (self.outTokensText.length) {
        w += round(9.0 * s) + ceil([self.outTokensText sizeWithAttributes:[self metaAttrs]].width);
        first = NO;
      }
      if (self.turnMetaText.length) {
        if (!first) w += [self dotAdvance];
        w += ceil([self.turnMetaText sizeWithAttributes:[self unitAttrs]].width);
        first = NO;
      }
      if (self.todayOutText.length) {
        if (!first) w += [self dividerAdvance];
        w += ceil([self.todayOutText sizeWithAttributes:[self metaAttrs]].width);
      }
    }

    // Module 4: Model Pill Badge
    if (self.modelBadge.length) {
      w += [self dividerAdvance];
      w += ceil([self.modelBadge sizeWithAttributes:[self modelAttrs]].width) + round(12.0 * s);
    }
  } else if (self.detailLevel == 1) {
    // Standard mode
    BOOL hasMeta = (self.outTokensText.length > 0 || self.cacheText.length > 0 || self.turnMetaText.length > 0 || self.modelBadge.length > 0);
    if (hasMeta) w += [self dividerAdvance];
    BOOL first = YES;
    if (self.outTokensText.length) {
      w += round(9.0 * s) + ceil([self.outTokensText sizeWithAttributes:[self metaAttrs]].width);
      first = NO;
    }
    if (self.cacheText.length) {
      if (!first) w += [self dotAdvance];
      w += ceil([self.cacheText sizeWithAttributes:[self cacheGoodAttrs]].width);
      first = NO;
    }
    if (self.turnMetaText.length) {
      if (!first) w += [self dotAdvance];
      w += ceil([self.turnMetaText sizeWithAttributes:[self unitAttrs]].width);
      first = NO;
    }
    if (self.modelBadge.length) {
      if (!first) w += [self dotAdvance];
      w += ceil([self.modelBadge sizeWithAttributes:[self modelAttrs]].width);
    }
  }

  w += round(9.0 * s) + 7.0 + round(8.0 * s); // right drag grip + pad
  return ceil(w);
}

- (CGFloat)preferredWindowWidth {
  return [self measureBarWidth] + kPadX * 2.0;
}

- (void)drawRect:(NSRect)dirtyRect {
  if (self.window) {
    [[NSColor clearColor] setFill];
    NSRectFillUsingOperation(dirtyRect, NSCompositingOperationClear);
  }

  CGContextRef cg = [[NSGraphicsContext currentContext] CGContext];
  if (cg) {
    CGContextSetAllowsAntialiasing(cg, true);
    CGContextSetShouldAntialias(cg, true);
    CGContextSetAllowsFontSmoothing(cg, true);
    CGContextSetShouldSmoothFonts(cg, true);
  }

  CGFloat s = [self scale];
  CGFloat barH = [self barHeight];
  CGFloat topR = round(9.0 * s);
  CGFloat botR = self.dockedTabStyle ? round(4.0 * s) : topR;

  NSRect barRect = NSMakeRect(kPadX, kPadY, self.bounds.size.width - kPadX * 2.0, barH);
  NSBezierPath *barPath = [self barShapeForRect:barRect topRadius:topR bottomRadius:botR];

  if (self.cardSurface) {
    NSColor *bg = self.isDark
        ? [NSColor colorWithSRGBRed:0.110 green:0.124 blue:0.152 alpha:1.0]
        : [NSColor colorWithSRGBRed:1.000 green:1.000 blue:1.000 alpha:1.0];
    [bg setFill];
    [barPath fill];

    NSBezierPath *bp = [self barShapeForRect:NSInsetRect(barRect, 0.5, 0.5)
                                   topRadius:fmax(0, topR - 0.5)
                                bottomRadius:fmax(0, botR - 0.5)];
    bp.lineWidth = 1.0;
    NSColor *bc = nil;
    if (self.isRunning) {
      bc = [[self accentGreen] colorWithAlphaComponent:(self.isDark ? 0.55 : 0.45)];
    } else {
      bc = self.isDark
          ? [NSColor colorWithSRGBRed:0.24 green:0.27 blue:0.33 alpha:(self.isHovered ? 0.95 : 0.80)]
          : [NSColor colorWithSRGBRed:0.80 green:0.83 blue:0.87 alpha:(self.isHovered ? 1.00 : 0.90)];
    }
    [bc setStroke];
    [bp stroke];
  } else if (self.isHovered) {
    NSColor *hoverFill = self.isDark
        ? [NSColor colorWithWhite:1.0 alpha:0.08]
        : [NSColor colorWithWhite:0.0 alpha:0.06];
    [hoverFill setFill];
    [barPath fill];
  }

  CGFloat x = barRect.origin.x + round(11.0 * s);
  CGFloat midY = barRect.origin.y + barH * 0.5;

  // 1. Status Dot
  CGFloat dotD = round(7.5 * s);
  NSColor *dotCol = (self.isRunning || self.latestTps > 0) ? [self accentGreen] : [self fgSubtle];
  if (self.isRunning) {
    CGFloat pulse = 0.5 + 0.5 * sin(self.pulsePhase);
    CGFloat haloR = dotD * 0.5 + 1.5 + pulse * 2.4;
    [[dotCol colorWithAlphaComponent:(0.30 - pulse * 0.16)] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + dotD * 0.5 - haloR, midY - haloR, haloR * 2.0, haloR * 2.0)] fill];
  }
  [dotCol setFill];
  [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + 0.5, midY - dotD * 0.5, dotD, dotD)] fill];
  x += round(8.0 * s) + round(7.0 * s);

  // 2. Live Timer + Active Step/Tool
  if (self.isRunning) {
    NSString *curT = self.liveTimerText ?: @"0.0s";
    NSString *sampleTimer = (curT.length <= 4) ? @"9.9s" : ((curT.length == 5) ? @"99.9s" : @"99m59s");
    NSDictionary *ta = [self timerAttrs];
    CGFloat slotW = ceil([sampleTimer sizeWithAttributes:ta].width);
    [self drawText:curT x:x midY:midY attrs:ta];
    x += slotW;
    x += [self drawSepDotAtX:x midY:midY];

    if (self.stepActivityText.length && self.detailLevel >= 1) {
      x += [self drawText:self.stepActivityText x:x midY:midY attrs:[self metaAttrs]];
      x += [self drawSepDotAtX:x midY:midY];
    }
  }

  // 3. Hero Speed + Peak Sub + Sparkline
  NSString *hn = self.heroNumber ?: @"—";
  x += [self drawText:hn x:x midY:midY attrs:[self heroAttrs]];
  if (self.heroUnit.length) {
    x += round(3.0 * s);
    x += [self drawText:self.heroUnit x:x midY:midY attrs:[self unitAttrs]];
  }
  if (!self.isRunning && self.detailLevel >= 2 && self.peakSubText.length) {
    x += round(5.0 * s);
    x += [self drawText:self.peakSubText x:x midY:midY attrs:[self unitAttrs]];
  }
  if ([self showSparkline]) {
    x += round(7.0 * s);
    CGFloat sw = round(32.0 * s);
    CGFloat sh = round(11.0 * s);
    CGFloat sy = midY - sh * 0.5;
    double minV = 1e9, maxV = 0;
    for (NSNumber *n in self.sparkValues) {
      double v = n.doubleValue;
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    if (maxV - minV < 8.0) {
      minV = fmax(0, maxV - 10.0);
      maxV = minV + 14.0;
    }

    NSBezierPath *spark = [NSBezierPath bezierPath];
    NSBezierPath *area = [NSBezierPath bezierPath];
    NSUInteger cnt = self.sparkValues.count;
    NSPoint lastPt = NSZeroPoint;
    for (NSUInteger i = 0; i < cnt; i++) {
      double v = self.sparkValues[i].doubleValue;
      CGFloat px = x + (sw * (CGFloat)i / (CGFloat)(cnt - 1));
      CGFloat py = sy + 1.0 + ((v - minV) / (maxV - minV)) * (sh - 2.0);
      lastPt = NSMakePoint(px, py);
      if (i == 0) {
        [spark moveToPoint:lastPt];
        [area moveToPoint:NSMakePoint(px, sy)];
        [area lineToPoint:lastPt];
      } else {
        [spark lineToPoint:lastPt];
        [area lineToPoint:lastPt];
      }
    }
    [area lineToPoint:NSMakePoint(lastPt.x, sy)];
    [area closePath];

    [[[self accentGreen] colorWithAlphaComponent:(self.isDark ? 0.18 : 0.14)] setFill];
    [area fill];

    spark.lineWidth = 1.55 * s;
    spark.lineCapStyle = NSLineCapStyleRound;
    spark.lineJoinStyle = NSLineJoinStyleRound;
    [[self accentGreen] setStroke];
    [spark stroke];

    [[self accentGreen] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(lastPt.x - 1.7, lastPt.y - 1.7, 3.4, 3.4)] fill];
    x += sw;
  }

  // 4. Pro Full Telemetry Modules
  if (self.detailLevel >= 2) {
    // Context Window + Cache
    if (self.contextText.length) {
      x += [self drawDividerAtX:x midY:midY];
      x += [self drawText:@"上下文" x:x midY:midY attrs:[self unitAttrs]] + round(5.0 * s);
      x += [self drawContextBarAtX:x midY:midY] + round(5.0 * s);
      x += [self drawText:self.contextText x:x midY:midY attrs:[self metaAttrs]];
    }
    if (self.cacheText.length) {
      x += [self drawSepDotAtX:x midY:midY];
      x += [self drawText:self.cacheText x:x midY:midY attrs:[self cacheGoodAttrs]];
    }

    // Turn Output + Steps/Dur + Today Total
    if (self.outTokensText.length || self.turnMetaText.length || self.todayOutText.length) {
      x += [self drawDividerAtX:x midY:midY];
      BOOL first = YES;
      if (self.outTokensText.length) {
        [self drawUpArrowAtX:x midY:midY color:[self fgPrimaryMeta]];
        x += round(9.0 * s);
        x += [self drawText:self.outTokensText x:x midY:midY attrs:[self metaAttrs]];
        first = NO;
      }
      if (self.turnMetaText.length) {
        if (!first) x += [self drawSepDotAtX:x midY:midY];
        x += [self drawText:self.turnMetaText x:x midY:midY attrs:[self unitAttrs]];
        first = NO;
      }
      if (self.todayOutText.length) {
        if (!first) x += [self drawDividerAtX:x midY:midY];
        x += [self drawText:self.todayOutText x:x midY:midY attrs:[self metaAttrs]];
      }
    }

    // Model Tag Pill
    if (self.modelBadge.length) {
      x += [self drawDividerAtX:x midY:midY];
      NSDictionary *ma = [self modelAttrs];
      NSSize ms = [self.modelBadge sizeWithAttributes:ma];
      CGFloat bw = ceil(ms.width) + round(12.0 * s);
      CGFloat bh = round(19.0 * s);
      NSRect br = NSMakeRect(x, round(midY - bh * 0.5), bw, bh);
      NSColor *bbg = self.isDark
          ? [NSColor colorWithWhite:1.0 alpha:0.08]
          : [NSColor colorWithSRGBRed:0.06 green:0.10 blue:0.18 alpha:0.055];
      [bbg setFill];
      [[NSBezierPath bezierPathWithRoundedRect:br xRadius:round(5.0 * s) yRadius:round(5.0 * s)] fill];
      [self drawText:self.modelBadge x:(x + round(6.0 * s)) midY:midY attrs:ma];
    }
  } else if (self.detailLevel == 1) {
    BOOL hasMeta = (self.outTokensText.length > 0 || self.cacheText.length > 0 || self.turnMetaText.length > 0 || self.modelBadge.length > 0);
    if (hasMeta) x += [self drawDividerAtX:x midY:midY];
    BOOL first = YES;
    if (self.outTokensText.length) {
      [self drawUpArrowAtX:x midY:midY color:[self fgPrimaryMeta]];
      x += round(9.0 * s);
      x += [self drawText:self.outTokensText x:x midY:midY attrs:[self metaAttrs]];
      first = NO;
    }
    if (self.cacheText.length) {
      if (!first) x += [self drawSepDotAtX:x midY:midY];
      x += [self drawText:self.cacheText x:x midY:midY attrs:[self cacheGoodAttrs]];
      first = NO;
    }
    if (self.turnMetaText.length) {
      if (!first) x += [self drawSepDotAtX:x midY:midY];
      x += [self drawText:self.turnMetaText x:x midY:midY attrs:[self unitAttrs]];
      first = NO;
    }
    if (self.modelBadge.length) {
      if (!first) x += [self drawSepDotAtX:x midY:midY];
      x += [self drawText:self.modelBadge x:x midY:midY attrs:[self modelAttrs]];
    }
  }

  // Right Drag Grip
  [self drawDragGripAtX:(NSMaxX(barRect) - round(8.0 * s) - 5.5) midY:midY];
}
@end

@interface HudController : NSObject <NSApplicationDelegate>
@property (nonatomic, assign) int port;
@property (nonatomic, assign) pid_t parentPid;
@property (nonatomic, copy) NSString *configPath;
@end

@implementation HudController {
  NSPanel *_panel;
  HudCanvasView *_canvas;

  CGFloat _offsetX;
  CGFloat _offsetY;
  NSInteger _lastResetSeq;
  BOOL _hudEnabled;
  NSString *_themeMode;
  NSString *_hostTheme;
  NSString *_hudStyle; // pro | standard | minimal
  NSString *_surfaceStyle;
  NSString *_sizeMode;
  NSString *_anchorPreset;
  BOOL _isDragging;

  // Metrics state
  BOOL _isRunning;
  BOOL _waitingFirstStep;
  double _startedAtMs;
  double _serverOffsetMs;
  NSString *_shortModel;
  NSString *_lastToolName;
  double _latestTps;
  double _turnAvgTps;
  double _prevTurnTps;
  NSInteger _turnSteps;
  NSInteger _displaySteps;
  double _turnOutTokens;
  NSInteger _turnCachePct;
  double _turnDurationMs;
  double _contextTokens;
  NSInteger _contextPct;
  double _sessionAvgTps;
  double _sessionPeakTps;
  double _todayOutTokens;
  NSArray<NSNumber *> *_recentTps;
  BOOL _hasData;

  BOOL _appVisible;
  BOOL _fetchInFlight;
  NSURLSession *_session;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
  _hudEnabled = YES;
  _themeMode = @"auto";
  _hostTheme = @"";
  _hudStyle = @"pro";
  _surfaceStyle = @"card";
  _sizeMode = @"medium";
  _anchorPreset = @"above_input";
  _lastResetSeq = -1;
  [self loadLocalConfig];

  NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
  cfg.timeoutIntervalForRequest = 1.5;
  cfg.timeoutIntervalForResource = 2.0;
  _session = [NSURLSession sessionWithConfiguration:cfg];

  [self setupWindow];

  [NSTimer scheduledTimerWithTimeInterval:0.20 target:self selector:@selector(onWindowTick) userInfo:nil repeats:YES];
  [NSTimer scheduledTimerWithTimeInterval:0.35 target:self selector:@selector(onPollTick) userInfo:nil repeats:YES];
  [NSTimer scheduledTimerWithTimeInterval:0.07 target:self selector:@selector(onAnimTick) userInfo:nil repeats:YES];

  [self onWindowTick];
  [self onPollTick];
}

- (void)loadLocalConfig {
  if (!self.configPath.length) return;
  NSData *data = [NSData dataWithContentsOfFile:self.configPath];
  if (!data) return;
  NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  if (![json isKindOfClass:[NSDictionary class]]) return;
  if (json[@"offsetX"]) _offsetX = [json[@"offsetX"] doubleValue];
  if (json[@"offsetY"]) _offsetY = [json[@"offsetY"] doubleValue];
  if (json[@"hudEnabled"] != nil) _hudEnabled = [json[@"hudEnabled"] boolValue];
  if ([json[@"themeMode"] isKindOfClass:[NSString class]]) _themeMode = json[@"themeMode"];
  if ([json[@"hostTheme"] isKindOfClass:[NSString class]]) _hostTheme = json[@"hostTheme"];
  if ([json[@"hudStyle"] isKindOfClass:[NSString class]]) _hudStyle = json[@"hudStyle"];
  if ([json[@"surfaceStyle"] isKindOfClass:[NSString class]]) _surfaceStyle = json[@"surfaceStyle"];
  if ([json[@"sizeMode"] isKindOfClass:[NSString class]]) _sizeMode = json[@"sizeMode"];
  if ([json[@"anchorPreset"] isKindOfClass:[NSString class]]) _anchorPreset = json[@"anchorPreset"];
  if (json[@"resetSeq"] != nil) _lastResetSeq = [json[@"resetSeq"] integerValue];
}

- (void)saveConfigPatch:(NSDictionary *)patch {
  if (!self.configPath.length) return;
  NSMutableDictionary *dict = [NSMutableDictionary dictionary];
  NSData *existing = [NSData dataWithContentsOfFile:self.configPath];
  if (existing) {
    NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:existing options:0 error:nil];
    if ([parsed isKindOfClass:[NSDictionary class]]) [dict addEntriesFromDictionary:parsed];
  }
  [dict addEntriesFromDictionary:patch];
  NSData *out = [NSJSONSerialization dataWithJSONObject:dict options:NSJSONWritingPrettyPrinted error:nil];
  if (out) [out writeToFile:self.configPath atomically:YES];
}

- (BOOL)effectiveDark {
  if ([_themeMode isEqualToString:@"dark"]) return YES;
  if ([_themeMode isEqualToString:@"light"]) return NO;
  if ([_hostTheme isEqualToString:@"dark"]) return YES;
  if ([_hostTheme isEqualToString:@"light"]) return NO;
  NSAppearanceName match = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[
    NSAppearanceNameAqua, NSAppearanceNameDarkAqua
  ]];
  return [match isEqualToString:NSAppearanceNameDarkAqua];
}

- (CGFloat)scaleForSizeMode {
  if ([_sizeMode isEqualToString:@"large"]) return 1.14;
  if ([_sizeMode isEqualToString:@"small"]) return 0.88;
  return 1.0;
}

- (NSInteger)detailLevelForStyle {
  if ([_hudStyle isEqualToString:@"minimal"]) return 0;
  if ([_hudStyle isEqualToString:@"standard"]) return 1;
  return 2; // pro
}

- (NSMenu *)buildContextMenu {
  NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Token Speed"];

  NSMenuItem *sPro = [[NSMenuItem alloc] initWithTitle:@"資訊：全量專業版（速度+峰值+上下文進度條+緩存+今日+模型）" action:@selector(setStylePro) keyEquivalent:@""];
  sPro.target = self;
  sPro.state = ([self detailLevelForStyle] == 2) ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:sPro];

  NSMenuItem *sStd = [[NSMenuItem alloc] initWithTitle:@"資訊：標準精簡版（速度+曲線+本輪用量+模型）" action:@selector(setStyleStandard) keyEquivalent:@""];
  sStd.target = self;
  sStd.state = ([self detailLevelForStyle] == 1) ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:sStd];

  NSMenuItem *sMin = [[NSMenuItem alloc] initWithTitle:@"資訊：極簡版（僅 tok/s + 曲線）" action:@selector(setStyleMinimal) keyEquivalent:@""];
  sMin.target = self;
  sMin.state = ([self detailLevelForStyle] == 0) ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:sMin];

  [menu addItem:[NSMenuItem separatorItem]];

  NSMenuItem *szLarge = [[NSMenuItem alloc] initWithTitle:@"字號：醒目大號 (15.5pt)" action:@selector(setSizeLarge) keyEquivalent:@""];
  szLarge.target = self;
  szLarge.state = [_sizeMode isEqualToString:@"large"] ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:szLarge];

  NSMenuItem *szMed = [[NSMenuItem alloc] initWithTitle:@"字號：清晰標準 (13.5pt)" action:@selector(setSizeMedium) keyEquivalent:@""];
  szMed.target = self;
  szMed.state = [_sizeMode isEqualToString:@"medium"] ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:szMed];

  NSMenuItem *szSmall = [[NSMenuItem alloc] initWithTitle:@"字號：緊湊小號 (12pt)" action:@selector(setSizeSmall) keyEquivalent:@""];
  szSmall.target = self;
  szSmall.state = [_sizeMode isEqualToString:@"small"] ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:szSmall];

  [menu addItem:[NSMenuItem separatorItem]];

  NSMenuItem *pAbove = [[NSMenuItem alloc] initWithTitle:@"位置：貼齊輸入框上沿（可拖拽微調）" action:@selector(setAnchorAboveInput) keyEquivalent:@""];
  pAbove.target = self;
  pAbove.state = ([_anchorPreset isEqualToString:@"above_input"] && fabs(_offsetX) < 2 && fabs(_offsetY) < 2) ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:pAbove];

  NSMenuItem *pCenter = [[NSMenuItem alloc] initWithTitle:@"位置：貼齊輸入框下沿（視窗底邊）" action:@selector(setAnchorCenter) keyEquivalent:@""];
  pCenter.target = self;
  pCenter.state = ([_anchorPreset isEqualToString:@"center"] && fabs(_offsetX) < 2 && fabs(_offsetY) < 2) ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:pCenter];

  NSMenuItem *pRight = [[NSMenuItem alloc] initWithTitle:@"位置：右下角" action:@selector(setAnchorRight) keyEquivalent:@""];
  pRight.target = self;
  pRight.state = ([_anchorPreset isEqualToString:@"right"] && fabs(_offsetX) < 2 && fabs(_offsetY) < 2) ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:pRight];

  [menu addItem:[NSMenuItem separatorItem]];

  NSMenuItem *bgCard = [[NSMenuItem alloc] initWithTitle:@"外觀：輸入框同款頂部標籤條" action:@selector(setSurfaceCard) keyEquivalent:@""];
  bgCard.target = self;
  bgCard.state = [_surfaceStyle isEqualToString:@"card"] ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:bgCard];

  NSMenuItem *bgSeamless = [[NSMenuItem alloc] initWithTitle:@"外觀：無邊框透明融入" action:@selector(setSurfaceSeamless) keyEquivalent:@""];
  bgSeamless.target = self;
  bgSeamless.state = [_surfaceStyle isEqualToString:@"seamless"] ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:bgSeamless];

  [menu addItem:[NSMenuItem separatorItem]];

  NSMenuItem *hideItem = [[NSMenuItem alloc] initWithTitle:@"隱藏速度條" action:@selector(hideHudAction) keyEquivalent:@""];
  hideItem.target = self;
  [menu addItem:hideItem];

  return menu;
}

- (void)setStylePro { _hudStyle = @"pro"; [self saveConfigPatch:@{@"hudStyle": @"pro"}]; [self refreshCanvas]; }
- (void)setStyleStandard { _hudStyle = @"standard"; [self saveConfigPatch:@{@"hudStyle": @"standard"}]; [self refreshCanvas]; }
- (void)setStyleMinimal { _hudStyle = @"minimal"; [self saveConfigPatch:@{@"hudStyle": @"minimal"}]; [self refreshCanvas]; }

- (void)setSizeLarge { _sizeMode = @"large"; [self saveConfigPatch:@{@"sizeMode": @"large"}]; [self refreshCanvas]; }
- (void)setSizeMedium { _sizeMode = @"medium"; [self saveConfigPatch:@{@"sizeMode": @"medium"}]; [self refreshCanvas]; }
- (void)setSizeSmall { _sizeMode = @"small"; [self saveConfigPatch:@{@"sizeMode": @"small"}]; [self refreshCanvas]; }

- (void)setAnchorAboveInput { _anchorPreset = @"above_input"; _offsetX = 0; _offsetY = 0; [self saveConfigPatch:@{@"anchorPreset": @"above_input", @"offsetX": @0, @"offsetY": @0}]; [self repositionToAntigravityWindow]; }
- (void)setAnchorCenter { _anchorPreset = @"center"; _offsetX = 0; _offsetY = 0; [self saveConfigPatch:@{@"anchorPreset": @"center", @"offsetX": @0, @"offsetY": @0}]; [self repositionToAntigravityWindow]; }
- (void)setAnchorRight { _anchorPreset = @"right"; _offsetX = 0; _offsetY = 0; [self saveConfigPatch:@{@"anchorPreset": @"right", @"offsetX": @0, @"offsetY": @0}]; [self repositionToAntigravityWindow]; }

- (void)setSurfaceCard { _surfaceStyle = @"card"; [self saveConfigPatch:@{@"surfaceStyle": @"card"}]; [self refreshCanvas]; }
- (void)setSurfaceSeamless { _surfaceStyle = @"seamless"; [self saveConfigPatch:@{@"surfaceStyle": @"seamless"}]; [self refreshCanvas]; }

- (void)resetPositionAction {
  _offsetX = 0;
  _offsetY = 0;
  [self saveConfigPatch:@{@"offsetX": @0, @"offsetY": @0}];
  [self repositionToAntigravityWindow];
}

- (void)hideHudAction {
  _hudEnabled = NO;
  [self saveConfigPatch:@{@"hudEnabled": @NO}];
  [self repositionToAntigravityWindow];
}

- (void)setupWindow {
  NSRect initFrame = NSMakeRect(200, 108, 680, 34);
  _panel = [[NSPanel alloc] initWithContentRect:initFrame
                                      styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                        backing:NSBackingStoreBuffered
                                          defer:NO];
  _panel.level = NSFloatingWindowLevel;
  _panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                               NSWindowCollectionBehaviorFullScreenAuxiliary |
                               NSWindowCollectionBehaviorStationary |
                               NSWindowCollectionBehaviorIgnoresCycle);
  _panel.opaque = NO;
  _panel.backgroundColor = [NSColor clearColor];
  _panel.hasShadow = NO;
  _panel.hidesOnDeactivate = NO;
  _panel.becomesKeyOnlyIfNeeded = YES;
  _panel.releasedWhenClosed = NO;

  _canvas = [[HudCanvasView alloc] initWithFrame:initFrame];
  _canvas.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  _canvas.toolTip = @"拖拽可貼齊輸入框上沿 · 雙擊復位 · 右鍵切換全量/標準/極簡與字號";

  __weak typeof(self) weakSelf = self;
  _canvas.onDragDelta = ^(CGFloat dx, CGFloat dy, BOOL ended) {
    __strong typeof(weakSelf) s = weakSelf;
    if (!s) return;
    if (ended) {
      s->_isDragging = NO;
      [s saveConfigPatch:@{@"offsetX": @(round(s->_offsetX)), @"offsetY": @(round(s->_offsetY))}];
    } else {
      s->_isDragging = YES;
      s->_offsetX += dx;
      s->_offsetY += dy;
      NSRect f = s->_panel.frame;
      f.origin.x += dx;
      f.origin.y += dy;
      [s->_panel setFrameOrigin:f.origin];
    }
  };
  _canvas.onDoubleClick = ^{ [weakSelf resetPositionAction]; };
  _canvas.menuProvider = ^NSMenu * { return [weakSelf buildContextMenu]; };

  _panel.contentView = _canvas;
  [self refreshCanvas];
}

- (BOOL)findActiveAntigravityBounds:(NSRect *)outCocoaRect {
  NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
  if (!front) return NO;

  NSString *bundle = (front.bundleIdentifier ?: @"").lowercaseString;
  NSString *name = (front.localizedName ?: @"").lowercaseString;
  NSString *path = (front.bundleURL.path ?: @"").lowercaseString;

  BOOL isAgy = ([bundle containsString:@"antigravity"] ||
                [name containsString:@"antigravity"] ||
                [path containsString:@"antigravity.app"]);
  if (!isAgy) return NO;

  pid_t agyPid = front.processIdentifier;
  CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
  if (!list) return NO;

  BOOL found = NO;
  CGRect bestCg = CGRectZero;

  // CGWindowListCopyWindowInfo is ordered front-to-back (Z-order):
  // pick the FIRST normal main Antigravity window so multi-window switching tracks the focused window!
  for (NSDictionary *w in (__bridge NSArray *)list) {
    pid_t pid = [w[(id)kCGWindowOwnerPID] intValue];
    int layer = [w[(id)kCGWindowLayer] intValue];
    if (pid != agyPid || layer != 0) continue;

    CGRect bounds = CGRectZero;
    if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &bounds)) continue;
    if (bounds.size.width < 460 || bounds.size.height < 300) continue;
    bestCg = bounds;
    found = YES;
    break;
  }
  CFRelease(list);

  if (!found) return NO;

  NSScreen *primary = NSScreen.screens.firstObject;
  CGFloat primaryH = primary ? primary.frame.size.height : 1080.0;
  CGFloat cocoaY = primaryH - (bestCg.origin.y + bestCg.size.height);
  *outCocoaRect = NSMakeRect(bestCg.origin.x, cocoaY, bestCg.size.width, bestCg.size.height);
  return YES;
}

- (void)repositionToAntigravityWindow {
  if (!_hudEnabled) {
    if (_appVisible) {
      [_panel orderOut:nil];
      _appVisible = NO;
    }
    return;
  }

  NSRect winRect = NSZeroRect;
  if (![self findActiveAntigravityBounds:&winRect]) {
    if (_appVisible) {
      [_panel orderOut:nil];
      _appVisible = NO;
    }
    return;
  }

  if (!_isDragging) {
    NSSize panelSize = _panel.frame.size;
    CGFloat sidebarOffset = (winRect.size.width >= 1100.0) ? 125.0 : 0.0;
    CGFloat defaultX = winRect.origin.x + winRect.size.width * 0.5 + sidebarOffset - panelSize.width * 0.5;
    CGFloat defaultY = winRect.origin.y + 108.0;

    if ([_anchorPreset isEqualToString:@"center"]) {
      defaultY = winRect.origin.y + 3.0;
    } else if ([_anchorPreset isEqualToString:@"right"]) {
      defaultX = winRect.origin.x + winRect.size.width - panelSize.width - 14.0;
      defaultY = winRect.origin.y + 8.0;
    }

    CGFloat targetX = round(defaultX + _offsetX);
    CGFloat targetY = round(defaultY + _offsetY);

    CGFloat minX = winRect.origin.x + 4.0;
    CGFloat maxX = winRect.origin.x + winRect.size.width - panelSize.width - 4.0;
    CGFloat minY = winRect.origin.y + 0.0;
    CGFloat maxY = winRect.origin.y + winRect.size.height - panelSize.height - 4.0;
    if (maxX >= minX) targetX = fmax(minX, fmin(maxX, targetX));
    if (maxY >= minY) targetY = fmax(minY, fmin(maxY, targetY));

    NSPoint cur = _panel.frame.origin;
    if (fabs(cur.x - targetX) >= 1.0 || fabs(cur.y - targetY) >= 1.0) {
      [_panel setFrameOrigin:NSMakePoint(targetX, targetY)];
    }
  }

  if (!_appVisible) {
    [_panel orderFrontRegardless];
    _appVisible = YES;
  }
}

- (void)onWindowTick {
  if (self.parentPid > 1 && (kill(self.parentPid, 0) != 0 || getppid() == 1)) {
    [NSApp terminate:nil];
    return;
  }
  [self repositionToAntigravityWindow];
}

- (NSString *)fmtTokens:(double)n {
  if (n >= 1000000.0) return [NSString stringWithFormat:@"%.2fM", n / 1000000.0];
  if (n >= 10000.0) return [NSString stringWithFormat:@"%.1fk", n / 1000000.0 * 1000.0];
  if (n >= 1000.0) return [NSString stringWithFormat:@"%.2fk", n / 1000.0];
  return [NSString stringWithFormat:@"%.0f", n];
}

- (NSString *)fmtSpeed:(double)tps {
  if (tps <= 0.05) return @"—";
  if (tps >= 100.0) return [NSString stringWithFormat:@"%.0f", tps];
  return [NSString stringWithFormat:@"%.1f", tps];
}

- (NSString *)fmtDurMs:(double)ms {
  if (ms <= 0) return @"0.0s";
  double s = ms / 1000.0;
  if (s < 60.0) return [NSString stringWithFormat:@"%.1fs", s];
  int m = (int)(s / 60.0);
  int rem = (int)s % 60;
  return [NSString stringWithFormat:@"%dm%02ds", m, rem];
}

- (void)refreshCanvas {
  _canvas.isDark = [self effectiveDark];
  _canvas.fontScale = [self scaleForSizeMode];
  _canvas.detailLevel = [self detailLevelForStyle];
  _canvas.cardSurface = ![_surfaceStyle isEqualToString:@"seamless"];
  _canvas.dockedTabStyle = [_anchorPreset isEqualToString:@"above_input"];
  _canvas.isRunning = (_isRunning && _startedAtMs > 0);
  _canvas.sparkValues = _recentTps ?: @[];
  _canvas.modelBadge = _shortModel.length ? _shortModel : @"Gemini";

  // Context & Cache
  _canvas.contextPct = _contextPct;
  if (_contextTokens > 0) {
    _canvas.contextText = [NSString stringWithFormat:@"%@ (%ld%%)", [self fmtTokens:_contextTokens], (long)_contextPct];
  } else {
    _canvas.contextText = @"";
  }
  _canvas.cachePct = _turnCachePct;
  _canvas.cacheText = _turnCachePct > 0 ? [NSString stringWithFormat:@"緩存 %ld%%", (long)_turnCachePct] : @"";
  _canvas.todayOutText = _todayOutTokens > 0 ? [NSString stringWithFormat:@"今日 ↑%@", [self fmtTokens:_todayOutTokens]] : @"";

  if (_canvas.isRunning) {
    double nowMs = [[NSDate date] timeIntervalSince1970] * 1000.0 + _serverOffsetMs;
    double elapsedSec = fmax(0.0, (nowMs - _startedAtMs) / 1000.0);
    _canvas.liveTimerText = (elapsedSec < 60.0)
        ? [NSString stringWithFormat:@"%.1fs", elapsedSec]
        : [self fmtDurMs:elapsedSec * 1000.0];
    _canvas.peakSubText = @"";

    if (_waitingFirstStep || _turnSteps == 0) {
      double refTps = _prevTurnTps > 0 ? _prevTurnTps : _sessionAvgTps;
      _canvas.latestTps = refTps;
      _canvas.stepActivityText = _lastToolName.length ? _lastToolName : @"思考中";
      _canvas.heroNumber = refTps > 0 ? [self fmtSpeed:refTps] : @"—";
      _canvas.heroUnit = @"tok/s";
      _canvas.outTokensText = @"";
      _canvas.turnMetaText = @"";
    } else {
      double liveTps = _turnAvgTps > 0 ? _turnAvgTps : _latestTps;
      _canvas.latestTps = liveTps;
      if (_lastToolName.length) {
        _canvas.stepActivityText = [NSString stringWithFormat:@"第%ld步 · %@", (long)(_turnSteps + 1), _lastToolName];
      } else {
        _canvas.stepActivityText = [NSString stringWithFormat:@"第%ld步", (long)(_turnSteps + 1)];
      }
      _canvas.heroNumber = [self fmtSpeed:liveTps];
      _canvas.heroUnit = @"tok/s";
      _canvas.outTokensText = _turnOutTokens > 0 ? [self fmtTokens:_turnOutTokens] : @"";
      _canvas.turnMetaText = @"";
    }
  } else {
    _canvas.liveTimerText = @"";
    _canvas.stepActivityText = @"";
    double showTps = (_displaySteps > 1 && _turnAvgTps > 0) ? _turnAvgTps : (_latestTps > 0 ? _latestTps : _sessionAvgTps);
    _canvas.latestTps = showTps;
    if (!_hasData || showTps <= 0) {
      _canvas.heroNumber = @"—";
      _canvas.heroUnit = @"tok/s";
      _canvas.peakSubText = @"";
      _canvas.outTokensText = @"";
      _canvas.turnMetaText = @"";
    } else {
      _canvas.heroNumber = [self fmtSpeed:showTps];
      _canvas.heroUnit = @"tok/s";
      _canvas.peakSubText = (_sessionPeakTps > 0) ? [NSString stringWithFormat:@"(峰%@)", [self fmtSpeed:_sessionPeakTps]] : @"";
      _canvas.outTokensText = _turnOutTokens > 0 ? [self fmtTokens:_turnOutTokens] : @"";
      if (_displaySteps > 1 && _turnDurationMs > 0) {
        _canvas.turnMetaText = [NSString stringWithFormat:@"%ld步 · %@", (long)_displaySteps, [self fmtDurMs:_turnDurationMs]];
      } else if (_turnDurationMs > 0) {
        _canvas.turnMetaText = [self fmtDurMs:_turnDurationMs];
      } else {
        _canvas.turnMetaText = @"";
      }
    }
  }

  CGFloat desiredW = [_canvas preferredWindowWidth];
  CGFloat desiredH = [_canvas preferredWindowHeight];
  NSRect cur = _panel.frame;
  if (fabs(cur.size.width - desiredW) >= 1.5 || fabs(cur.size.height - desiredH) >= 1.0) {
    CGFloat centerX = cur.origin.x + cur.size.width * 0.5;
    cur.size.width = desiredW;
    cur.size.height = desiredH;
    cur.origin.x = round(centerX - desiredW * 0.5);
    [_panel setFrame:cur display:YES];
    [self repositionToAntigravityWindow];
  }
  [_canvas setNeedsDisplay:YES];
}

- (void)onAnimTick {
  if (_appVisible && _isRunning && _startedAtMs > 0) {
    _canvas.pulsePhase += 0.22;
    [self refreshCanvas];
  }
}

- (void)onPollTick {
  if (_fetchInFlight || self.port <= 0) return;
  static int idleSkip = 0;
  if (!_appVisible && _hudEnabled) {
    idleSkip = (idleSkip + 1) % 4;
    if (idleSkip != 0) return;
  }

  _fetchInFlight = YES;
  NSString *urlStr = [NSString stringWithFormat:@"http://127.0.0.1:%d/api/hud-data", self.port];
  NSURL *url = [NSURL URLWithString:urlStr];
  __weak typeof(self) weakSelf = self;

  NSURLSessionDataTask *task = [_session dataTaskWithURL:url
                                       completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
    dispatch_async(dispatch_get_main_queue(), ^{
      __strong typeof(weakSelf) s = weakSelf;
      if (!s) return;
      s->_fetchInFlight = NO;
      if (err || !data) return;

      NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
      if (![json isKindOfClass:[NSDictionary class]]) return;

      if (json[@"hudEnabled"] != nil) s->_hudEnabled = [json[@"hudEnabled"] boolValue];
      if ([json[@"themeMode"] isKindOfClass:[NSString class]]) s->_themeMode = json[@"themeMode"];
      if ([json[@"hostTheme"] isKindOfClass:[NSString class]]) s->_hostTheme = json[@"hostTheme"];
      if ([json[@"hudStyle"] isKindOfClass:[NSString class]]) s->_hudStyle = json[@"hudStyle"];
      if ([json[@"surfaceStyle"] isKindOfClass:[NSString class]]) s->_surfaceStyle = json[@"surfaceStyle"];
      if ([json[@"sizeMode"] isKindOfClass:[NSString class]]) s->_sizeMode = json[@"sizeMode"];
      if ([json[@"anchorPreset"] isKindOfClass:[NSString class]]) s->_anchorPreset = json[@"anchorPreset"];

      if (json[@"resetSeq"] != nil) {
        NSInteger seq = [json[@"resetSeq"] integerValue];
        if (s->_lastResetSeq >= 0 && seq != s->_lastResetSeq) {
          s->_offsetX = 0;
          s->_offsetY = 0;
        }
        s->_lastResetSeq = seq;
      }

      if (json[@"serverNow"]) {
        double srv = [json[@"serverNow"] doubleValue];
        double loc = [[NSDate date] timeIntervalSince1970] * 1000.0;
        s->_serverOffsetMs = srv - loc;
      }

      NSString *status = json[@"status"] ?: @"idle";
      s->_isRunning = [status isEqualToString:@"running"];
      s->_waitingFirstStep = [json[@"waitingFirstStep"] boolValue];
      s->_startedAtMs = [json[@"startedAt"] isKindOfClass:[NSNumber class]] ? [json[@"startedAt"] doubleValue] : 0;
      s->_shortModel = [json[@"shortModel"] isKindOfClass:[NSString class]] ? json[@"shortModel"] : @"Gemini";
      s->_lastToolName = [json[@"lastToolName"] isKindOfClass:[NSString class]] ? json[@"lastToolName"] : @"";
      s->_latestTps = [json[@"latestTps"] isKindOfClass:[NSNumber class]] ? [json[@"latestTps"] doubleValue] : 0;
      s->_turnAvgTps = [json[@"turnAvgTps"] isKindOfClass:[NSNumber class]] ? [json[@"turnAvgTps"] doubleValue] : 0;
      s->_prevTurnTps = [json[@"prevTurnTps"] isKindOfClass:[NSNumber class]] ? [json[@"prevTurnTps"] doubleValue] : 0;
      s->_turnSteps = [json[@"turnStepCount"] isKindOfClass:[NSNumber class]] ? [json[@"turnStepCount"] integerValue] : 0;
      s->_displaySteps = [json[@"displayStepCount"] isKindOfClass:[NSNumber class]] ? [json[@"displayStepCount"] integerValue] : 0;
      s->_turnOutTokens = [json[@"turnOutputTokens"] isKindOfClass:[NSNumber class]] ? [json[@"turnOutputTokens"] doubleValue] : 0;
      s->_turnCachePct = [json[@"turnCachePct"] isKindOfClass:[NSNumber class]] ? [json[@"turnCachePct"] integerValue] : 0;
      s->_turnDurationMs = [json[@"turnDurationMs"] isKindOfClass:[NSNumber class]] ? [json[@"turnDurationMs"] doubleValue] : 0;
      s->_contextTokens = [json[@"contextTokens"] isKindOfClass:[NSNumber class]] ? [json[@"contextTokens"] doubleValue] : 0;
      s->_contextPct = [json[@"contextPct"] isKindOfClass:[NSNumber class]] ? [json[@"contextPct"] integerValue] : 0;
      s->_sessionAvgTps = [json[@"sessionAvgTps"] isKindOfClass:[NSNumber class]] ? [json[@"sessionAvgTps"] doubleValue] : 0;
      s->_sessionPeakTps = [json[@"sessionPeakTps"] isKindOfClass:[NSNumber class]] ? [json[@"sessionPeakTps"] doubleValue] : 0;
      s->_todayOutTokens = [json[@"todayOutputTokens"] isKindOfClass:[NSNumber class]] ? [json[@"todayOutputTokens"] doubleValue] : 0;
      s->_recentTps = [json[@"recentTps"] isKindOfClass:[NSArray class]] ? json[@"recentTps"] : @[];
      s->_hasData = [json[@"hasData"] boolValue];

      [s repositionToAntigravityWindow];
      [s refreshCanvas];
    });
  }];
  [task resume];
}
@end

static int renderPreviewSheet(NSString *outPath) {
  CGFloat sheetW = 860.0;
  CGFloat sheetH = 240.0;
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:NULL
                    pixelsWide:(NSInteger)(sheetW * 2)
                    pixelsHigh:(NSInteger)(sheetH * 2)
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSCalibratedRGBColorSpace
                   bytesPerRow:0
                  bitsPerPixel:0];
  rep.size = NSMakeSize(sheetW, sheetH);

  NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:ctx];

  // Top half: Light Mode (~780px Input Box)
  [[NSColor colorWithSRGBRed:0.969 green:0.969 blue:0.973 alpha:1.0] setFill];
  NSRectFill(NSMakeRect(0, sheetH * 0.5, sheetW, sheetH * 0.5));
  NSRect lightComposer = NSMakeRect(36, sheetH * 0.5 + 14, sheetW - 72, 56);
  [[NSColor whiteColor] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:lightComposer xRadius:12 yRadius:12] fill];
  [[NSColor colorWithSRGBRed:0.80 green:0.83 blue:0.87 alpha:0.95] setStroke];
  [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(lightComposer, 0.5, 0.5) xRadius:11.5 yRadius:11.5] stroke];
  [@"Ask anything…  (模擬 Antigravity ~780px 輸入框)" drawAtPoint:NSMakePoint(54, sheetH * 0.5 + 34)
      withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13.0], NSForegroundColorAttributeName: [NSColor colorWithWhite:0.55 alpha:1.0]}];

  // Bottom half: Dark Mode (~780px Input Box)
  [[NSColor colorWithSRGBRed:0.078 green:0.086 blue:0.102 alpha:1.0] setFill];
  NSRectFill(NSMakeRect(0, 0, sheetW, sheetH * 0.5));
  NSRect darkComposer = NSMakeRect(36, 14, sheetW - 72, 56);
  [[NSColor colorWithSRGBRed:0.110 green:0.124 blue:0.152 alpha:1.0] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:darkComposer xRadius:12 yRadius:12] fill];
  [[NSColor colorWithSRGBRed:0.24 green:0.27 blue:0.33 alpha:0.90] setStroke];
  [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(darkComposer, 0.5, 0.5) xRadius:11.5 yRadius:11.5] stroke];
  [@"Ask anything…  (模擬深色輸入框 — 運行中實時顯示工具與進度)" drawAtPoint:NSMakePoint(54, 34)
      withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13.0], NSForegroundColorAttributeName: [NSColor colorWithWhite:0.46 alpha:1.0]}];

  NSArray *sparks = @[@42.0, @68.5, @55.2, @94.0, @78.4, @112.0, @88.6, @126.0];

  // 1. Light Pro Idle
  HudCanvasView *v1 = [[HudCanvasView alloc] initWithFrame:NSMakeRect(0, 0, 760, 40)];
  v1.isDark = NO;
  v1.detailLevel = 2;
  v1.cardSurface = YES;
  v1.dockedTabStyle = YES;
  v1.latestTps = 126.0;
  v1.heroNumber = @"126";
  v1.heroUnit = @"tok/s";
  v1.peakSubText = @"(峰405)";
  v1.sparkValues = sparks;
  v1.contextPct = 39;
  v1.contextText = @"389k (39%)";
  v1.cachePct = 99;
  v1.cacheText = @"緩存 99%";
  v1.outTokensText = @"24.6k";
  v1.turnMetaText = @"7步 · 3m15s";
  v1.todayOutText = @"今日 ↑312k";
  v1.modelBadge = @"Carbon·H";
  CGFloat w1 = [v1 preferredWindowWidth];
  CGFloat h1 = [v1 preferredWindowHeight];
  [v1 setFrameSize:NSMakeSize(w1, h1)];
  NSAffineTransform *t1 = [NSAffineTransform transform];
  [t1 translateXBy:round((sheetW - w1) * 0.5) yBy:(sheetH * 0.5 + 70.0 - kPadY)];
  [NSGraphicsContext saveGraphicsState];
  [t1 concat];
  [v1 drawRect:v1.bounds];
  [NSGraphicsContext restoreGraphicsState];

  // 2. Dark Pro Running (showing active tool + amber context > 55%)
  HudCanvasView *v2 = [[HudCanvasView alloc] initWithFrame:NSMakeRect(0, 0, 760, 40)];
  v2.isDark = YES;
  v2.detailLevel = 2;
  v2.cardSurface = YES;
  v2.dockedTabStyle = YES;
  v2.isRunning = YES;
  v2.pulsePhase = 1.2;
  v2.liveTimerText = @"4.8s";
  v2.stepActivityText = @"第3步 · run_command";
  v2.latestTps = 126.0;
  v2.heroNumber = @"126";
  v2.heroUnit = @"tok/s";
  v2.contextPct = 62;
  v2.contextText = @"620k (62%)";
  v2.cachePct = 98;
  v2.cacheText = @"緩存 98%";
  v2.outTokensText = @"12.4k";
  v2.todayOutText = @"今日 ↑312k";
  v2.modelBadge = @"Carbon·H";
  CGFloat w2 = [v2 preferredWindowWidth];
  CGFloat h2 = [v2 preferredWindowHeight];
  [v2 setFrameSize:NSMakeSize(w2, h2)];
  NSAffineTransform *t2 = [NSAffineTransform transform];
  [t2 translateXBy:round((sheetW - w2) * 0.5) yBy:(70.0 - kPadY)];
  [NSGraphicsContext saveGraphicsState];
  [t2 concat];
  [v2 drawRect:v2.bounds];
  [NSGraphicsContext restoreGraphicsState];

  [NSGraphicsContext restoreGraphicsState];

  NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  return [png writeToFile:outPath atomically:YES] ? 0 : 1;
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    int port = 0;
    pid_t ppid = getppid();
    NSString *configPath = @"";

    for (int i = 1; i < argc; i++) {
      NSString *arg = [NSString stringWithUTF8String:argv[i]];
      if ([arg isEqualToString:@"--preview"] && i + 1 < argc) {
        return renderPreviewSheet([NSString stringWithUTF8String:argv[++i]]);
      } else if ([arg isEqualToString:@"--port"] && i + 1 < argc) {
        port = atoi(argv[++i]);
      } else if ([arg isEqualToString:@"--ppid"] && i + 1 < argc) {
        ppid = (pid_t)atoi(argv[++i]);
      } else if ([arg isEqualToString:@"--config"] && i + 1 < argc) {
        configPath = [NSString stringWithUTF8String:argv[++i]];
      }
    }

    NSApplication *app = [NSApplication sharedApplication];
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];

    HudController *delegate = [[HudController alloc] init];
    delegate.port = port;
    delegate.parentPid = ppid;
    delegate.configPath = configPath;
    app.delegate = delegate;

    [app run];
  }
  return 0;
}
