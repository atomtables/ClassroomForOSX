//
//  NSString+NSString_Format.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 21/11/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import <Foundation/Foundation.h>

static NSString *GCFormatString(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *result = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    return result;
}

@implementation NSString (Format)

- (NSString *)formatWith:(id)firstArg, ... {
    if (!firstArg) {
        return [self copy];
    }
    va_list args;
    va_start(args, firstArg);
    
    NSRange firstSpecRange = [self rangeOfFirstFormatSpecifier];
    if (firstSpecRange.location == NSNotFound) {
        va_end(args);
        return [self copy];
    }
    
    NSUInteger splitIndex = NSMaxRange(firstSpecRange);
    NSString *headFormat = [self substringToIndex:splitIndex];
    NSString *tailFormat = [self substringFromIndex:splitIndex];
    
    NSString *headResult = [NSString stringWithFormat:headFormat, firstArg];
    NSString *tailResult = [[NSString alloc] initWithFormat:tailFormat arguments:args];
    
    va_end(args);
    return [headResult stringByAppendingString:tailResult];
}

- (NSRange)rangeOfFirstFormatSpecifier {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"(?<!%)%(?:%%)*[-+0 #]*\\d*(?:\\.\\d+)?(?:hh|h|l|ll|q|z|t|j|L)?[@dDuUxXoOfeEgGcCsSpPaAF]"
                                                                           options:0
                                                                             error:nil];
    return [regex rangeOfFirstMatchInString:self options:0 range:NSMakeRange(0, self.length)];
}

@end
