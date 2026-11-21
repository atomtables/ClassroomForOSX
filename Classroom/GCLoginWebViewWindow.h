//
//  GCLoginWebViewWindow.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 20/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

@interface GCLoginWebViewWindow : NSWindowController

@property (nonatomic, weak) IBOutlet NSView* consentScreen;
@property (nonatomic, weak) IBOutlet NSView* beggarsScreen;
@property (nonatomic, weak) IBOutlet NSView* webviewScreen;

@property (nonatomic, weak) IBOutlet NSTextField* cookies;
@property (nonatomic, weak) IBOutlet WebView* webview;
@property (nonatomic, weak) IBOutlet NSProgressIndicator* progressBar;

@end
