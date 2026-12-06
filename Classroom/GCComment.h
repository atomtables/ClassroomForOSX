//
//  GCComment.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 3/12/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>

@class GCCourse, GCPost, GCUserProfile;

@interface GCComment : NSManagedObject

@property (nonatomic, retain) NSString * id;
@property (nonatomic, retain) NSString * submissionRef;
@property (nonatomic, retain) NSNumber * type;
@property (nonatomic, retain) NSDate * createTime;
@property (nonatomic, retain) NSDate * updateTime;
@property (nonatomic, retain) NSDate * editTime;
@property (nonatomic, retain) NSString * apiId;
@property (nonatomic, retain) NSString * plainText;
@property (nonatomic, retain) NSString * richText;
@property (nonatomic, retain) NSNumber * status;
@property (nonatomic, retain) NSNumber * visibility;
@property (nonatomic, retain) GCUserProfile *author;
@property (nonatomic, retain) GCCourse *course;
@property (nonatomic, retain) GCPost *post;

@end
