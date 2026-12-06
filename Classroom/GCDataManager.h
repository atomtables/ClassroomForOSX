//
//  GCDataManager.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 24/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "Models.h"
#import <Foundation/Foundation.h>

extern id GCExpect(id v, Class cls, const char *fn, int line);
#define GCStr(v) ((NSString *)GCExpect((v), [NSString class], __PRETTY_FUNCTION__, __LINE__))
#define GCNum(v) ((NSNumber *)GCExpect((v), [NSNumber class], __PRETTY_FUNCTION__, __LINE__))
#define GCArr(v) ((NSArray *)GCExpect((v), [NSArray class], __PRETTY_FUNCTION__, __LINE__))

// This is what the app interacts with to get data. This will cache course data,
// assignment data, etc. in storage so it can be interacted with offline, but will always
// attempt to get the latest data online with caching periods of maybe 30 seconds.
@interface GCDataManager : NSObject

@property (nonatomic, readonly) NSMutableDictionary* announcements;
@property (nonatomic, readonly) NSArray* courses;

+ (instancetype)shared;
- (id)init NS_UNAVAILABLE;

- (void)updateCourses;
- (void)updateAnnouncementsForCourseId:(NSString*)courseId;
- (void)invalidateAllData;

@end
