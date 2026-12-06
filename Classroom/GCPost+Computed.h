//
//  GCPost+EditedDate.h
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 15/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCPost.h"

@interface GCPost (Edited)
- (id)editedDate;
- (NSAttributedString*)attributedString;
- (BOOL)hasAttachments;
- (NSString*)attachmentCountString;
- (NSString*)commentCountString;
@end