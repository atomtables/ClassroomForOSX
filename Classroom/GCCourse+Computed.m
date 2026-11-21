//
//  GCCourse+Computed.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 18/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCCourse+Computed.h"

@implementation GCCourse (Computed)

+ (NSSet *)keyPathsForValuesAffectingTeachersSet {
    return [NSSet setWithObject:@"teacher"];
}

- (NSArray *)teachersArray {
    return [self.teacher array];
}

@end
