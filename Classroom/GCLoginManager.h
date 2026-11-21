//
//  GCLoginManager.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 17/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "GCUserProfile.h"

@interface GCLoginManager : NSObject

+ (instancetype)main;

// 0 when inactive, 1 when waiting, 2 when got code, 3 when code exchange, 4 when testing API
@property (nonatomic, readonly) int step;
// user friendly status
@property (nonatomic, strong, readonly) NSString* status;

// 1 on success, 0 on unknown, -1 on failure (ratio test much??? jkjk)
@property (nonatomic, readonly) int success;

// JWT token btw
@property (nonatomic) GCUserProfile* accountOwner;
@property (nonatomic, readwrite) NSString* cookies;

// this is if the user is even authenticated. if they have cookies stored
@property (nonatomic, readonly) BOOL isAuthenticated;
// this is if the user's cookies work and we got the values we expect
@property (nonatomic, readonly) BOOL isLoggedIn;

- (void)checkAuthenticationState;
- (void)refresh;

@end
