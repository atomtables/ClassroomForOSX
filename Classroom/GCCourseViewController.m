//
//  GCCourseViewController.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 16/10/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCCourseViewController.h"
#import "GCDataManager.h"
#import "GCCourse.h"
#import "GCAnnouncement.h"
#import "GCAnnouncementInfoWindowController.h"

// claude magic???
static void* GCAnnouncementsContext = &GCAnnouncementsContext;

@interface GCCourseViewController ()

@property (strong, readwrite, nonatomic) NSArray* courseAnnouncements;

@end

@implementation GCCourseViewController {
    NSMutableArray* announcementWindowControllers;
}

- (id)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil
{
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
    }
    return self;
}

- (void)invalidateAllCourses {
    NSArray* arr = [announcementWindowControllers copy];
    for (GCAnnouncementInfoWindowController* c in arr) {
        // this should take care of everything
        [c close];
    }
}

- (void)loadView {
    [super loadView];
    announcementWindowControllers = [NSMutableArray array];
    [self.announcementsTableView setTarget:self];
    [self.announcementsTableView setDoubleAction:@selector(announcementDoubleClicked:)];
}

NSString* announcements(NSString* item) {
    return [NSString stringWithFormat:@"announcements.%@", item];
}

- (void)dealloc {
    [self invalidateAllCourses];
    if (_course) [[GCDataManager shared] removeObserver:self forKeyPath:announcements(_course.id)];
}

// ran every time a new course is set
- (void)setCourse:(GCCourse *)course {
    if (_course) [[GCDataManager shared] removeObserver:self forKeyPath:announcements(_course.id)];
    
    _course = course;
    
    [[GCDataManager shared] addObserver:self forKeyPath:announcements(course.id) options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew context:GCAnnouncementsContext];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context == GCAnnouncementsContext) {
        id value = change[NSKeyValueChangeNewKey];
        self.courseAnnouncements = [value isKindOfClass:[NSArray class]] ? value : @[];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (IBAction)announcementDoubleClicked:(id)sender {
    NSInteger row = [self.announcementsTableView clickedRow];
    NSArray* shown = [self.announcementsController arrangedObjects];
    GCAnnouncement* announcement = shown[row];
    
    // show ts window
    for (GCAnnouncementInfoWindowController* existing in announcementWindowControllers)
        if (existing.announcement == announcement) { [existing showWindow:self]; return; }
    
    // or just end it
    GCAnnouncementInfoWindowController* wc = [[GCAnnouncementInfoWindowController alloc] initWithAnnouncement:announcement];
    [announcementWindowControllers addObject:wc];
    
    // dereference window rahhhhhh
    __block id token = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification object:wc.window queue:[NSOperationQueue mainQueue]usingBlock:^(NSNotification *note) {
        [[NSNotificationCenter defaultCenter] removeObserver:token];
        token = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [announcementWindowControllers removeObject:wc];
        });
    }];
    
    [wc showWindow:self];
}

- (CGFloat)tableView:(NSTableView *)tableView sizeToFitWidthOfColumn:(NSInteger)column {
    NSTableColumn *tableColumn = tableView.tableColumns[column];
    
    // 1. Start with the minimum width needed to display the column header title
    CGFloat maxWidth = [tableColumn.headerCell cellSize].width;
    
    // 2. Measure visible rows (plus a small buffer) for fast performance
    NSRange visibleRows = [tableView rowsInRect:tableView.visibleRect];
    NSInteger startRow = MAX(0, (NSInteger)visibleRows.location - 10);
    NSInteger endRow = MIN(tableView.numberOfRows, (NSInteger)NSMaxRange(visibleRows) + 10);
    for (NSInteger row = startRow; row < endRow; row++) {
         NSTableCellView *cellView = [tableView viewAtColumn:column row:row makeIfNecessary:YES];
         CGFloat textWidth = cellView.fittingSize.width + 24;
        
        if (textWidth > maxWidth) {
            maxWidth = textWidth;
        }
    }
    
    // 3. Add padding for cell margins and respect column min/max bounds
    CGFloat padding = 12.0;
    CGFloat finalWidth = maxWidth + padding;
    
    return MAX(tableColumn.minWidth, MIN(tableColumn.maxWidth, finalWidth));
}

@end
