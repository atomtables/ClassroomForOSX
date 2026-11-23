//
//  GCAttachment.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 21/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>

@class GCCourse, GCPost;

@interface GCAttachment : NSManagedObject

@property (nonatomic, retain) NSString * name;
@property (nonatomic, retain) NSString * driveId;
@property (nonatomic, retain) NSNumber * materialType;
@property (nonatomic, retain) NSString * mimeType;
@property (nonatomic, retain) NSString * displayIcon;
@property (nonatomic, retain) NSString * link;
@property (nonatomic, retain) NSNumber * status;
@property (nonatomic, retain) NSString * id;
@property (nonatomic, retain) NSString * driveFileName;
@property (nonatomic, retain) NSString * driveFileThumbnail;
@property (nonatomic, retain) NSString * driveFileLink;
@property (nonatomic, retain) NSString * driveFileViewerUploadLink;
@property (nonatomic, retain) NSNumber * driveShareMode;
@property (nonatomic, retain) NSString * driveInAppEditorLink;
@property (nonatomic, retain) NSNumber * displayType;
@property (nonatomic, retain) NSSet *post;
@property (nonatomic, retain) GCCourse *course;
@end

@interface GCAttachment (CoreDataGeneratedAccessors)

- (void)addPostObject:(GCPost *)value;
- (void)removePostObject:(GCPost *)value;
- (void)addPost:(NSSet *)values;
- (void)removePost:(NSSet *)values;

@end
