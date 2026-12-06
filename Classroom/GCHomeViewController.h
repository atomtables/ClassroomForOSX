//
//  GCHomeViewController.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 15/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Cocoa/Cocoa.h>

@interface GCHomeViewController : NSViewController <NSTableViewDataSource, NSTableViewDelegate>

@property (weak) id parent;
@property (weak) IBOutlet NSBox* box;

@end

@interface GCCourseTableCellView: NSTableCellView


@end