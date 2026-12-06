//
//  GCAnnouncementInfoWindowController.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 17/10/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCAnnouncementInfoWindowController.h"
#import "GCImageCache.h"
#import "Models.h"
#import "GCUserProfile.h"

@interface GCAnnouncementCommentsResizer: NSObject <NSTableViewDelegate>
@property NSArrayController* commentsController;
@end

@implementation GCAnnouncementCommentsResizer {
    NSTableCellView *sizingCell;
}

- (CGFloat)tableView:(NSTableView *)tv heightOfRow:(NSInteger)row {
    if (!sizingCell) {
        sizingCell = [tv makeViewWithIdentifier:[tv.tableColumns[0] identifier] owner:self];
        
        NSTextField *l = sizingCell.textField;
        [[l cell] setWraps:YES];
        [[l cell] setScrollable:NO];
        // let the cell's width win over the text's natural width
        [l setContentCompressionResistancePriority:250
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    sizingCell.objectValue = [self.commentsController.arrangedObjects objectAtIndex:row];
    
    NSTextField *label = sizingCell.textField;
    CGFloat width = [tv.tableColumns[0] width];
    
    // pass 1: get the width the label really gets inside the cell
    label.preferredMaxLayoutWidth = 0;
    sizingCell.frame = NSMakeRect(0, 0, width, 100);
    [sizingCell layoutSubtreeIfNeeded];
    CGFloat labelWidth = NSWidth(label.frame);
    
    // pass 2: wrap at that width
    label.preferredMaxLayoutWidth = labelWidth;
    [label invalidateIntrinsicContentSize];
    [sizingCell layoutSubtreeIfNeeded];
    
    CGFloat textHeight = ceil([label.cell cellSizeForBounds:NSMakeRect(0, 0, labelWidth, CGFLOAT_MAX)].height);
    CGFloat overhead = 14;   // from your log: 31 total - 17 for one line
    CGFloat val = MAX(overhead + textHeight, 31);
    NSLog(@"row %ld: labelWidth %f text %f -> %f", (long)row, labelWidth, textHeight, val);
    return val;
}
@end

@implementation GCAnnouncementInfoWindowController {
    GCAnnouncementCommentsResizer* rs;
}

- (id)initWithAnnouncement:(GCAnnouncement *)announcement {
    self = [super initWithWindowNibName:@"GCAnnouncementInfoWindowController"];
    if (self) {
        _announcement = announcement;
        rs = [[GCAnnouncementCommentsResizer alloc] init];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contextChanged:)
                                                     name:NSManagedObjectContextObjectsDidChangeNotification object:announcement.managedObjectContext];
    }
    return self;
}

- (void)setCommentsController:(NSArrayController *)commentsController {
    [rs setCommentsController:commentsController];
    _commentsController = commentsController;
}

- (void)contextChanged:(NSNotification *)n {
    if ([n.userInfo[NSDeletedObjectsKey] containsObject:self.announcement]) self.announcement = nil;
}

- (void)windowDidLoad {
    [super windowDidLoad];
    [self resizeWindowToFitText];
    [self.commentsTableView setDelegate:rs];
//    [GCImageCache loadImageFromURL:[NSURL URLWithString:self.announcement.author.photoUrl] completion:^(NSImage* img, NSError* err){
//        if (err || !img) {
//            self.pfp.image = [NSImage imageNamed:NSImageNameCaution];
//        } else {
//            self.pfp.image = img;
//        }
//    }];
//    NSRect frame = self.attachmentsTableView.headerView.frame;
//    frame.size.height = 26;
//    self.attachmentsTableView.headerView.frame = frame;
//    [[self attachmentsTableView] tile];
}

// what is ts
- (void)resizeWindowToFitText {
    NSWindow *window = self.window;
    NSTextView *textView = self.textView;
    [self.textView setFont:[NSFont systemFontOfSize:12]];
    NSScrollView *scrollView = textView.enclosingScrollView;
    [window.contentView layoutSubtreeIfNeeded];     // make sure the text container has its final width
    
    NSLayoutManager *lm = textView.layoutManager;
    NSTextContainer *tc = textView.textContainer;
    [lm ensureLayoutForTextContainer:tc];
    CGFloat wanted = ceil(NSHeight([lm usedRectForTextContainer:tc])) + textView.textContainerInset.height * 2;
    
    // how much taller (or shorter) the window must become so the scroll view shows all the text
    CGFloat delta = wanted - scrollView.contentSize.height;
    
    NSRect frame = window.frame;
    NSRect visible = (window.screen ?: [NSScreen mainScreen]).visibleFrame;
    
    CGFloat height = frame.size.height + delta;
    height = MIN(height, 500);       // never taller than the screen
    height = MAX(height, window.minSize.height);
    
    NSRect newFrame = frame;
    newFrame.size.height = height;
    newFrame.origin.y = NSMaxY(frame) - height;      // keep the top edge where it is
    if (NSMaxY(newFrame) > NSMaxY(visible)) newFrame.origin.y = NSMaxY(visible) - height;
    if (NSMinY(newFrame) < NSMinY(visible)) newFrame.origin.y = NSMinY(visible);
    
    [self.textView setEditable:NO];
    [window setFrame:newFrame display:YES];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (IBAction)linkButtonClicked:(NSButton *)sender {
    NSView* view = sender.superview;
    while (view && ![view isKindOfClass:[NSTableCellView class]]) {
        view = view.superview;
    }
    
    NSTableCellView* cellView = (NSTableCellView *)view;
    NSURL* url = [NSURL URLWithString:[cellView.objectValue link]];
    [[NSWorkspace sharedWorkspace] openURL:url];
}

- (NSArray*)commentSortDescriptors {
    return @[[NSSortDescriptor sortDescriptorWithKey:@"createTime" ascending:YES]];
}

- (IBAction)toggleAttachmentsDrawer:(id)sender {
    [self.attachmentsDrawer toggle:sender];
    [self.commentsDrawer close:sender];
}

- (IBAction)toggleCommentsDrawer:(id)sender {
    [self.commentsDrawer toggle:sender];
    [self.attachmentsDrawer close:sender];
}

@end
