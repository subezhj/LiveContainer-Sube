//
//  ResizeHandleView.m
//  LiveContainer
//
//  Created by Duy Tran on 2/6/25.
//
#import "ResizeHandleView.h"

@implementation ResizeHandleView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.contentMode = UIViewContentModeRedraw;
    self.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    return self;
}
// Draw a small inset arc, leaving the entire view available for gestures.
- (void)drawRect:(CGRect)rect {
    CGFloat x = CGRectGetMaxX(self.bounds) - 6;
    CGFloat y = CGRectGetMaxY(self.bounds) - 6;
    UIBezierPath *arc = [UIBezierPath bezierPath];
    [arc moveToPoint:CGPointMake(x - 17, y)];
    [arc addCurveToPoint:CGPointMake(x, y - 17)
           controlPoint1:CGPointMake(x - 5, y)
           controlPoint2:CGPointMake(x, y - 5)];
    arc.lineCapStyle = kCGLineCapRound;
    arc.lineWidth = 5;
    [[UIColor.systemBackgroundColor colorWithAlphaComponent:0.55] setStroke];
    [arc stroke];
    arc.lineWidth = 3;
    [[UIColor.labelColor colorWithAlphaComponent:0.42] setStroke];
    [arc stroke];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) {
        [self setNeedsDisplay];
    }
}
@end
