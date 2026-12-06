//
//  GCCachedImageView.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 18/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCCachedImageView.h"
#import "GCImageCache.h"

@implementation GCCachedImageView

+ (void)initialize {
    if (self == [GCCachedImageView class]) {
        [self exposeBinding:@"imageUrl"];
    }
}

- (void)dealloc {
    [self unbind:@"imageUrl"];
}

- (void)bind:(NSString *)binding
    toObject:(id)observable
 withKeyPath:(NSString *)keyPath
     options:(NSDictionary *)options {
    if ([binding isEqualToString:NSValueURLBinding]) {
        [super bind:@"imageUrl" toObject:observable withKeyPath:keyPath options:options];
    } else {
        [super bind:binding toObject:observable withKeyPath:keyPath options:options];
    }
}

- (void)unbind:(NSString *)binding {
    if ([binding isEqualToString:NSValueURLBinding]) {
        [super unbind:@"imageUrl"];
    } else {
        [super unbind:binding];
    }
}


- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
}

- (void)setImageUrl:(NSString *)imageUrl {
    if (!imageUrl || [imageUrl isKindOfClass:[NSNull class]]) {
        self.image = [NSImage imageNamed:NSImageNameCaution];
    }
    
    NSString* requested;
    if (![imageUrl isEqualToString:(requested =_imageUrl)])
    [GCImageCache loadImageFromURL:[NSURL URLWithString:imageUrl] completion:^(NSImage* img, NSError* err){
        dispatch_async(dispatch_get_main_queue(), ^{
            if (err || !img) {
                self.image = [NSImage imageNamed:NSImageNameCaution];
            } else {
                self.image = img;
            }
        });
    }];
    _imageUrl = imageUrl;
}

@end

#import <QuartzCore/QuartzCore.h>

@implementation GCCachedFillImageView

- (NSBox *)gc_enclosingBox {
    NSView *v = self.superview;
    while (v && ![v isKindOfClass:[NSBox class]]) v = v.superview;
    return (NSBox *)v;
}

// Rounded rect of the box's inner edge (inside the border), in this view's coordinates.
- (NSBezierPath *)gc_clipPath {
    NSBox *box = [self gc_enclosingBox];
    NSRect bounds = self.bounds;
    if (!box) return [NSBezierPath bezierPathWithRect:bounds];
    
    CGFloat bw = box.borderWidth;
    NSRect inner = NSInsetRect(box.bounds, bw, bw);
    NSRect innerInSelf = [self convertRect:inner fromView:box];
    CGFloat r = MAX(0, box.cornerRadius - bw);
    
    NSBezierPath *boxPath = [NSBezierPath bezierPathWithRoundedRect:innerInSelf xRadius:r yRadius:r];
    NSBezierPath *viewPath = [NSBezierPath bezierPathWithRect:bounds];
    
    // Intersect: clip to our bounds first, then to the box's rounded inner edge.
    // Only the corners that actually touch the box get rounded.
    [NSGraphicsContext saveGraphicsState];
    [viewPath addClip];
    [boxPath addClip];
    // Capture the combined clip as the current clip; we reapply it in drawRect: instead.
    [NSGraphicsContext restoreGraphicsState];
    return boxPath;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSImage *image = self.image;
    if (!image) return;
    
    NSSize imgSize = image.size;
    NSRect bounds = self.bounds;
    if (imgSize.width <= 0 || imgSize.height <= 0) return;
    
    CGFloat scale = MAX(bounds.size.width / imgSize.width,
                        bounds.size.height / imgSize.height);
    NSSize scaled = NSMakeSize(imgSize.width * scale, imgSize.height * scale);
    NSRect dest = NSMakeRect(NSMidX(bounds) - scaled.width / 2.0,
                             NSMidY(bounds) - scaled.height / 2.0,
                             scaled.width, scaled.height);
    
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(bounds);
    [[self gc_clipPath] addClip];
    [image drawInRect:dest
             fromRect:NSZeroRect
            operation:NSCompositeSourceOver
             fraction:1.0
       respectFlipped:YES
                hints:@{NSImageHintInterpolation: @(NSImageInterpolationMedium)}];
    [NSGraphicsContext restoreGraphicsState];
}

- (BOOL)isOpaque { return NO; }

@end
