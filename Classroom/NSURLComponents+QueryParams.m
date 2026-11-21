//
//  NSURLComponents+QueryParams.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 20/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Foundation/Foundation.h>

@implementation NSURLComponents (QueryParams)

- (NSDictionary *)queryParams {
    NSString *query = [self query];
    if (!query || [query length] == 0) {
        return nil;
    }
    
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    NSArray *pairs = [query componentsSeparatedByString:@"&"];
    
    for (NSString *pair in pairs) {
        NSRange range = [pair rangeOfString:@"="];
        NSString *key = nil;
        NSString *value = @"";
        
        if (range.location != NSNotFound) {
            key = [pair substringToIndex:range.location];
            value = [pair substringFromIndex:range.location + 1];
        } else {
            key = pair;
        }
        
        key = [[key stringByReplacingOccurrencesOfString:@"+" withString:@" "]
               stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
        value = [[value stringByReplacingOccurrencesOfString:@"+" withString:@" "]
                 stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
        
        if (key) {
            [params setObject:(value ? value : @"") forKey:key];
        }
    }
    
    return [NSDictionary dictionaryWithDictionary:params];
}

@end