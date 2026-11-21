//
//  GCLoginWebViewWindow.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 20/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCLoginWebViewWindow.h"
#import "GCLoginManager.h"

@interface GCLoginWebViewWindow ()

@property (nonatomic, strong) NSMutableDictionary *capturedCookies;

@end

@implementation GCLoginWebViewWindow {
    enum {
        PSTAGE_CONSENT,
        PSTAGE_COOKIES,
        PSTAGE_WEBVIEW
    } currentStage;
    BOOL set;
    BOOL stop;
}

- (void)windowDidLoad {
    [super windowDidLoad];
    
    // Implement this method to handle any initialization after your window controller's window has been loaded from its nib file.
    currentStage = PSTAGE_CONSENT;
    [self.window setContentView:self.consentScreen];
    self.capturedCookies = [[NSMutableDictionary alloc] init];
    
    [self.progressBar setMinValue:0.0];
    [self.progressBar setMaxValue:1.0];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateProgressBar:)
                                                 name:WebViewProgressStartedNotification
                                               object:self.webview];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateProgressBar:)
                                                 name:WebViewProgressEstimateChangedNotification
                                               object:self.webview];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateProgressBar:)
                                                 name:WebViewProgressFinishedNotification
                                               object:self.webview];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

//- (void)resizeWindowToView:(NSView *)newView {
//    NSWindow *window = self.window;
//    
//    // 1. Calculate target window size
//    NSRect contentRect = [newView frame];
//    NSRect newFrame = [window frameRectForContentRect:contentRect];
//    
//    // 2. Center the new frame on the current window's center point
//    NSRect currentFrame = [window frame];
//    newFrame.origin.x = round(NSMidX(currentFrame) - (NSWidth(newFrame) / 2.0));
//    newFrame.origin.y = round(NSMidY(currentFrame) - (NSHeight(newFrame) / 2.0));
//    
//    // 3. Keep the window on-screen (prevents title bar from sliding above menu bar)
//    NSRect visibleScreen = [[window screen] visibleFrame];
//    if (NSMaxY(newFrame) > NSMaxY(visibleScreen)) {
//        newFrame.origin.y = NSMaxY(visibleScreen) - NSHeight(newFrame);
//    }
//    if (NSMinY(newFrame) < NSMinY(visibleScreen)) {
//        newFrame.origin.y = NSMinY(visibleScreen);
//    }
//    
//    // 4. Swap to a blank view during resize so WebView/controls don't stretch
//    NSView *tempView = [[NSView alloc] initWithFrame:[[window contentView] frame]];
//    [window setContentView:tempView];
//    
//    // 5. Perform the native macOS window resize animation
//    [window setFrame:newFrame display:YES animate:YES];
//    
//    // 6. Insert the new view immediately after the synchronous resize completes
//    [newView setFrame:[[window contentView] bounds]];
//    [window setContentView:newView];
//}

- (void)resizeWindowToView:(NSView *)newView {
    NSWindow *window = self.window;
    
    NSRect contentRect = [newView frame];
    NSRect newFrame = [window frameRectForContentRect:contentRect];
    NSRect currentFrame = [window frame];
    
    if (window.sheetParent) {
        // Keep the sheet anchored to its top edge and centered horizontally on the parent
        NSRect parentFrame = [window.sheetParent frame];
        newFrame.origin.x = round(NSMidX(parentFrame) - (NSWidth(newFrame) / 2.0));
        newFrame.origin.y = NSMaxY(currentFrame) - NSHeight(newFrame);
    } else {
        newFrame.origin.x = round(NSMidX(currentFrame) - (NSWidth(newFrame) / 2.0));
        newFrame.origin.y = round(NSMidY(currentFrame) - (NSHeight(newFrame) / 2.0));
        
        NSRect visibleScreen = [[window screen] visibleFrame];
        if (NSMaxY(newFrame) > NSMaxY(visibleScreen)) {
            newFrame.origin.y = NSMaxY(visibleScreen) - NSHeight(newFrame);
        }
        if (NSMinY(newFrame) < NSMinY(visibleScreen)) {
            newFrame.origin.y = NSMinY(visibleScreen);
        }
    }
    
    NSView *tempView = [[NSView alloc] initWithFrame:[[window contentView] frame]];
    [window setContentView:tempView];
    
    [window setFrame:newFrame display:YES animate:YES];
    
    [newView setFrame:[[window contentView] bounds]];
    [window setContentView:newView];
}

- (IBAction)showCookiesWindow:(id)sender {
    [self resizeWindowToView:self.beggarsScreen];
}

- (IBAction)showWebviewWindow:(id)sender {
    [self resizeWindowToView:self.webviewScreen];
    WebPreferences* prefs = [self.webview preferences];
    [prefs setPrivateBrowsingEnabled:YES];
    [self.webview setFrameLoadDelegate:self];
    [self.webview setResourceLoadDelegate:self];
    [self.webview setMainFrameURL:@"https://classroom.google.com/h/st"];
}

- (void)updateProgressBar:(NSNotification*)item {
    if ([item.name isEqualToString:WebViewProgressStartedNotification]) {
        [self.progressBar startAnimation:nil];
        [self.progressBar setHidden:false];
        [self.progressBar setDoubleValue:0];
        [self.progressBar setIndeterminate:YES];
    } else if ([item.name isEqualToString:WebViewProgressEstimateChangedNotification]) {
        [self.progressBar setIndeterminate:NO];
        [self.progressBar setDoubleValue:self.webview.estimatedProgress];
    } else if ([item.name isEqualToString:WebViewProgressFinishedNotification]) {
        [self.progressBar setDoubleValue:1];
        [self.progressBar setHidden:true];
        [self.progressBar stopAnimation:nil];
    }
}

- (void)closeWindow {
    if (self.window.sheetParent) {
        [self.window.sheetParent endSheet:self.window returnCode:0];
    } else {
        [self close];
    }
}

#pragma mark - Cookie Harvesting

- (void)harvestCookiesFromResponse:(NSURLResponse *)response {
    if (![response isKindOfClass:[NSHTTPURLResponse class]] || !response.URL) {
        return;
    }
    
    NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
    NSDictionary *headers = [httpResponse allHeaderFields];
    NSArray *cookies = [NSHTTPCookie cookiesWithResponseHeaderFields:headers forURL:httpResponse.URL];
    
    for (NSHTTPCookie *cookie in cookies) {
        NSString *key = [NSString stringWithFormat:@"%@|%@|%@", cookie.domain, cookie.path, cookie.name];
        if (cookie.expiresDate && [cookie.expiresDate timeIntervalSinceNow] <= 0) {
            [self.capturedCookies removeObjectForKey:key];
        } else {
            self.capturedCookies[key] = cookie;
        }
    }
}

- (NSString *)cookieHeaderForClassroom {
    NSString *targetHost = @"classroom.google.com";
    NSString *targetPath = @"/u/7/h/st";
    NSString *normalizedHost = [@"." stringByAppendingString:targetHost];
    
    NSMutableArray *matchingCookies = [NSMutableArray array];
    for (NSHTTPCookie *cookie in [self.capturedCookies allValues]) {
        if (cookie.expiresDate && [cookie.expiresDate timeIntervalSinceNow] <= 0) {
            continue;
        }
        
        NSString *cookieDomain = [cookie.domain lowercaseString];
        NSString *normalizedDomain = [cookieDomain hasPrefix:@"."]
        ? cookieDomain
        : [@"." stringByAppendingString:cookieDomain];
        
        BOOL domainMatches = [normalizedHost hasSuffix:normalizedDomain];
        BOOL pathMatches = (cookie.path.length == 0 || [targetPath hasPrefix:cookie.path]);
        
        if (domainMatches && pathMatches) {
            [matchingCookies addObject:cookie];
        }
    }
    
    NSDictionary *headerFields = [NSHTTPCookie requestHeaderFieldsWithCookies:matchingCookies];
    return headerFields[@"Cookie"];
}

-    (void)webView:(WebView *)sender
          resource:(id)identifier
didReceiveResponse:(NSURLResponse *)response
    fromDataSource:(WebDataSource *)dataSource {
    [self harvestCookiesFromResponse:response];
}

- (NSURLRequest *)webView:(WebView *)sender
                 resource:(id)identifier
          willSendRequest:(NSURLRequest *)request
         redirectResponse:(NSURLResponse *)redirectResponse
           fromDataSource:(WebDataSource *)dataSource {
    if (redirectResponse) {
        [self harvestCookiesFromResponse:redirectResponse];
    }
    
    NSURLComponents* comp = [NSURLComponents componentsWithURL:request.URL resolvingAgainstBaseURL:false];
    NSLog(@"request url host: %@ %@", comp.host, comp.URL);
    if (stop || [comp.host isEqualToString:@"classroom.google.com"]) {
        if (!set) {
            set = YES;
            
            goto ret;
        }
        
        stop = YES;

        NSString *cookieHeader = [self cookieHeaderForClassroom];
        NSLog(@"cookies: %@", [request valueForHTTPHeaderField:@"Cookie"]);
        if (cookieHeader.length > 0) {
            [[GCLoginManager main] setCookies:cookieHeader];
            [[GCLoginManager main] checkAuthenticationState];
            [self.webview stopLoading:nil];
            [self closeWindow];
            
            // Returning nil cancels the request before classroom.google.com is contacted
            return nil;
        }
    };
ret:
    return request;
}

- (IBAction)submitCookies:(id)sender {
    NSLog(@"cookies: %@", [self.cookies stringValue]);
    [[GCLoginManager main] setCookies:[self.cookies stringValue]];
    [[GCLoginManager main] checkAuthenticationState];
    [self closeWindow];
}

- (IBAction)cancel:(id)sender {
    [self closeWindow];
}

@end
