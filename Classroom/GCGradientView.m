//
//  GCGradientView.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 24/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCGradientView.h"

@implementation GCGradientView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {

    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:self.startColor forKey:@"startColor"];
    [coder encodeDouble:self.startPos forKey:@"startPos"];
    [coder encodeObject:self.endColor forKey:@"endColor"];
    [coder encodeDouble:self.endPos forKey:@"endPos"];
    [coder encodeDouble:self.angle forKey:@"angle"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        _startColor = [coder decodeObjectForKey:@"startColor"];
        _startPos = [coder decodeDoubleForKey:@"startPos"];
        _endColor = [coder decodeObjectForKey:@"endColor"];
        _startPos = [coder decodeDoubleForKey:@"endPos"];
        _angle = [coder decodeDoubleForKey:@"angle"];
    }
    return self;
}

- (void)awakeFromNib {
    [super awakeFromNib];
    NSLog(@"awakeFromNib: start color %@ pos %f end color %@ pos %f angle %f",
          self.startColor, self.startPos, self.endColor, self.endPos, self.angle);
    [self setNeedsDisplay:YES];
}

- (void)setStartColor:(NSColor *)startColor {
    _startColor = startColor;
    [self setNeedsDisplay:YES];
}

- (void)setEndColor:(NSColor *)endColor {
    _endColor = endColor;
    [self setNeedsDisplay:YES];
}

- (void)setAngle:(CGFloat)angle {
    _angle = angle;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    
    if ([self.startColor isKindOfClass:[NSColor class]] &&
        [self.endColor isKindOfClass:[NSColor class]]) {
        
        CGFloat locations[2] = { self.startPos, self.endPos };
        NSGradient *gradient = [[NSGradient alloc] initWithColors:@[self.startColor, self.endColor]
                                                      atLocations:locations
                                                       colorSpace:[NSColorSpace genericRGBColorSpace]];
        [gradient drawInRect:self.bounds angle:self.angle];
    }
}

@end

