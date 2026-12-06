//
//  GCHomeViewController.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 15/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCHomeViewController.h"
#import "GCDataManager.h"
#import "GCImageCache.h"
#import "GCMainWindow.h"

static NSString *const GCCourseRowPboardType = @"dev.atomtables.Classroom.courseRow";

@implementation GCCourseTableCellView: NSTableCellView
@end

@interface GCHomeViewController ()

@property (nonatomic, strong) NSArray* courses;

@end

@implementation GCHomeViewController {
}

- (id)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil
{
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        [[GCDataManager shared] addObserver:self
                                forKeyPath:@"courses"
                                   options:(NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew)
                                   context:nil];
    }
    return self;
}

- (void)dealloc {
    [[GCDataManager shared] removeObserver:self forKeyPath:@"courses"];
}

- (void)loadView {
    [super loadView];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if ([object isKindOfClass:[GCDataManager class]]) {
        if ([keyPath isEqualToString:@"courses"]) {
            NSArray *active = [[[GCDataManager shared] courses] filteredArrayUsingPredicate:
                               [NSPredicate predicateWithFormat:@"courseState == %d", kGCCourseStateActive]];
            self.courses = [active sortedArrayUsingComparator:^NSComparisonResult(GCCourse *a, GCCourse *b) {
                double p_a = a.orderTokenSortable.doubleValue, p_b = b.orderTokenSortable.doubleValue;
                BOOL o_a = p_a >= 0, o_b = p_b >= 0;
                if (o_a && o_b && p_a != p_b) return p_a < p_b ? NSOrderedAscending : NSOrderedDescending;
                if (o_a != o_b) return o_a ? NSOrderedAscending : NSOrderedDescending;
                return [a.name ?: @"" localizedCaseInsensitiveCompare:b.name ?: @""];
            }];
        };
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (IBAction)openClass:(id)sender {
    [[self parent] openClass:sender];
}

@end
