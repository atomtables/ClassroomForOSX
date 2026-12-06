//
//  GCCachedImageView.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 18/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Cocoa/Cocoa.h>

@interface GCCachedImageView : NSImageView

@property (nonatomic, copy) NSString* imageUrl;

@end

@interface GCCachedFillImageView : GCCachedImageView

@end