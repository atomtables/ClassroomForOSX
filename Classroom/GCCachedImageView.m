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
    
    if (![imageUrl isEqualToString:_imageUrl])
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
