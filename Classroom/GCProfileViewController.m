//
//  GCProfileViewController.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 21/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCProfileViewController.h"
#import "GCLoginManager.h"
#import "GCImageCache.h"
#import "GCLoginWebViewWindow.h"
#import "GCDataFetcher.h"
#import "GCMainWindow.h"
#import "GCDataManager.h"

@interface GCProfileViewController ()

@property (nonatomic, readonly) NSString* buttonTitle;

@end

@implementation GCProfileViewController {
    BOOL bindedToStep;
    BOOL inited;
    GCLoginWebViewWindow* sheet;
}

- (id)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil
{
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        [[GCLoginManager main] addObserver:self
                                forKeyPath:@"isLoggedIn"
                                   options:(NSKeyValueObservingOptionNew)
                                   context:nil];
        [[GCLoginManager main] addObserver:self
                                forKeyPath:@"step"
                                   options:(NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew)
                                   context:nil];

    }
    return self;
}

- (void)loadView {
    [super loadView];
    if (!inited) {[self updateUIWithAuthenticationState:@{}];};
    inited = true;
}

- (void)dealloc {
    [[GCLoginManager main] removeObserver:self forKeyPath:@"isLoggedIn"];
//    if (bindedToStep) {
        [[GCLoginManager main] removeObserver:self forKeyPath:@"step"];
//        bindedToStep = NO;
//    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    // Check both the object type and the specific keyPath
    if ([object isKindOfClass:[GCLoginManager class]]) {
        if ([keyPath isEqualToString:@"isLoggedIn"]) [self updateUIWithAuthenticationState:change];
        if ([keyPath isEqualToString:@"step"]) [self updateSheetUI];
    } else if ([object isKindOfClass:[GCMainWindow class]]) {
        if ([keyPath isEqualToString:@"totalLoadingCount"]) {
            if ([change[NSKeyValueChangeNewKey] isEqual:@0]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    // finished, we can just delete everything and log out.
                    NSPersistentStoreCoordinator *coordinator = [[NSApp delegate] persistentStoreCoordinator];
                    [[[NSApp delegate] managedObjectContext] reset];
                    NSArray *stores = [[coordinator persistentStores] copy];
                    NSFileManager *fileManager = [NSFileManager defaultManager];
                    
                    for (NSPersistentStore *store in stores) {
                        NSURL *storeURL = [store URL];
                        NSString *storeType = [store type];
                        NSDictionary *options = [store options];
                        NSError *error = nil;
                        if (![coordinator removePersistentStore:store error:&error]) {
                            NSLog(@"Failed to remove store: %@", error);
                            continue;
                        }
                        if ([storeURL isFileURL]) {
                            NSString *path = [storeURL path];
                            NSArray *filesToDelete = @[
                                                       path,
                                                       [path stringByAppendingString:@"-wal"],
                                                       [path stringByAppendingString:@"-shm"],
                                                       [path stringByAppendingString:@"-journal"]
                                                       ];
                            
                            for (NSString *filePath in filesToDelete) {
                                if ([fileManager fileExistsAtPath:filePath]) {
                                    [fileManager removeItemAtPath:filePath error:&error];
                                }
                            }
                        }
                        if (![coordinator addPersistentStoreWithType:storeType
                                                       configuration:nil
                                                                 URL:storeURL
                                                             options:options
                                                               error:&error]) {
                            NSLog(@"Failed to re-add store: %@", error);
                        }
                        
                        [[GCLoginManager main] setAccountOwner:nil];
                        [[GCLoginManager main] setCookies:nil];
                        [[GCDataManager shared] invalidateAllData];
                        [(GCMainWindow*)[[NSApp delegate] window] invalidateCourseViewCourses];
                        
                        [[GCLoginManager main] checkAuthenticationState];
                    }
                });
            }
        }
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (void)updateUIWithAuthenticationState:(NSDictionary *)change {
    BOOL authenticated = change[NSKeyValueChangeNewKey] ? [change[NSKeyValueChangeNewKey] boolValue] : [[GCLoginManager main] isLoggedIn];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!authenticated) {
            [self.logInOutButton setTitle:@"Log In"];
            [self.name setStringValue:@"Not logged in"];
            [self.email setStringValue:@"Log in to use this application!"];
            [self.pfp setImage:[NSImage imageNamed:NSImageNameUser]];
        } else {
            [self.logInOutButton setTitle:@"Log Out"];
            [self.name setStringValue:[[GCLoginManager main] accountOwner].name];
            [self.email setStringValue:[[GCLoginManager main] accountOwner].emailAddress];
            [GCImageCache loadImageFromURL:[NSURL URLWithString:[[GCLoginManager main] accountOwner].photoUrl] completion:^(NSImage* img, NSError* err){
                if (err || !img) {
                    self.pfp.image = [NSImage imageNamed:NSImageNameCaution];
                } else {
                    self.pfp.image = img;
                }
            }];
        }
    });
}

- (IBAction)showLoginItem:(id)sender {
    if ([[GCLoginManager main] isAuthenticated]) {
        NSAlert* alert = [NSAlert alertWithMessageText:@"Are you sure you would like to log out?" defaultButton:@"Yes" alternateButton:@"No" otherButton:nil informativeTextWithFormat:@"You will need to log back in at a later time, and your Classroom data will be wiped from your local disk."];
        [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse code) {
            if (code == NSModalResponseOK) {
                // this will kill any completion handler from running that hasn't already
                [[GCDataFetcher main] stopAllLoading];
                // we'll also wait for any existing loading things to stop loading
                // as from the main window obviously
                [[[NSApp delegate] window] addObserver:self
                                            forKeyPath:@"totalLoadingCount"
                                               options:(NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew)
                                               context:nil];
            }
        }];
    } else {
        sheet = [[GCLoginWebViewWindow alloc] initWithWindowNibName:@"GCLoginWebViewWindow"];
        
        NSWindow *sheetWindow = sheet.window;
        [sheetWindow orderOut:nil]; // Ensures it isn't visible before beginSheet: runs
        
        __weak typeof(self) weakSelf = self;
        [self.view.window beginSheet:sheetWindow completionHandler:^(NSModalResponse returnCode) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf) {
                strongSelf->sheet = nil;
            }
        }];
    }
}

- (void)updateSheetUI {
    int step = [[GCLoginManager main] step];
    NSString* status = [[GCLoginManager main] status];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.logInStatusIndicator setStringValue:[NSString stringWithFormat:@"Step %d/5: %@", step, status]];
    });
    if (step == 0) {
        int success = [[GCLoginManager main] success];
        if (success != 0) {
            @try {
                [self endSheet:nil];
            } @catch (NSError* e) {
                NSLog(@"error occured while removing observer (probably just already removed?): %@", e);
            }
            if (success < 0) {
                NSAlert* alert = [NSAlert alertWithMessageText:@"Failed to authenticate" defaultButton:@"OK" alternateButton:nil otherButton:nil informativeTextWithFormat:@"Classroom failed to authenticate with Google. %@", status];
                [alert setAlertStyle:NSCriticalAlertStyle];
                [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse resp){
                    NSLog(@"resp:%ld", (long)resp);
                    
                }];
            }
        }
    } else {
        [self.view.window beginSheet:self.logInSheetForShowingProgress completionHandler:^(NSModalResponse returnCode) {
            [self.pi stopAnimation:nil];
            @try {
                if (bindedToStep) {
                    [[GCLoginManager main] removeObserver:self forKeyPath:@"step"];
                    bindedToStep = NO;
                }
//                NSTimer* timer = [NSTimer timerWithTimeInterval:1 target:[GCLoginManager main] selector:@selector(reset) userInfo:nil repeats:NO];
//                [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
            } @catch (NSError* e) {
                NSLog(@"an error occured removing the observer from step. most likely it was already removed: %@", e);
            }
        }];
        [self.pi startAnimation:nil];
    }
}

- (IBAction)attemptToLogOut:(NSButton*)sender {
    [self.logInStatusIndicator setStringValue:[NSString stringWithFormat:@"Step %d: %@", [[GCLoginManager main] step], [[GCLoginManager main] status]]];
    
    if (!bindedToStep) {
                bindedToStep = YES;
    }
    
    
}

- (IBAction)endSheet:(NSButton*)sender {
    [self.view.window endSheet:self.logInSheetForShowingProgress];
}

@end
