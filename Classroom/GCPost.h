//
//  GCPost.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 2/12/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>

@class GCAttachment, GCComment;

@interface GCPost : NSManagedObject

@property (nonatomic, retain) NSString * apiId;
@property (nonatomic, retain) NSDate * createTime;
@property (nonatomic, retain) NSDate * editTime;
@property (nonatomic, retain) NSString * id;
@property (nonatomic, retain) NSString * integrationName;
@property (nonatomic, retain) NSNumber * isTargeted;
@property (nonatomic, retain) NSString * orderToken;
@property (nonatomic, retain) NSString * plainText;
@property (nonatomic, retain) NSNumber * publishedStatus;
@property (nonatomic, retain) NSDate * publishTime;
@property (nonatomic, retain) NSString * richText;
@property (nonatomic, retain) NSDate * sortingTime;
@property (nonatomic, retain) NSString * title;
@property (nonatomic, retain) NSString * topicId;
@property (nonatomic, retain) NSDate * updateTime;
@property (nonatomic, retain) NSSet *attachments;
@property (nonatomic, retain) NSSet *comments;
@end

@interface GCPost (CoreDataGeneratedAccessors)

- (void)addAttachmentsObject:(GCAttachment *)value;
- (void)removeAttachmentsObject:(GCAttachment *)value;
- (void)addAttachments:(NSSet *)values;
- (void)removeAttachments:(NSSet *)values;

- (void)addCommentsObject:(GCComment *)value;
- (void)removeCommentsObject:(GCComment *)value;
- (void)addComments:(NSSet *)values;
- (void)removeComments:(NSSet *)values;

@end
