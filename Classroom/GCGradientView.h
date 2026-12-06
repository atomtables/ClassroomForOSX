//
//  GCGradientView.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 24/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Cocoa/Cocoa.h>

IB_DESIGNABLE
@interface GCGradientView : NSView

@property (nonatomic, strong) IBInspectable NSColor* startColor;
@property (nonatomic, assign) IBInspectable CGFloat startPos;
@property (nonatomic, strong) IBInspectable NSColor* endColor;
@property (nonatomic, assign) IBInspectable CGFloat endPos;
@property (nonatomic, assign) IBInspectable CGFloat angle;

@end