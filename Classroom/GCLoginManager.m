//
//  GCLoginManager.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 17/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <CommonCrypto/CommonDigest.h>
#import "GCLoginManager.h"
#import "GCSettingsManager.h"
#import "GCDataFetcher.h"
#import "GCUserProfile.h"

#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

@interface GCLoginManager ()

// 0 when inactive, 1 when waiting, 2 when got code, 3 when code exchange, 4 when testing API
@property (nonatomic, readwrite) int step;
// user friendly status
@property (nonatomic, strong, readwrite) NSString* status;

// 1 on success, 0 on unknown, -1 on failure (ratio test much??? jkjk)
@property (nonatomic, readwrite) int success;
@property (nonatomic, readwrite) BOOL isAuthenticated;
@property (nonatomic, readwrite) BOOL isLoggedIn;

@property (nonatomic) NSDate* expiry;
@property (nonatomic, strong) NSTimer *refreshTimer;

@property (nonatomic) int serverPort;
@property (nonatomic) int serverSocket;
@property (nonatomic) dispatch_source_t listeningSource;

@end

@implementation GCLoginManager {
    NSTimer* timer;
    dispatch_queue_t bsQueue;
}

@synthesize accountOwner = _accountOwner;
@synthesize cookies = _cookies;

+ (instancetype)main {
    static GCLoginManager *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[self alloc] init];
        sharedInstance.step = 0;
        sharedInstance.success = 0;
    });
    return sharedInstance;
}

- (id)init {
    self = [super init];
    self->bsQueue = dispatch_queue_create("dev.atomtables.Classroom.bsQueue", DISPATCH_QUEUE_CONCURRENT);
    return self;
}

// claude did NOT write this masterpiece of a function
- (void)dealloc {
    abort();
}

- (GCUserProfile*)accountOwner {
    if (!self.isAuthenticated) return nil;
    if (!_accountOwner) {
        NSString *token = [[NSUserDefaults standardUserDefaults] stringForKey:@"accountOwner"];
        if (!token) return nil;
        
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"GCUserProfile"];
        request.predicate = [NSPredicate predicateWithFormat:@"id == %@", token];
        request.fetchLimit = 1;
        
        NSError *error = nil;
        NSArray *results = [[[NSApp delegate] managedObjectContext] executeFetchRequest:request error:&error];
        _accountOwner = results.firstObject;
    }
    return _accountOwner;
}
- (void)setAccountOwner:(GCUserProfile*)accountOwner {
    if (accountOwner) [[NSUserDefaults standardUserDefaults] setObject:accountOwner.id forKey:@"accountOwner"];
    else {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"accountOwner"];
    }
    _accountOwner = accountOwner;
}

- (NSString*)cookies {
    if (!_cookies) {
        NSLog(@"_cookies is %@", _cookies);
        NSDictionary* refreshKeychain = @{
                                          (NSString*)kSecClass: (NSString*)kSecClassGenericPassword,
                                          (NSString*)kSecAttrAccount: (NSString*)@"gclassroom",
                                          (NSString*)kSecAttrService: @"cookies",
                                          (NSString*)kSecReturnData: (id)kCFBooleanTrue,
                                          (NSString*)kSecMatchLimit: (id)kSecMatchLimitOne
                                          };
        CFTypeRef resultData = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)(refreshKeychain), &resultData);
        if (status == errSecItemNotFound) {
            self.isAuthenticated = NO;
            return nil;
        }
        
        _cookies = [[NSString alloc] initWithData:(__bridge_transfer NSData *)resultData encoding:NSUTF8StringEncoding];
    }
    return _cookies;
}

- (void)setCookies:(NSString*)value {
    NSLog(@"cookies were set to: %@", value);
    if (value) [self saveKeychainItem:@"cookies" value:value genericInfo:nil];
    else {
        NSDictionary *query = @{
                                (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                                (__bridge id)kSecAttrAccount: @"gclassroom",
                                (__bridge id)kSecAttrService: @"cookies"
                                };
        SecItemDelete((__bridge CFDictionaryRef)query);
    }
    _cookies = value;
    self.isAuthenticated = false;
    self.isLoggedIn = false;
}

- (void)saveKeychainItem:(NSString *)service value:(NSString *)value genericInfo:(NSDictionary *)genericInfo {
    NSDictionary *query = @{
                            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                            (__bridge id)kSecAttrAccount: @"gclassroom",
                            (__bridge id)kSecAttrService: service
                            };
    
    // Always delete before adding to prevent errSecDuplicateItem (-25299)
    SecItemDelete((__bridge CFDictionaryRef)query);
    
    NSMutableDictionary *newItem = [query mutableCopy];
    newItem[(__bridge id)kSecValueData] = [value dataUsingEncoding:NSUTF8StringEncoding];
    
    if (genericInfo) {
        NSData *genericData = [NSJSONSerialization dataWithJSONObject:genericInfo options:0 error:nil];
        newItem[(__bridge id)kSecAttrGeneric] = genericData;
    }
    
    OSStatus stat = SecItemAdd((__bridge CFDictionaryRef)newItem, NULL);
    if (stat != errSecSuccess) {
        if (stat == errSecDuplicateItem) {
            stat = SecItemUpdate((__bridge CFDictionaryRef)(query), (__bridge CFDictionaryRef)(newItem));
        }
        NSLog(@"[GCLoginManager] Error adding to keychain for %@: %d", service, (int)stat);
    }
}
// Updates properties on the main thread so UI elements observing them don't crash
- (void)updateStateWithStep:(int)step success:(int)success status:(NSString *)status {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.success = success;
        self.status = status;
        self.step = step;
    });
}

- (void)scheduleTokenRefresh {
    
}

- (void)checkAuthenticationState {
    [self updateStateWithStep:5 success:0 status:@"Restoring session..."];
    dispatch_async(self->bsQueue, ^{
        NSString* cookies = [self cookies];
        if (!cookies) {
            self.isAuthenticated = false;
            self.isLoggedIn = false;
            [self updateStateWithStep:0 success:1 status:@"No session to restore."];
            return;
        } else self.isAuthenticated = true;
        NSLog(@"cookies on set: %@, isAuthenticated: %d", cookies, self.isAuthenticated);
        // that sets the cookies and whether we're even authenticated in the first place
        // now we check if the creds are valid.
        BOOL ok = [[GCDataFetcher main] retrieveRequiredValuesFromScrapedGoogleClassroomPage];
        if (ok) self.isLoggedIn = true;
        else {
            NSLog(@"failed to authenticate and retrieve required values");
            [self updateStateWithStep:0 success:-1 status:@"Failed to restore session."];
            self.isLoggedIn = false;
        }
        [self updateStateWithStep:0 success:1 status:@"Session restored."];
    });
}

- (void)refresh {
    [self setCookies:nil];
    [self setAccountOwner:nil];
    [self checkAuthenticationState];
}

- (void)occasionallyUpdateTheClassroomValues {
    dispatch_async(self->bsQueue, ^{
        [[GCDataFetcher main] retrieveRequiredValuesFromScrapedGoogleClassroomPage];
    });
}

@end
