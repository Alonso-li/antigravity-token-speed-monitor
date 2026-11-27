#import <ApplicationServices/ApplicationServices.h>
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
@property (nonatomic, assign) BOOL showAxPill;

@property (nonatomic, copy) void (^onDragDelta)(CGFloat dx, CGFloat dy, BOOL ended);
@property (nonatomic, copy) void (^onDoubleClick)(void);
@property (nonatomic, copy) void (^onRequestAx)(void);
@property (nonatomic, copy) NSMenu *(^menuProvider)(void);

- (CGFloat)barHeight;
- (CGFloat)preferredWindowHeight;
- (CGFloat)preferredWindowWidth;
@end

@implementation HudCanvasView {
  NSPoint _lastScreenPt;
  BOOL _dragging;
  NSTrackingArea *_trackingArea;
  NSRect _axActionRect;

  CGFloat _cachedFontScale;
  BOOL _cachedAttrDark;
  BOOL _cachedCacheGood;
  NSDictionary *_cHeroAttrs;
  NSDictionary *_cTimerAttrs;
  NSDictionary *_cUnitAttrs;
  NSDictionary *_cMetaAttrs;
  NSDictionary *_cCacheAttrs;
  NSDictionary *_cModelAttrs;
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
  if (self.showAxPill && !NSIsEmptyRect(_axActionRect)) {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(pt, _axActionRect)) {
      if (self.onRequestAx) self.onRequestAx();
      return;
    }
  }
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

- (void)ensureCachedAttrs {
  CGFloat s = [self scale];
  BOOL dark = self.isDark;
  BOOL cacheGood = (self.cachePct >= 80);
  if (_cHeroAttrs && fabs(_cachedFontScale - s) < 0.001 && _cachedAttrDark == dark && _cachedCacheGood == cacheGood) {
    return;
  }
  _cachedFontScale = s;
  _cachedAttrDark = dark;
  _cachedCacheGood = cacheGood;

  _cHeroAttrs = @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(13.5 * s * 2.0) * 0.5 weight:NSFontWeightBold],
    NSForegroundColorAttributeName : [self fgHero],
  };
  _cTimerAttrs = @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(13.0 * s * 2.0) * 0.5 weight:NSFontWeightBold],
    NSForegroundColorAttributeName : [self accentGreen],
  };
  _cUnitAttrs = @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(11.5 * s * 2.0) * 0.5 weight:NSFontWeightMedium],
    NSForegroundColorAttributeName : [self fgSubtle],
  };
  _cMetaAttrs = @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(12.0 * s * 2.0) * 0.5 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : [self fgPrimaryMeta],
  };
  _cCacheAttrs = @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:round(12.0 * s * 2.0) * 0.5 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : (cacheGood ? [self accentGreen] : [self fgPrimaryMeta]),
  };
  _cModelAttrs = @{
    NSFontAttributeName : [NSFont systemFontOfSize:round(11.5 * s * 2.0) * 0.5 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : [self fgPrimaryMeta],
  };
}

- (NSDictionary *)heroAttrs { [self ensureCachedAttrs]; return _cHeroAttrs; }
- (NSDictionary *)timerAttrs { [self ensureCachedAttrs]; return _cTimerAttrs; }
- (NSDictionary *)unitAttrs { [self ensureCachedAttrs]; return _cUnitAttrs; }
- (NSDictionary *)metaAttrs { [self ensureCachedAttrs]; return _cMetaAttrs; }
- (NSDictionary *)cacheGoodAttrs { [self ensureCachedAttrs]; return _cCacheAttrs; }
- (NSDictionary *)modelAttrs { [self ensureCachedAttrs]; return _cModelAttrs; }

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

  if (self.showAxPill) {
    NSDictionary *pa = @{
      NSFontAttributeName : [NSFont systemFontOfSize:round(11.0 * s * 2.0) * 0.5 weight:NSFontWeightSemibold],
    };
    w += [self dividerAdvance];
    w += ceil([@"🎯 開啟分欄吸附" sizeWithAttributes:pa].width) + round(12.0 * s);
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

  // Optional 1-Click Accessibility Auto-Snap Activation Pill (auto-disappears once trusted)
  if (self.showAxPill) {
    x += [self drawDividerAtX:x midY:midY];
    NSString *pLabel = @"🎯 開啟分欄吸附";
    NSDictionary *pa = @{
      NSFontAttributeName : [NSFont systemFontOfSize:round(11.0 * s * 2.0) * 0.5 weight:NSFontWeightSemibold],
      NSForegroundColorAttributeName : [self accentAmber],
    };
    NSSize ps = [pLabel sizeWithAttributes:pa];
    CGFloat pw = ceil(ps.width) + round(12.0 * s);
    CGFloat ph = round(19.5 * s);
    NSRect pr = NSMakeRect(round(x), round(midY - ph * 0.5), pw, ph);
    [[[self accentAmber] colorWithAlphaComponent:(self.isDark ? 0.16 : 0.12)] setFill];
    NSBezierPath *pp = [NSBezierPath bezierPathWithRoundedRect:pr xRadius:round(5.0 * s) yRadius:round(5.0 * s)];
    [pp fill];
    [[[self accentAmber] colorWithAlphaComponent:(self.isDark ? 0.48 : 0.42)] setStroke];
    pp.lineWidth = 1.0;
    [pp stroke];
    [self drawText:pLabel x:(pr.origin.x + round(6.0 * s)) midY:midY attrs:pa];
    _axActionRect = NSInsetRect(pr, -3.0, -4.0);
  } else {
    _axActionRect = NSZeroRect;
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
  CGFloat _rawDragX;
  CGFloat _rawDragY;
  CGFloat _lastAnchorX;
  CGFloat _lastAnchorY;
  CGFloat _auxPaneWidth;
  CGFloat _availContainerWidth;
  NSInteger _lastResetSeq;
  NSInteger _lastPromptAxSeq;
  BOOL _hudEnabled;
  BOOL _hideAxHint;
  BOOL _lastAxTrusted;
  NSString *_themeMode;
  NSString *_hostTheme;
  NSString *_hudStyle; // pro | standard | minimal
  NSString *_surfaceStyle;
  NSString *_sizeMode;
  NSString *_anchorPreset;
  BOOL _isDragging;

  // Accessibility live composer tracking cache
  AXUIElementRef _axApp;
  pid_t _axAppPid;
  AXUIElementRef _cachedWinElem;
  AXUIElementRef _cachedInputElem;
  AXUIElementRef _cachedCardElem;
  double _lastAxTreeScanMs;
  double _lastAxParentVerifyMs;
  BOOL _lastAxScanFailed;
  BOOL _lastAxMatched;
  NSRect _lastMatchedComposerRect;

  // Throttled CGWindowList & WindowImage composer detector cache
  double _lastWinInfoQueryMs;
  BOOL _cachedWinFound;
  NSRect _cachedWinCocoaRect;
  pid_t _cachedWinPid;
  CGWindowID _cachedWinId;
  CGRect _cachedWinCg;
  CGFloat _cachedPrimaryH;
  BOOL _cachedAgyFront;
  NSMutableArray<NSValue *> *_cachedFrontRectsCg;

  uint8_t *_imgScanBuf;
  size_t _imgScanBufCap;
  CGRect _prevDetectedPx;
  NSRect _cachedImgComposerRect;
  BOOL _hasCachedImgComposer;
  double _lastImgScanMs;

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
  _lastPromptAxSeq = -1;
  _availContainerWidth = 0;
  _lastAxTrusted = AXIsProcessTrusted();
  [self loadLocalConfig];

  NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
  cfg.timeoutIntervalForRequest = 1.5;
  cfg.timeoutIntervalForResource = 2.0;
  _session = [NSURLSession sessionWithConfiguration:cfg];

  [self setupWindow];

  [NSTimer scheduledTimerWithTimeInterval:0.10 target:self selector:@selector(onWindowTick) userInfo:nil repeats:YES];
  [NSTimer scheduledTimerWithTimeInterval:0.38 target:self selector:@selector(onPollTick) userInfo:nil repeats:YES];
  [NSTimer scheduledTimerWithTimeInterval:0.12 target:self selector:@selector(onAnimTick) userInfo:nil repeats:YES];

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
  if (json[@"hideAxHint"] != nil) _hideAxHint = [json[@"hideAxHint"] boolValue];
  if ([json[@"themeMode"] isKindOfClass:[NSString class]]) _themeMode = json[@"themeMode"];
  if ([json[@"hostTheme"] isKindOfClass:[NSString class]]) _hostTheme = json[@"hostTheme"];
  if ([json[@"hudStyle"] isKindOfClass:[NSString class]]) _hudStyle = json[@"hudStyle"];
  if ([json[@"surfaceStyle"] isKindOfClass:[NSString class]]) _surfaceStyle = json[@"surfaceStyle"];
  if ([json[@"sizeMode"] isKindOfClass:[NSString class]]) _sizeMode = json[@"sizeMode"];
  if ([json[@"anchorPreset"] isKindOfClass:[NSString class]]) _anchorPreset = json[@"anchorPreset"];
  if (json[@"resetSeq"] != nil) _lastResetSeq = [json[@"resetSeq"] integerValue];
  if (json[@"promptAxSeq"] != nil) _lastPromptAxSeq = [json[@"promptAxSeq"] integerValue];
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

- (BOOL)hasPrecisionSnapPermission {
  if (_lastAxMatched) return YES;
  if (@available(macOS 10.15, *)) {
    return CGPreflightScreenCaptureAccess();
  }
  return YES;
}

- (NSMenu *)buildContextMenu {
  NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Token Speed"];

  BOOL snapReady = [self hasPrecisionSnapPermission];
  if (snapReady) {
    NSMenuItem *axOk = [[NSMenuItem alloc] initWithTitle:@"✓ 左右側欄像素級自動吸附：已啟用" action:nil keyEquivalent:@""];
    axOk.enabled = NO;
    [menu addItem:axOk];
  } else {
    NSMenuItem *axPrompt = [[NSMenuItem alloc] initWithTitle:@"🎯 開啟「左右側欄像素級自動吸附」（授權視窗邊界識別）" action:@selector(requestAxPermissionAction) keyEquivalent:@""];
    axPrompt.target = self;
    [menu addItem:axPrompt];
    NSMenuItem *toggleHint = [[NSMenuItem alloc] initWithTitle:(_hideAxHint ? @"顯示條內「開啟分欄吸附」提示按鈕" : @"隱藏條內「開啟分欄吸附」提示按鈕")
                                                         action:@selector(toggleAxHintAction)
                                                  keyEquivalent:@""];
    toggleHint.target = self;
    [menu addItem:toggleHint];
  }
  [menu addItem:[NSMenuItem separatorItem]];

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

- (void)requestAxPermissionAction {
  BOOL scOk = YES;
  if (@available(macOS 10.15, *)) {
    scOk = CGPreflightScreenCaptureAccess();
    if (!scOk) {
      scOk = CGRequestScreenCaptureAccess();
    }
  }
  if (!scOk) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      NSURL *u = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"];
      if (u) [NSWorkspace.sharedWorkspace openURL:u];
    });
  }
}

- (void)toggleAxHintAction {
  _hideAxHint = !_hideAxHint;
  [self saveConfigPatch:@{@"hideAxHint" : @(_hideAxHint)}];
  [self refreshCanvas];
}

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
      [s repositionToAntigravityWindow];
    } else {
      if (!s->_isDragging) {
        s->_isDragging = YES;
        s->_rawDragX = s->_offsetX;
        s->_rawDragY = s->_offsetY;
      }
      s->_rawDragX += dx;
      s->_rawDragY += dy;
      // Magnetic snap onto Input Box top-center or along Input Box 1px top border!
      if (fabs(s->_rawDragX) <= 22.0 && fabs(s->_rawDragY) <= 16.0) {
        s->_offsetX = 0.0;
        s->_offsetY = 0.0;
      } else if (fabs(s->_rawDragY) <= 12.0) {
        s->_offsetX = s->_rawDragX;
        s->_offsetY = 0.0;
      } else {
        s->_offsetX = s->_rawDragX;
        s->_offsetY = s->_rawDragY;
      }
      CGFloat nx = round(s->_lastAnchorX + s->_offsetX);
      CGFloat ny = round(s->_lastAnchorY + s->_offsetY);
      [s->_panel setFrameOrigin:NSMakePoint(nx, ny)];
    }
  };
  _canvas.onDoubleClick = ^{ [weakSelf resetPositionAction]; };
  _canvas.onRequestAx = ^{ [weakSelf requestAxPermissionAction]; };
  _canvas.menuProvider = ^NSMenu * { return [weakSelf buildContextMenu]; };

  _panel.contentView = _canvas;
  [self refreshCanvas];
}

static BOOL axReadCgRect(AXUIElementRef elem, CGRect *outRect) {
  if (!elem) return NO;
  CFTypeRef posVal = NULL;
  CFTypeRef sizeVal = NULL;
  CGPoint pt = CGPointZero;
  CGSize sz = CGSizeZero;
  BOOL ok = NO;
  if (AXUIElementCopyAttributeValue(elem, kAXPositionAttribute, &posVal) == kAXErrorSuccess && posVal) {
    if (CFGetTypeID(posVal) == AXValueGetTypeID() && AXValueGetValue((AXValueRef)posVal, kAXValueCGPointType, &pt)) {
      if (AXUIElementCopyAttributeValue(elem, kAXSizeAttribute, &sizeVal) == kAXErrorSuccess && sizeVal) {
        if (CFGetTypeID(sizeVal) == AXValueGetTypeID() && AXValueGetValue((AXValueRef)sizeVal, kAXValueCGSizeType, &sz)) {
          *outRect = CGRectMake(pt.x, pt.y, sz.width, sz.height);
          ok = YES;
        }
      }
    }
  }
  if (posVal) CFRelease(posVal);
  if (sizeVal) CFRelease(sizeVal);
  return ok;
}

static NSString *axReadStringAttr(AXUIElementRef elem, CFStringRef attr) {
  if (!elem) return @"";
  CFTypeRef val = NULL;
  NSString *res = @"";
  if (AXUIElementCopyAttributeValue(elem, attr, &val) == kAXErrorSuccess && val) {
    if (CFGetTypeID(val) == CFStringGetTypeID()) {
      res = [(__bridge NSString *)val copy];
    }
    CFRelease(val);
  }
  return res;
}

static BOOL axReadBoolAttr(AXUIElementRef elem, CFStringRef attr) {
  if (!elem) return NO;
  CFTypeRef val = NULL;
  BOOL res = NO;
  if (AXUIElementCopyAttributeValue(elem, attr, &val) == kAXErrorSuccess && val) {
    if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
      res = CFBooleanGetValue((CFBooleanRef)val);
    }
    CFRelease(val);
  }
  return res;
}

static CGRect expandToComposerCardCg(AXUIElementRef inputElem,
                                     CGRect inputCg,
                                     CGRect winCg,
                                     AXUIElementRef *outCardElem) {
  CGRect baseRect = inputCg;
  CGRect best = inputCg;
  AXUIElementRef bestCard = (AXUIElementRef)CFRetain(inputElem);
  AXUIElementRef cur = (AXUIElementRef)CFRetain(inputElem);
  CGFloat maxCardH = fmin(400.0, winCg.size.height * 0.46);

  for (int step = 0; step < 6; step++) {
    CFTypeRef parentRef = NULL;
    if (AXUIElementCopyAttributeValue(cur, kAXParentAttribute, &parentRef) != kAXErrorSuccess || !parentRef) {
      CFRelease(cur);
      break;
    }
    CFRelease(cur);
    if (CFGetTypeID(parentRef) != AXUIElementGetTypeID()) {
      CFRelease(parentRef);
      break;
    }
    cur = (AXUIElementRef)parentRef;
    CGRect pRect = CGRectZero;
    if (!axReadCgRect(cur, &pRect)) continue;
    if (pRect.size.width < 10.0 || pRect.size.height < 10.0) continue;

    // If inputElem was a tiny 1px Monaco hidden textarea, latch onto its outer editor box first.
    if (baseRect.size.width < 160.0) {
      if (pRect.size.width >= 180.0 &&
          pRect.size.width <= winCg.size.width - 16.0 &&
          pRect.size.height >= 24.0 &&
          pRect.size.height <= maxCardH) {
        baseRect = pRect;
        best = pRect;
        CFRelease(bestCard);
        bestCard = (AXUIElementRef)CFRetain(cur);
      }
      continue;
    }

    if (pRect.size.height > maxCardH || pRect.size.height > baseRect.size.height + 150.0) {
      CFRelease(cur);
      break;
    }

    BOOL alreadyHasToolbar = (best.size.height >= baseRect.size.height + 28.0);
    CGFloat widthJump = pRect.size.width - best.size.width;
    CGFloat topJump = best.origin.y - pRect.origin.y;

    // Stop before climbing out of the bordered Composer Card into a full-column outer footer wrapper!
    if (alreadyHasToolbar && (widthJump > 36.0 || topJump > 22.0)) {
      CFRelease(cur);
      break;
    }
    if (pRect.size.width >= best.size.width - 4.0 &&
        pRect.size.width <= baseRect.size.width + 130.0 &&
        pRect.size.width <= winCg.size.width - 16.0 &&
        pRect.size.height >= 36.0 &&
        NSMaxY(pRect) <= NSMaxY(winCg) + 6.0) {
      best = pRect;
      CFRelease(bestCard);
      bestCard = (AXUIElementRef)CFRetain(cur);
    }
  }

  if (outCardElem) {
    *outCardElem = bestCard;
  } else {
    CFRelease(bestCard);
  }
  return best;
}

static void searchAxComposerDFS(AXUIElementRef node,
                                CGRect winCg,
                                int depth,
                                int webAreaDepth,
                                int *visited,
                                int maxVisited,
                                AXUIElementRef *bestElem,
                                double *bestScore) {
  if (!node || depth > 24 || *visited >= maxVisited) return;
  (*visited)++;

  NSString *role = axReadStringAttr(node, kAXRoleAttribute);
  if ([role isEqualToString:@"AXWebArea"]) {
    webAreaDepth += 1;
  }

  BOOL isTextInput = ([role isEqualToString:@"AXTextArea"] ||
                      [role isEqualToString:@"AXTextField"] ||
                      [role isEqualToString:@"AXComboBox"]);
  if (isTextInput) {
    CGRect rawR = CGRectZero;
    if (axReadCgRect(node, &rawR)) {
      CGRect r = (rawR.size.width < 160.0 && rawR.origin.y >= winCg.origin.y + winCg.size.height * 0.42)
                     ? expandToComposerCardCg(node, rawR, winCg, NULL)
                     : rawR;
      CGFloat winBottom = NSMaxY(winCg);
      CGFloat distFromBottom = winBottom - NSMaxY(r);
      if (r.size.width >= 180.0 &&
          r.size.width <= winCg.size.width - 14.0 &&
          r.size.height >= 16.0 &&
          r.size.height <= 380.0 &&
          r.origin.x >= winCg.origin.x + 4.0 &&
          distFromBottom >= -6.0 &&
          distFromBottom <= 260.0 &&
          r.origin.y >= winCg.origin.y + winCg.size.height * 0.42) {
        double score = 1000.0 - fabs(distFromBottom - 52.0) * 2.0;
        if ([role isEqualToString:@"AXTextArea"]) score += 200.0;
        if (webAreaDepth <= 1) score += 260.0; // Prefer main Antigravity shell over embedded Browser/Sidecar webviews
        if (axReadBoolAttr(node, kAXFocusedAttribute)) score += 120.0;

        NSString *ph = [axReadStringAttr(node, kAXPlaceholderValueAttribute) lowercaseString];
        NSString *desc = [axReadStringAttr(node, kAXDescriptionAttribute) lowercaseString];
        NSString *hint = [NSString stringWithFormat:@"%@ %@", ph, desc];
        if ([hint containsString:@"ask"] || [hint containsString:@"message"] ||
            [hint containsString:@"prompt"] || [hint containsString:@"chat"] ||
            [hint containsString:@"anything"] || [hint containsString:@"follow"] ||
            [hint containsString:@"agent"] || [hint containsString:@"輸入"] ||
            [hint containsString:@"输入"] || [hint containsString:@"詢問"] ||
            [hint containsString:@"提问"] || [hint containsString:@"對話"] ||
            [hint containsString:@"对话"]) {
          score += 450.0;
        }
        if ([hint containsString:@"terminal"] || [hint containsString:@"xterm"] ||
            [hint containsString:@"search"] || [hint containsString:@"find"] ||
            [hint containsString:@"replace"] || [hint containsString:@"filter"]) {
          score -= 350.0;
        }

        double relCenterX = (CGRectGetMidX(r) - winCg.origin.x) / fmax(1.0, winCg.size.width);
        if (relCenterX >= 0.14 && relCenterX <= 0.78) score += 90.0;
        score += fmin(160.0, r.size.width * 0.2);

        if (score > *bestScore) {
          *bestScore = score;
          if (*bestElem) CFRelease(*bestElem);
          *bestElem = (AXUIElementRef)CFRetain(node);
        }
      }
    }
  }

  // Prune containers whose bounding box cannot possibly overlap a >=180px wide bottom composer
  if (depth >= 2 && depth <= 11) {
    CGRect subRect = CGRectZero;
    if (axReadCgRect(node, &subRect) && subRect.size.height > 8.0 && subRect.size.width > 8.0) {
      if (NSMaxY(subRect) < winCg.origin.y + winCg.size.height * 0.48 || subRect.size.width < 165.0) {
        return;
      }
    }
  }

  CFTypeRef childrenRef = NULL;
  if (AXUIElementCopyAttributeValue(node, kAXChildrenAttribute, &childrenRef) == kAXErrorSuccess && childrenRef) {
    if (CFGetTypeID(childrenRef) == CFArrayGetTypeID()) {
      CFArrayRef arr = (CFArrayRef)childrenRef;
      CFIndex cnt = CFArrayGetCount(arr);
      for (CFIndex i = cnt - 1; i >= 0; i--) {
        if (*visited >= maxVisited) break;
        CFTypeRef child = CFArrayGetValueAtIndex(arr, i);
        if (child && CFGetTypeID(child) == AXUIElementGetTypeID()) {
          // Cap each top-level pane / nested webview so a 10,000-node Right Browser Pane never starves Center Chat!
          int childCap = maxVisited;
          if (webAreaDepth >= 2) {
            childCap = fmin(maxVisited, *visited + 220);
          } else if (depth <= 6 && cnt >= 2 && cnt <= 10) {
            childCap = fmin(maxVisited, *visited + 600);
          }
          searchAxComposerDFS((AXUIElementRef)child, winCg, depth + 1, webAreaDepth, visited, childCap, bestElem, bestScore);
        }
      }
    }
    CFRelease(childrenRef);
  }
}

- (BOOL)isValidCachedComposerCg:(CGRect)r inWindowCg:(CGRect)winCg {
  CGFloat distFromBottom = NSMaxY(winCg) - NSMaxY(r);
  return (r.size.width >= 180.0 &&
          r.size.width <= winCg.size.width - 12.0 &&
          r.size.height >= 24.0 &&
          r.size.height <= 400.0 &&
          r.origin.x >= winCg.origin.x - 2.0 &&
          NSMaxX(r) <= NSMaxX(winCg) + 4.0 &&
          distFromBottom >= -6.0 &&
          distFromBottom <= 260.0);
}

- (void)clearAxCacheForNewWindow {
  if (_cachedInputElem) { CFRelease(_cachedInputElem); _cachedInputElem = NULL; }
  if (_cachedCardElem) { CFRelease(_cachedCardElem); _cachedCardElem = NULL; }
}

- (BOOL)findComposerCocoaRectViaAXForPid:(pid_t)pid winCg:(CGRect)winCg primaryH:(CGFloat)primaryH outRect:(NSRect *)outCocoaRect {
  if (!AXIsProcessTrusted()) return NO;

  if (_axAppPid != pid || !_axApp) {
    if (_axApp) { CFRelease(_axApp); _axApp = NULL; }
    if (_cachedWinElem) { CFRelease(_cachedWinElem); _cachedWinElem = NULL; }
    [self clearAxCacheForNewWindow];
    _axAppPid = pid;
    _axApp = AXUIElementCreateApplication(pid);
    if (_axApp) {
      AXUIElementSetMessagingTimeout(_axApp, 0.12);
      AXUIElementSetAttributeValue(_axApp, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
    }
  }
  if (!_axApp) return NO;

  double nowMs = [[NSDate date] timeIntervalSince1970] * 1000.0;

  // 0. Super-fast 2-IPC card rect read (<0.04ms!) for 650ms between parent re-verifications
  if (_cachedCardElem && (nowMs - _lastAxParentVerifyMs < 650.0) && _axAppPid == pid) {
    CGRect cardCg = CGRectZero;
    if (axReadCgRect(_cachedCardElem, &cardCg) && [self isValidCachedComposerCg:cardCg inWindowCg:winCg]) {
      CGFloat cocoaY = primaryH - (cardCg.origin.y + cardCg.size.height);
      *outCocoaRect = NSMakeRect(cardCg.origin.x, cocoaY, cardCg.size.width, cardCg.size.height);
      return YES;
    }
    CFRelease(_cachedCardElem);
    _cachedCardElem = NULL;
  }
  _lastAxParentVerifyMs = nowMs;

  AXUIElementRef winElem = NULL;
  CFTypeRef focusedWin = NULL;
  if (AXUIElementCopyAttributeValue(_axApp, kAXFocusedWindowAttribute, &focusedWin) == kAXErrorSuccess && focusedWin) {
    if (CFGetTypeID(focusedWin) == AXUIElementGetTypeID()) {
      CGRect fwR = CGRectZero;
      if (axReadCgRect((AXUIElementRef)focusedWin, &fwR) &&
          fabs(fwR.origin.x - winCg.origin.x) < 32.0 &&
          fabs(fwR.origin.y - winCg.origin.y) < 32.0 &&
          fabs(fwR.size.width - winCg.size.width) < 32.0) {
        winElem = (AXUIElementRef)focusedWin;
      } else {
        CFRelease(focusedWin);
      }
    } else {
      CFRelease(focusedWin);
    }
  }
  if (!winElem) {
    CFTypeRef winsRef = NULL;
    if (AXUIElementCopyAttributeValue(_axApp, kAXWindowsAttribute, &winsRef) == kAXErrorSuccess && winsRef) {
      if (CFGetTypeID(winsRef) == CFArrayGetTypeID()) {
        CFArrayRef arr = (CFArrayRef)winsRef;
        CFIndex cnt = CFArrayGetCount(arr);
        for (CFIndex i = 0; i < cnt; i++) {
          CFTypeRef cand = CFArrayGetValueAtIndex(arr, i);
          if (cand && CFGetTypeID(cand) == AXUIElementGetTypeID()) {
            CGRect cwR = CGRectZero;
            if (axReadCgRect((AXUIElementRef)cand, &cwR) &&
                fabs(cwR.origin.x - winCg.origin.x) < 32.0 &&
                fabs(cwR.origin.y - winCg.origin.y) < 32.0 &&
                fabs(cwR.size.width - winCg.size.width) < 32.0) {
              winElem = (AXUIElementRef)CFRetain(cand);
              break;
            }
          }
        }
      }
      CFRelease(winsRef);
    }
  }
  if (!winElem) return NO;

  // Detect Cmd+~ switching between multiple Antigravity windows sharing the same Electron PID!
  if (!_cachedWinElem || !CFEqual(winElem, _cachedWinElem)) {
    if (_cachedWinElem) CFRelease(_cachedWinElem);
    _cachedWinElem = (AXUIElementRef)CFRetain(winElem);
    [self clearAxCacheForNewWindow];
    _lastAxTreeScanMs = 0;
    _lastAxScanFailed = NO;
  }

  // 1. Cached input element verification (~0.2ms)
  if (_cachedInputElem && (nowMs - _lastAxTreeScanMs < 10000.0)) {
    CGRect curCg = CGRectZero;
    if (axReadCgRect(_cachedInputElem, &curCg) && curCg.size.height > 4.0) {
      AXUIElementRef cardRef = NULL;
      CGRect cardCg = expandToComposerCardCg(_cachedInputElem, curCg, winCg, &cardRef);
      if ([self isValidCachedComposerCg:cardCg inWindowCg:winCg]) {
        if (_cachedCardElem) CFRelease(_cachedCardElem);
        _cachedCardElem = cardRef;
        CFRelease(winElem);
        CGFloat cocoaY = primaryH - (cardCg.origin.y + cardCg.size.height);
        *outCocoaRect = NSMakeRect(cardCg.origin.x, cocoaY, cardCg.size.width, cardCg.size.height);
        return YES;
      }
      if (cardRef) CFRelease(cardRef);
    }
    if (_cachedInputElem) { CFRelease(_cachedInputElem); _cachedInputElem = NULL; }
  }

  // Throttle full tree scans: 400ms after cache miss, or 1800ms backoff if window currently has no composer
  double scanCooldownMs = _lastAxScanFailed ? 1800.0 : 400.0;
  if (nowMs - _lastAxTreeScanMs < scanCooldownMs) {
    CFRelease(winElem);
    if (_cachedCardElem) {
      CGRect cardCg = CGRectZero;
      if (axReadCgRect(_cachedCardElem, &cardCg) && [self isValidCachedComposerCg:cardCg inWindowCg:winCg]) {
        CGFloat cocoaY = primaryH - (cardCg.origin.y + cardCg.size.height);
        *outCocoaRect = NSMakeRect(cardCg.origin.x, cocoaY, cardCg.size.width, cardCg.size.height);
        return YES;
      }
    }
    return NO;
  }
  _lastAxTreeScanMs = nowMs;
  AXUIElementSetAttributeValue(_axApp, CFSTR("AXManualAccessibility"), kCFBooleanTrue);

  AXUIElementRef bestElem = NULL;
  double bestScore = -1e9;
  int visited = 0;
  searchAxComposerDFS(winElem, winCg, 0, 0, &visited, 2400, &bestElem, &bestScore);
  CFRelease(winElem);

  if (bestElem) {
    _lastAxScanFailed = NO;
    if (_cachedInputElem) CFRelease(_cachedInputElem);
    _cachedInputElem = bestElem;
    CGRect curCg = CGRectZero;
    if (axReadCgRect(_cachedInputElem, &curCg)) {
      AXUIElementRef cardRef = NULL;
      CGRect cardCg = expandToComposerCardCg(_cachedInputElem, curCg, winCg, &cardRef);
      if ([self isValidCachedComposerCg:cardCg inWindowCg:winCg]) {
        if (_cachedCardElem) CFRelease(_cachedCardElem);
        _cachedCardElem = cardRef;
        CGFloat cocoaY = primaryH - (cardCg.origin.y + cardCg.size.height);
        *outCocoaRect = NSMakeRect(cardCg.origin.x, cocoaY, cardCg.size.width, cardCg.size.height);
        return YES;
      }
      if (cardRef) CFRelease(cardRef);
    }
  } else {
    _lastAxScanFailed = YES;
  }

  // Backup: if inner textarea briefly remounted, check outer Composer Card element
  if (_cachedCardElem) {
    CGRect cardCg = CGRectZero;
    if (axReadCgRect(_cachedCardElem, &cardCg) && [self isValidCachedComposerCg:cardCg inWindowCg:winCg]) {
      CGFloat cocoaY = primaryH - (cardCg.origin.y + cardCg.size.height);
      *outCocoaRect = NSMakeRect(cardCg.origin.x, cocoaY, cardCg.size.width, cardCg.size.height);
      return YES;
    }
    CFRelease(_cachedCardElem);
    _cachedCardElem = NULL;
  }
  return NO;
}

static inline int rgbDiff(const uint8_t *a, const uint8_t *b) {
  return abs((int)a[0] - (int)b[0]) + abs((int)a[1] - (int)b[1]) + abs((int)a[2] - (int)b[2]);
}

static BOOL verifyPrevCardPx(const uint8_t *buf, int W, int H, CGRect prevPx, int padCorner, int d2, int d3) {
  int xl = (int)prevPx.origin.x;
  int yt = (int)prevPx.origin.y;
  int xr = (int)NSMaxX(prevPx);
  int yb = (int)NSMaxY(prevPx);
  if (xl < d3 + 2 || xr >= W - d3 - 2 || yt < d2 + 2 || yb >= H - d2 - 2) return NO;
  if (xr - xl < 180 || yb - yt < 36) return NO;

  int bx1 = xl + padCorner, bx2 = xr - padCorner;
  if (bx2 <= bx1 + 24) return NO;
  int hSamples = 0, topHits = 0, botHits = 0;
  for (int x = bx1; x <= bx2; x += 8) {
    hSamples++;
    const uint8_t *pt = buf + (yt * W + x) * 4;
    const uint8_t *ptOut = buf + ((yt - d2) * W + x) * 4;
    const uint8_t *ptIn = buf + ((yt + d2) * W + x) * 4;
    if (rgbDiff(pt, ptOut) >= 12 || rgbDiff(ptIn, ptOut) >= 14) topHits++;

    const uint8_t *pb = buf + (yb * W + x) * 4;
    const uint8_t *pbOut = buf + ((yb + d2) * W + x) * 4;
    const uint8_t *pbIn = buf + ((yb - d2) * W + x) * 4;
    if (rgbDiff(pb, pbOut) >= 12 || rgbDiff(pbIn, pbOut) >= 14) botHits++;
  }
  if (topHits < (int)(hSamples * 0.72) || botHits < (int)(hSamples * 0.72)) return NO;

  int sy1 = yt + 12, sy2 = (int)fmin(yb - 10, yt + 40);
  int vSamples = 0, lHits = 0, rHits = 0;
  for (int y = sy1; y <= sy2; y += 3) {
    vSamples++;
    const uint8_t *pl = buf + (y * W + xl) * 4;
    const uint8_t *plOut = buf + (y * W + (xl - d3)) * 4;
    const uint8_t *plIn = buf + (y * W + (xl + d3)) * 4;
    if (rgbDiff(pl, plOut) >= 12 || rgbDiff(plIn, plOut) >= 14) lHits++;

    const uint8_t *pr = buf + (y * W + xr) * 4;
    const uint8_t *prOut = buf + (y * W + (xr + d3)) * 4;
    const uint8_t *prIn = buf + (y * W + (xr - d3)) * 4;
    if (rgbDiff(pr, prOut) >= 12 || rgbDiff(prIn, prOut) >= 14) rHits++;
  }
  return vSamples >= 4 && lHits >= (int)(vSamples * 0.65) && rHits >= (int)(vSamples * 0.65);
}

static BOOL findComposerCardViaWindowImage(CGWindowID winId,
                                           CGRect winCg,
                                           CGFloat excludeRightW,
                                           uint8_t **ioBuf,
                                           size_t *ioBufCap,
                                           CGRect *ioPrevPx,
                                           CGRect *outCardCg) {
  if (winId == 0 || winCg.size.width < 400 || winCg.size.height < 300) return NO;
  if (@available(macOS 10.15, *)) {
    if (!CGPreflightScreenCaptureAccess()) return NO;
  }

  int stripH = (int)fmin(280.0, round(winCg.size.height * 0.36));
  CGRect stripCg = CGRectMake(winCg.origin.x, NSMaxY(winCg) - stripH, winCg.size.width, stripH);
  CGImageRef img = CGWindowListCreateImage(stripCg,
                                           kCGWindowListOptionIncludingWindow,
                                           winId,
                                           kCGWindowImageNominalResolution | kCGWindowImageBoundsIgnoreFraming);
  if (!img) return NO;

  int W = (int)CGImageGetWidth(img);
  int H = (int)CGImageGetHeight(img);
  if (W < 360 || H < 80) {
    CGImageRelease(img);
    return NO;
  }

  size_t needed = (size_t)W * (size_t)H * 4;
  if (*ioBufCap < needed || !*ioBuf) {
    uint8_t *nb = (uint8_t *)realloc(*ioBuf, needed);
    if (!nb) {
      CGImageRelease(img);
      return NO;
    }
    *ioBuf = nb;
    *ioBufCap = needed;
  }

  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx = CGBitmapContextCreate(*ioBuf, W, H, 8, W * 4, cs,
                                           kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGColorSpaceRelease(cs);
  if (!ctx) {
    CGImageRelease(img);
    return NO;
  }
  CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), img);
  CGContextRelease(ctx);
  CGImageRelease(img);

  const uint8_t *buf = *ioBuf;
  CGFloat scaleX = (CGFloat)W / winCg.size.width;
  CGFloat scaleY = (CGFloat)H / stripCg.size.height;
  int padCorner = (int)round(16.0 * scaleX);
  int d2 = (int)fmax(2.0, round(2.0 * scaleY));
  int d3 = (int)fmax(3.0, round(3.0 * scaleX));

  // Fast 5-microsecond verification if composer card has not moved since previous scan!
  if (ioPrevPx && ioPrevPx->size.width > 0 && verifyPrevCardPx(buf, W, H, *ioPrevPx, padCorner, d2, d3)) {
    *outCardCg = CGRectMake(stripCg.origin.x + round(ioPrevPx->origin.x / scaleX),
                            stripCg.origin.y + round(ioPrevPx->origin.y / scaleY),
                            round(ioPrevPx->size.width / scaleX),
                            round(ioPrevPx->size.height / scaleY));
    return YES;
  }

  int maxSearchX = W - 8;
  if (excludeRightW > 80.0 && excludeRightW < winCg.size.width - 300.0) {
    maxSearchX = (int)fmin((double)maxSearchX, round((winCg.size.width - excludeRightW + 4.0) * scaleX));
  }

  int minCardW = (int)round(220.0 * scaleX);
  int maxCardW = (int)round(960.0 * scaleX);
  int minCardH = (int)round(42.0 * scaleY);

  double bestScore = -1e9;
  CGRect bestPx = CGRectZero;

  for (int y = d2 + 2; y < H - minCardH - d2; y++) {
    if (bestScore > 0 && abs(y - (int)bestPx.origin.y) <= 2) continue;

    int runStart = -1;
    int gap = 0;
    for (int x = 8; x <= maxSearchX; x += 4) {
      const uint8_t *pCur = buf + (y * W + x) * 4;
      const uint8_t *pAbove = buf + ((y - d2) * W + x) * 4;
      const uint8_t *pBelow = buf + ((y + d2) * W + x) * 4;
      int e = rgbDiff(pCur, pAbove);
      int e2 = rgbDiff(pBelow, pAbove);
      BOOL isEdge = (e >= 12 || e2 >= 14);

      if (isEdge) {
        if (runStart < 0) runStart = x;
        gap = 0;
      } else if (runStart >= 0) {
        gap += 4;
        if (gap > (int)round(8.0 * scaleX) || x + 4 > maxSearchX) {
          int runEnd = x - gap;
          int runW = runEnd - runStart;
          if (runW >= minCardW - padCorner * 2 && runW <= maxCardW) {
            int sideY1 = y + (int)round(12.0 * scaleY);
            int sideY2 = (int)fmin(H - 6, y + (int)round(40.0 * scaleY));
            if (sideY2 > sideY1 + 8) {
              int bestXL = -1, bestLHits = 0;
              int xlMin = (int)fmax(d3 + 2, runStart - padCorner - 4);
              int xlMax = (int)fmin(maxSearchX - 20, runStart + (int)round(6.0 * scaleX));
              for (int cx = xlMin; cx <= xlMax; cx++) {
                int hits = 0;
                for (int sy = sideY1; sy <= sideY2; sy += 2) {
                  const uint8_t *pc = buf + (sy * W + cx) * 4;
                  const uint8_t *pl = buf + (sy * W + (cx - d3)) * 4;
                  const uint8_t *pr = buf + (sy * W + (cx + d3)) * 4;
                  if (rgbDiff(pc, pl) >= 12 || rgbDiff(pr, pl) >= 14) hits++;
                }
                if (hits > bestLHits) { bestLHits = hits; bestXL = cx; }
              }

              int bestXR = -1, bestRHits = 0;
              int xrMin = (int)fmax(bestXL + minCardW, runEnd - (int)round(6.0 * scaleX));
              int xrMax = (int)fmin(maxSearchX - d3 - 1, runEnd + padCorner + 4);
              for (int cx = xrMax; cx >= xrMin; cx--) {
                int hits = 0;
                for (int sy = sideY1; sy <= sideY2; sy += 2) {
                  const uint8_t *pc = buf + (sy * W + cx) * 4;
                  const uint8_t *pr = buf + (sy * W + (cx + d3)) * 4;
                  const uint8_t *pl = buf + (sy * W + (cx - d3)) * 4;
                  if (rgbDiff(pc, pr) >= 12 || rgbDiff(pl, pr) >= 14) hits++;
                }
                if (hits > bestRHits) { bestRHits = hits; bestXR = cx; }
              }

              int sideSamples = (sideY2 - sideY1) / 2 + 1;
              if (bestXL > 0 && bestXR > bestXL + minCardW && (bestXR - bestXL) <= maxCardW &&
                  bestLHits >= (int)(sideSamples * 0.65) && bestRHits >= (int)(sideSamples * 0.65)) {
                int bestYB = -1;
                double bestBotRatio = 0;
                int bx1 = bestXL + padCorner;
                int bx2 = bestXR - padCorner;
                int bSamples = (bx2 - bx1) / 6 + 1;
                if (bSamples >= 10) {
                  for (int by = H - d2 - 2; by >= y + minCardH; by--) {
                    int bHits = 0;
                    for (int bx = bx1; bx <= bx2; bx += 6) {
                      const uint8_t *pB = buf + (by * W + bx) * 4;
                      const uint8_t *pOut = buf + ((by + d2) * W + bx) * 4;
                      const uint8_t *pIn = buf + ((by - d2) * W + bx) * 4;
                      if (rgbDiff(pB, pOut) >= 12 || rgbDiff(pIn, pOut) >= 14) bHits++;
                    }
                    double ratio = (double)bHits / (double)bSamples;
                    if (ratio >= 0.72 && ratio > bestBotRatio) {
                      bestBotRatio = ratio;
                      bestYB = by;
                      if (ratio >= 0.90) break;
                    }
                  }
                }

                if (bestYB > 0) {
                  int midY = (y + bestYB) / 2;
                  const uint8_t *outL = buf + (midY * W + (int)fmax(1, bestXL - d3 - 2)) * 4;
                  const uint8_t *outR = buf + (midY * W + (int)fmin(W - 2, bestXR + d3 + 2)) * 4;
                  int marginDiff = rgbDiff(outL, outR);
                  if (marginDiff <= 28) {
                    double distBotPts = (double)(H - bestYB) / scaleY;
                    if (distBotPts >= 4.0 && distBotPts <= 72.0) {
                      double cardWPts = (double)(bestXR - bestXL) / scaleX;
                      double score = 1000.0 + bestBotRatio * 200.0 - fabs(distBotPts - 20.0) * 3.0 + fmin(220.0, cardWPts * 0.25) - marginDiff * 2.0;
                      if (score > bestScore) {
                        bestScore = score;
                        bestPx = CGRectMake(bestXL, y, bestXR - bestXL, bestYB - y);
                      }
                    }
                  }
                }
              }
            }
          }
          runStart = -1;
          gap = 0;
        }
      }
    }
  }

  if (bestScore > 0) {
    if (ioPrevPx) *ioPrevPx = bestPx;
    *outCardCg = CGRectMake(stripCg.origin.x + round(bestPx.origin.x / scaleX),
                            stripCg.origin.y + round(bestPx.origin.y / scaleY),
                            round(bestPx.size.width / scaleX),
                            round(bestPx.size.height / scaleY));
    return YES;
  }
  return NO;
}

static BOOL isAntigravityApp(NSRunningApplication *app) {
  if (!app) return NO;
  NSString *bundle = (app.bundleIdentifier ?: @"").lowercaseString;
  NSString *name = (app.localizedName ?: @"").lowercaseString;
  NSString *path = (app.bundleURL.path ?: @"").lowercaseString;
  if ([bundle containsString:@"token-speed-hud"] || [name containsString:@"helper"] || [bundle containsString:@".helper"]) {
    return NO;
  }
  return ([bundle containsString:@"antigravity"] ||
          [name isEqualToString:@"antigravity"] ||
          [path hasSuffix:@"/antigravity.app"]);
}

- (BOOL)findActiveAntigravityBounds:(NSRect *)outCocoaRect
                             outPid:(pid_t *)outPid
                           outWinId:(CGWindowID *)outWinId
                           outWinCg:(CGRect *)outWinCg
                        outPrimaryH:(CGFloat *)outPrimaryH
                    outAgyFrontmost:(BOOL *)outAgyFrontmost
                     outFrontRectsCg:(NSMutableArray<NSValue *> *)frontRectsCg {
  NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
  BOOL agyFront = isAntigravityApp(front);

  double nowMs = [[NSDate date] timeIntervalSince1970] * 1000.0;
  double winCacheTtlMs = agyFront ? 240.0 : 480.0;
  if (_lastWinInfoQueryMs > 0 && (nowMs - _lastWinInfoQueryMs < winCacheTtlMs) && agyFront == _cachedAgyFront) {
    if (!_cachedWinFound) return NO;
    *outCocoaRect = _cachedWinCocoaRect;
    if (outPid) *outPid = _cachedWinPid;
    if (outWinId) *outWinId = _cachedWinId;
    if (outWinCg) *outWinCg = _cachedWinCg;
    if (outPrimaryH) *outPrimaryH = _cachedPrimaryH;
    if (outAgyFrontmost) *outAgyFrontmost = _cachedAgyFront;
    if (frontRectsCg && _cachedFrontRectsCg) [frontRectsCg addObjectsFromArray:_cachedFrontRectsCg];
    return YES;
  }
  _lastWinInfoQueryMs = nowMs;
  _cachedAgyFront = agyFront;

  NSMutableSet<NSNumber *> *agyPids = [NSMutableSet set];
  if (agyFront && front) {
    [agyPids addObject:@(front.processIdentifier)];
  } else {
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
      if (!app.terminated && !app.hidden && isAntigravityApp(app)) {
        [agyPids addObject:@(app.processIdentifier)];
      }
    }
  }
  if (agyPids.count == 0) {
    _cachedWinFound = NO;
    return NO;
  }

  CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
  if (!list) {
    _cachedWinFound = NO;
    return NO;
  }

  pid_t selfPid = getpid();
  BOOL found = NO;
  CGRect bestCg = CGRectZero;
  pid_t bestPid = 0;
  CGWindowID bestWinId = 0;
  if (!_cachedFrontRectsCg) _cachedFrontRectsCg = [NSMutableArray array];
  [_cachedFrontRectsCg removeAllObjects];

  for (NSDictionary *w in (__bridge NSArray *)list) {
    pid_t pid = [w[(id)kCGWindowOwnerPID] intValue];
    if (pid == selfPid) continue;
    int layer = [w[(id)kCGWindowLayer] intValue];
    double alpha = w[(id)kCGWindowAlpha] ? [w[(id)kCGWindowAlpha] doubleValue] : 1.0;
    if (alpha < 0.05) continue;

    CGRect bounds = CGRectZero;
    if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &bounds)) continue;

    if (layer == 0 && [agyPids containsObject:@(pid)] && bounds.size.width >= 460 && bounds.size.height >= 300) {
      bestCg = bounds;
      bestPid = pid;
      bestWinId = (CGWindowID)[w[(id)kCGWindowNumber] unsignedIntValue];
      found = YES;
      break;
    }

    // Record visible windows situated IN FRONT OF Antigravity in Z-order
    if (layer >= 0 && layer <= 25 && bounds.size.width >= 80 && bounds.size.height >= 50) {
      [_cachedFrontRectsCg addObject:[NSValue valueWithBytes:&bounds objCType:@encode(CGRect)]];
    }
  }
  CFRelease(list);

  if (!found) {
    _cachedWinFound = NO;
    return NO;
  }

  NSScreen *primary = NSScreen.screens.firstObject;
  CGFloat primaryH = primary ? primary.frame.size.height : 1080.0;
  CGFloat cocoaY = primaryH - (bestCg.origin.y + bestCg.size.height);
  _cachedWinFound = YES;
  _cachedWinCocoaRect = NSMakeRect(bestCg.origin.x, cocoaY, bestCg.size.width, bestCg.size.height);
  _cachedWinPid = bestPid;
  _cachedWinId = bestWinId;
  _cachedWinCg = bestCg;
  _cachedPrimaryH = primaryH;

  *outCocoaRect = _cachedWinCocoaRect;
  if (outPid) *outPid = bestPid;
  if (outWinId) *outWinId = bestWinId;
  if (outWinCg) *outWinCg = bestCg;
  if (outPrimaryH) *outPrimaryH = primaryH;
  if (outAgyFrontmost) *outAgyFrontmost = agyFront;
  if (frontRectsCg) [frontRectsCg addObjectsFromArray:_cachedFrontRectsCg];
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
  pid_t agyPid = 0;
  CGWindowID agyWinId = 0;
  CGRect winCg = CGRectZero;
  CGFloat primaryH = 1080.0;
  BOOL agyFrontmost = NO;
  NSMutableArray<NSValue *> *frontRectsCg = [NSMutableArray array];

  if (![self findActiveAntigravityBounds:&winRect
                                  outPid:&agyPid
                                outWinId:&agyWinId
                                outWinCg:&winCg
                             outPrimaryH:&primaryH
                         outAgyFrontmost:&agyFrontmost
                          outFrontRectsCg:frontRectsCg]) {
    if (_appVisible) {
      [_panel orderOut:nil];
      _appVisible = NO;
    }
    return;
  }

  if (!_isDragging) {
    BOOL snapPermNow = [self hasPrecisionSnapPermission];
    NSRect composerRect = NSZeroRect;
    BOOL wantInputAnchor = ([_anchorPreset isEqualToString:@"above_input"] || [_anchorPreset isEqualToString:@"center"]);
    BOOL hasExactComposer = NO;

    if (wantInputAnchor) {
      // 1. Fast Window-Image 4-Side Composer Card Detector (works even when Electron disables renderer AX!)
      double nowMs = [[NSDate date] timeIntervalSince1970] * 1000.0;
      double imgScanInterval = agyFrontmost ? 280.0 : 650.0;
      if (_hasCachedImgComposer && (nowMs - _lastImgScanMs < imgScanInterval)) {
        composerRect = _cachedImgComposerRect;
        hasExactComposer = YES;
      } else if (nowMs - _lastImgScanMs >= imgScanInterval) {
        _lastImgScanMs = nowMs;
        CGRect cardCg = CGRectZero;
        if (findComposerCardViaWindowImage(agyWinId, winCg, _auxPaneWidth, &_imgScanBuf, &_imgScanBufCap, &_prevDetectedPx, &cardCg)) {
          CGFloat cy = primaryH - (cardCg.origin.y + cardCg.size.height);
          composerRect = NSMakeRect(cardCg.origin.x, cy, cardCg.size.width, cardCg.size.height);
          _cachedImgComposerRect = composerRect;
          _hasCachedImgComposer = YES;
          hasExactComposer = YES;
        } else {
          _hasCachedImgComposer = NO;
        }
      }
      // 2. Fallback to AXUIElement if Screen Capture is not authorized yet
      if (!hasExactComposer) {
        hasExactComposer = [self findComposerCocoaRectViaAXForPid:agyPid winCg:winCg primaryH:primaryH outRect:&composerRect];
      }
    }
    _lastAxMatched = hasExactComposer;
    if (hasExactComposer) _lastMatchedComposerRect = composerRect;

    CGFloat leftSidebarEst = (winRect.size.width >= 1100.0) ? 250.0 : 0.0;
    CGFloat rightAuxW = (_auxPaneWidth > 80.0 && _auxPaneWidth < winRect.size.width - 320.0) ? _auxPaneWidth : 0.0;
    CGFloat chatLeft = winRect.origin.x + leftSidebarEst;
    CGFloat chatRight = winRect.origin.x + winRect.size.width - rightAuxW;
    CGFloat chatW = fmax(260.0, chatRight - chatLeft);

    CGFloat newAvailW = 0;
    if (hasExactComposer) {
      newAvailW = composerRect.size.width;
    } else if ([_anchorPreset isEqualToString:@"right"]) {
      newAvailW = winRect.size.width - 28.0;
    } else {
      newAvailW = fmin(780.0, chatW - 28.0);
    }

    if (fabs(newAvailW - _availContainerWidth) >= 6.0 || snapPermNow != _lastAxTrusted) {
      _availContainerWidth = newAvailW;
      _lastAxTrusted = snapPermNow;
      [self refreshCanvas];
    }

    NSSize panelSize = _panel.frame.size;
    CGFloat defaultX = 0;
    CGFloat defaultY = 0;
    CGFloat clampMinX = winRect.origin.x + 4.0;
    CGFloat clampMaxX = winRect.origin.x + winRect.size.width - panelSize.width - 4.0;

    if (hasExactComposer) {
      // Exact 1px real-time tracking of Antigravity's actual Input Box!
      defaultX = composerRect.origin.x + (composerRect.size.width - panelSize.width) * 0.5;
      if ([_anchorPreset isEqualToString:@"above_input"]) {
        defaultY = NSMaxY(composerRect) - kPadY; // Flush on top border of input box
      } else {
        defaultY = fmax(winRect.origin.y + 1.0, composerRect.origin.y - panelSize.height + kPadY);
      }
      clampMinX = composerRect.origin.x - 12.0;
      clampMaxX = NSMaxX(composerRect) - panelSize.width + 12.0;
    } else {
      // Fallback geometry using Sidecar-reported Right Aux Pane width
      defaultX = chatLeft + (chatW - panelSize.width) * 0.5;
      defaultY = winRect.origin.y + 108.0;
      clampMinX = chatLeft + 4.0;
      clampMaxX = chatRight - panelSize.width - 4.0;

      if ([_anchorPreset isEqualToString:@"center"]) {
        defaultY = winRect.origin.y + 3.0;
      } else if ([_anchorPreset isEqualToString:@"right"]) {
        defaultX = winRect.origin.x + winRect.size.width - panelSize.width - 14.0;
        defaultY = winRect.origin.y + 8.0;
        clampMinX = winRect.origin.x + 4.0;
        clampMaxX = winRect.origin.x + winRect.size.width - panelSize.width - 4.0;
      }
    }

    _lastAnchorX = defaultX;
    _lastAnchorY = defaultY;

    CGFloat targetX = defaultX + _offsetX;
    CGFloat targetY = defaultY + _offsetY;

    // Auto-pull stale manual offset back onto the Composer/Chat Column when split-screen or pane toggles shift layout!
    if (clampMaxX >= clampMinX) {
      CGFloat pulledX = fmax(clampMinX, fmin(clampMaxX, targetX));
      if (fabs(pulledX - targetX) >= 2.0) {
        targetX = pulledX;
        _offsetX = targetX - defaultX;
      }
    }

    CGFloat minX = winRect.origin.x + 4.0;
    CGFloat maxX = winRect.origin.x + winRect.size.width - panelSize.width - 4.0;
    CGFloat minY = winRect.origin.y + 0.0;
    CGFloat maxY = winRect.origin.y + winRect.size.height - panelSize.height - 4.0;
    if (maxX >= minX) targetX = round(fmax(minX, fmin(maxX, targetX)));
    if (maxY >= minY) targetY = round(fmax(minY, fmin(maxY, targetY)));

    NSPoint cur = _panel.frame.origin;
    if (fabs(cur.x - targetX) >= 1.0 || fabs(cur.y - targetY) >= 1.0) {
      [_panel setFrameOrigin:NSMakePoint(targetX, targetY)];
    }

    // Window-relative Z-order: stay live in Split View / dual monitors, but sit naturally BEHIND overlapping windows!
    CGRect hudCg = CGRectMake(targetX, primaryH - (targetY + panelSize.height), panelSize.width, panelSize.height);
    BOOL occludedByFront = NO;
    for (NSValue *val in frontRectsCg) {
      CGRect fr = CGRectZero;
      [val getValue:&fr];
      if (CGRectIntersectsRect(fr, hudCg)) {
        occludedByFront = YES;
        break;
      }
    }

    if (agyFrontmost && !occludedByFront) {
      if (_panel.level != NSFloatingWindowLevel || !_appVisible) {
        _panel.level = NSFloatingWindowLevel;
        [_panel orderFrontRegardless];
      }
    } else {
      if (_panel.level != NSNormalWindowLevel) {
        _panel.level = NSNormalWindowLevel;
      }
      if (agyWinId > 0) {
        [_panel orderWindow:NSWindowAbove relativeTo:(NSInteger)agyWinId];
      }
    }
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
  _canvas.showAxPill = (![self hasPrecisionSnapPermission] && !_hideAxHint);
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

  // Auto-fit detailLevel down (2 -> 1 -> 0) when left/right panes narrow the Chat Input Box!
  NSInteger targetLevel = [self detailLevelForStyle];
  _canvas.detailLevel = targetLevel;
  CGFloat desiredW = [_canvas preferredWindowWidth];
  if (_availContainerWidth > 180.0) {
    while (_canvas.detailLevel > 0 && desiredW > _availContainerWidth + 6.0) {
      _canvas.detailLevel -= 1;
      desiredW = [_canvas preferredWindowWidth];
    }
  }

  CGFloat desiredH = [_canvas preferredWindowHeight];
  NSRect cur = _panel.frame;
  if (fabs(cur.size.width - desiredW) >= 1.5 || fabs(cur.size.height - desiredH) >= 1.0) {
    CGFloat centerX = cur.origin.x + cur.size.width * 0.5;
    cur.size.width = desiredW;
    cur.size.height = desiredH;
    cur.origin.x = round(centerX - desiredW * 0.5);
    [_panel setFrame:cur display:YES];
  }
  [_canvas setNeedsDisplay:YES];
}

- (void)onAnimTick {
  if (_appVisible && _isRunning && _startedAtMs > 0) {
    _canvas.pulsePhase += 0.30;
    double nowMs = [[NSDate date] timeIntervalSince1970] * 1000.0 + _serverOffsetMs;
    double elapsedSec = fmax(0.0, (nowMs - _startedAtMs) / 1000.0);
    NSString *nextTimer = (elapsedSec < 60.0)
        ? [NSString stringWithFormat:@"%.1fs", elapsedSec]
        : [self fmtDurMs:elapsedSec * 1000.0];
    // Width only changes when timer crosses 9.9s -> 10.0s or 59.9s -> 1m00s!
    NSUInteger oldLen = (_canvas.liveTimerText ?: @"").length;
    _canvas.liveTimerText = nextTimer;
    if (nextTimer.length != oldLen) {
      [self refreshCanvas];
    } else {
      [_canvas setNeedsDisplay:YES];
    }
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
  int axFlag = [self hasPrecisionSnapPermission] ? 1 : 0;
  int axMatchFlag = _lastAxMatched ? 1 : 0;
  int cw = (int)round(_lastMatchedComposerRect.size.width);
  int cx = (int)round(_lastMatchedComposerRect.origin.x);
  int cy = (int)round(_lastMatchedComposerRect.origin.y);
  NSString *urlStr = [NSString stringWithFormat:@"http://127.0.0.1:%d/api/hud-data?axTrusted=%d&axMatched=%d&comp=%d,%d,%d",
                                                self.port, axFlag, axMatchFlag, cx, cy, cw];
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
      if (json[@"hideAxHint"] != nil) s->_hideAxHint = [json[@"hideAxHint"] boolValue];
      if ([json[@"themeMode"] isKindOfClass:[NSString class]]) s->_themeMode = json[@"themeMode"];
      if ([json[@"hostTheme"] isKindOfClass:[NSString class]]) s->_hostTheme = json[@"hostTheme"];
      if ([json[@"hudStyle"] isKindOfClass:[NSString class]]) s->_hudStyle = json[@"hudStyle"];
      if ([json[@"surfaceStyle"] isKindOfClass:[NSString class]]) s->_surfaceStyle = json[@"surfaceStyle"];
      if ([json[@"sizeMode"] isKindOfClass:[NSString class]]) s->_sizeMode = json[@"sizeMode"];
      if ([json[@"anchorPreset"] isKindOfClass:[NSString class]]) s->_anchorPreset = json[@"anchorPreset"];
      if ([json[@"auxPaneWidth"] isKindOfClass:[NSNumber class]]) s->_auxPaneWidth = [json[@"auxPaneWidth"] doubleValue];

      if (json[@"resetSeq"] != nil) {
        NSInteger seq = [json[@"resetSeq"] integerValue];
        if (s->_lastResetSeq >= 0 && seq != s->_lastResetSeq) {
          s->_offsetX = 0;
          s->_offsetY = 0;
        }
        s->_lastResetSeq = seq;
      }

      if (json[@"promptAxSeq"] != nil) {
        NSInteger pseq = [json[@"promptAxSeq"] integerValue];
        if (s->_lastPromptAxSeq >= 0 && pseq != s->_lastPromptAxSeq) {
          [s requestAxPermissionAction];
        }
        s->_lastPromptAxSeq = pseq;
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

static int probeAntigravityAx(void) {
  BOOL scOk = NO;
  if (@available(macOS 10.15, *)) scOk = CGPreflightScreenCaptureAccess();
  printf("AXIsProcessTrusted=%d ScreenCaptureAccess=%d\n", AXIsProcessTrusted() ? 1 : 0, scOk ? 1 : 0);

  CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
  if (list) {
    for (NSDictionary *w in (__bridge NSArray *)list) {
      NSString *owner = (w[(id)kCGWindowOwnerName] ?: @"");
      int layer = [w[(id)kCGWindowLayer] intValue];
      if (layer == 0 && [owner.lowercaseString isEqualToString:@"antigravity"]) {
        CGWindowID wid = (CGWindowID)[w[(id)kCGWindowNumber] unsignedIntValue];
        CGRect wb = CGRectZero;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &wb);
        uint8_t *buf = NULL;
        size_t cap = 0;
        CGRect card = CGRectZero;
        CGRect prevPx = CGRectZero;
        double t0 = [[NSDate date] timeIntervalSince1970] * 1000.0;
        BOOL ok = findComposerCardViaWindowImage(wid, wb, 0, &buf, &cap, &prevPx, &card);
        double dt = [[NSDate date] timeIntervalSince1970] * 1000.0 - t0;
        double t1 = [[NSDate date] timeIntervalSince1970] * 1000.0;
        BOOL ok2 = findComposerCardViaWindowImage(wid, wb, 0, &buf, &cap, &prevPx, &card);
        double dt2 = [[NSDate date] timeIntervalSince1970] * 1000.0 - t1;
        if (buf) free(buf);
        printf("WindowImage scan winId=%u (%.0f,%.0f %.0fx%.0f): matched=%d/%d card=(%.0f,%.0f %.0fx%.0f) cold=%.2fms warm=%.2fms\n",
               wid, wb.origin.x, wb.origin.y, wb.size.width, wb.size.height,
               ok ? 1 : 0, ok2 ? 1 : 0, card.origin.x, card.origin.y, card.size.width, card.size.height, dt, dt2);
      }
    }
    CFRelease(list);
  }
  return 0;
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
      } else if ([arg isEqualToString:@"--probe-ax"]) {
        return probeAntigravityAx();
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
