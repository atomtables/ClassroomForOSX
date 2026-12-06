//
//  GCDataManager.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 24/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCLoginManager.h"
#import "GCDataManager.h"
#import "GCCourse.h"
#import "GCAppDelegate.h"
#import "GCDataFetcher.h"
#import "GCAnnouncement.h"
#import "GCInnerSchemas.h"
#import "GCConstants.h"
#import "GCComment.h"
#import "Models.h"
#import "GCImageCache.h"
#import "GCAttachment.h"
#import <libkern/OSAtomic.h>

int MAX_CACHING_PERIOD = 30;

#pragma mark - Old functions for using GC API

NSString* GCAddHttpProtocolIfMissingToURLString(NSString* string) {
    NSString* urlString;
    if ([string hasPrefix:@"//"]) urlString = [NSString stringWithFormat:@"https:%@", string];
    else urlString = string ?: @"http://localhost:0";
    return urlString;
}
static id GCNonNull(id v) { return (v == [NSNull null]) ? nil : v; }
static NSDate *GCDateFromAPIString(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return nil;
    static NSDateFormatter *withMs, *withoutMs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSLocale *posix = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        NSTimeZone *utc = [NSTimeZone timeZoneForSecondsFromGMT:0];
        withMs = [[NSDateFormatter alloc] init];
        withMs.locale = posix; withMs.timeZone = utc;
        withMs.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'";
        withoutMs = [[NSDateFormatter alloc] init];
        withoutMs.locale = posix; withoutMs.timeZone = utc;
        withoutMs.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    });
    return [withMs dateFromString:s] ?: [withoutMs dateFromString:s];
}

#pragma mark - gRPC Schema Functions

// GCSchemaCheck: compare a decoded response (NSArray) with the typed schema (v2)
// exported from Batch Data Explorer. Returns issue strings; an empty array means it matches.
//   NSDictionary *schema = [NSJSONSerialization JSONObjectWithData:[kGCSchemaJSON dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
//   NSArray *issues = GCSchemaCheck(response, schema, NO);   // YES also reports values the schema does not cover
// GCValueAtPath(response, @[@6, @0, @"*"]) reads a mapped value; @"*" means the first item.
static NSString *GCTypeName(id v) {
    if (v == nil || v == [NSNull null]) return @"null";
    if ([v isKindOfClass:[NSString class]]) return @"string";
    if ([v isKindOfClass:[NSNumber class]])
        return CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID() ? @"bool" : @"number";
    if ([v isKindOfClass:[NSArray class]]) return @"array";
    if ([v isKindOfClass:[NSDictionary class]]) return @"object";
    return @"unknown";
}
static void GCCheckNode(id value, NSDictionary *node, NSString *path, BOOL unmapped, NSMutableArray *issues) {
    NSArray *types = [node[@"types"] isKindOfClass:[NSArray class]] ? node[@"types"] : @[];
    NSString *actual = GCTypeName(value);
    if (types.count && ![types containsObject:@"any"] && ![types containsObject:actual]) {
        id nm = node[@"name"];
        NSString *label = [nm isKindOfClass:[NSString class]] ? [NSString stringWithFormat:@" (%@)", nm] : @"";
        [issues addObject:[NSString stringWithFormat:@"%@%@: expected %@, got %@%@", path, label,
                           [types componentsJoinedByString:@"|"], actual, [actual isEqualToString:@"null"] ? @" (missing or null)" : @""]];
        return;
    }
    if (![value isKindOfClass:[NSArray class]]) return;
    NSArray *arr = value;
    NSDictionary *item = node[@"item"];
    if ([item isKindOfClass:[NSDictionary class]])
        for (NSUInteger i = 0; i < arr.count; i++)
            GCCheckNode(arr[i], item, [path stringByAppendingFormat:@"[%lu]", (unsigned long)i], unmapped, issues);
    NSArray *kids = node[@"children"];
    if (![kids isKindOfClass:[NSArray class]]) return;
    for (NSUInteger i = 0; i < kids.count; i++) {
        if (![kids[i] isKindOfClass:[NSDictionary class]]) continue;
        GCCheckNode(i < arr.count ? arr[i] : nil, kids[i], [path stringByAppendingFormat:@"[%lu]", (unsigned long)i], unmapped, issues);
    }
    if (unmapped)
        for (NSUInteger i = 0; i < arr.count; i++) {
            BOOL covered = i < kids.count && [kids[i] isKindOfClass:[NSDictionary class]];
            if (!covered && arr[i] != [NSNull null])
                [issues addObject:[NSString stringWithFormat:@"%@[%lu]: unmapped %@ value", path, (unsigned long)i, GCTypeName(arr[i])]];
        }
}
NSArray *GCSchemaCheck(NSArray *data, NSDictionary *schema, BOOL reportUnmapped) {
    NSMutableArray *issues = [NSMutableArray array];
    if (![schema isKindOfClass:[NSDictionary class]] || [schema[@"version"] integerValue] != 2 ||
        ![schema[@"root"] isKindOfClass:[NSDictionary class]]) {
        [issues addObject:@"schema: missing or unsupported version (expected 2)"];
        return issues;
    }
    GCCheckNode(data, schema[@"root"], @"$", reportUnmapped, issues);
    return issues;
}
id GCValueAtPath(id data, NSArray *path) {
    id cur = data;
    for (id seg in path) {
        if (![cur isKindOfClass:[NSArray class]]) return nil;
        NSArray *a = cur;
        NSUInteger i = [seg isKindOfClass:[NSNumber class]] ? [seg unsignedIntegerValue] : 0;
        if (i >= a.count) return nil;
        cur = a[i];
    }
    return cur == [NSNull null] ? nil : cur;
}

#pragma mark - more AI functions to help normalise schema

// ---- GCHelpers.h: shared by every normaliser (needs GCValueAtPath from the Mapping tab) ----
// Returns v only if it is of class cls. nil and NSNull pass through as nil without a warning.
// Anything else logs the calling function and line, then returns nil.
id GCExpect(id v, Class cls, const char *fn, int line) {
    if (v == nil || v == [NSNull null]) return nil;
    if ([v isKindOfClass:cls]) return v;
    NSLog(@"GC type warning: %s line %d expected %@ but got %@ (%@)", fn, line, NSStringFromClass(cls), NSStringFromClass([v class]), v);
    return nil;
}


// Value of `key` from the paths dictionary. `from` is the object at the path of `under` + @"*"
// (pass the root data with under = nil).
// basically instead of passing raw values we can use the bs that claude generated for me
static id GCField(id from, NSDictionary *paths, NSString *key, NSString *under) {
    NSArray *full = paths[key];
    NSUInteger skip = 0;
    if (under) {
        skip = [paths[under] count];
        if (skip < full.count && [full[skip] isEqual:@"*"]) skip++;
    }
    if (!full || full.count < skip) { NSLog(@"GCField: no path named %@ under %@", key, under); return nil; }
    return GCValueAtPath(from, [full subarrayWithRange:NSMakeRange(skip, full.count - skip)]);
}

// `from` is the object at paths[inside] (same convention as GCField)
static id GCShapeRoot(id from, NSDictionary *paths, NSString *shape, NSString *inside) {
    NSArray *base = paths[inside];
    for (NSArray *use in paths[[shape stringByAppendingString:@"@uses"]])
        if (use.count > base.count && [[use subarrayWithRange:NSMakeRange(0, base.count)] isEqualToArray:base])
            return GCValueAtPath(from, [use subarrayWithRange:NSMakeRange(base.count, use.count - base.count)]);
    NSLog(@"GCShapeRoot: no %@ inside %@", shape, inside);
    return nil;
}
static id GCShapeField(id root, NSDictionary *paths, NSString *key, NSString *shape) {
    NSArray *p = paths[[NSString stringWithFormat:@"%@.%@", shape, key]];
    if (!p) { NSLog(@"GCShapeField: no field %@ in shape %@", key, shape); return nil; }
    return GCValueAtPath(root, p);
}

static NSDate *GCDateFromMs(NSNumber *ms) {
    return ms ? [NSDate dateWithTimeIntervalSince1970:ms.doubleValue / 1000.0] : nil;
}



#pragma mark - DataManager

@interface GCDataManager ()
@property (nonatomic, readwrite) NSMutableDictionary* announcements;
@property (nonatomic, readwrite) NSArray* courses;
@end

@implementation GCDataManager {
    NSTimer* classUpdateTimer;
    dispatch_queue_t networkQueue;
    NSMutableArray* _courses;
    
    NSMutableSet* announcementsInFlight;
    int32_t userProfilesBeingLoaded;
    NSMutableArray* userProfilesLoadedCompletion;
    
    NSManagedObjectContext* importContext;
    
    NSMutableSet* userProfilesToBeLoaded;
    NSTimer* loadingProfiles;
    uint8_t pushPending;
}

+ (instancetype)shared {
    static GCDataManager *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[self alloc] init];
    });
    return sharedInstance;
}

- (id)init {
    self = [super init];
    
    self.announcements = [[NSMutableDictionary alloc] init];
    networkQueue = dispatch_queue_create("dev.atomtables.Classroom.network-queue", DISPATCH_QUEUE_CONCURRENT);
    announcementsInFlight = [[NSMutableSet alloc] init];
    userProfilesToBeLoaded = [NSMutableSet set];
    
    importContext = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    importContext.parentContext = [(GCAppDelegate*)[NSApp delegate] managedObjectContext];
    importContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
    
    classUpdateTimer = [NSTimer timerWithTimeInterval:30*60 target:self selector:@selector(updateCourses) userInfo:nil repeats:true];
    userProfilesLoadedCompletion = [[NSMutableArray alloc] init];
    [classUpdateTimer fire];
    
    [[NSRunLoop mainRunLoop] addTimer:classUpdateTimer forMode:NSDefaultRunLoopMode];
    
    [[GCLoginManager main] addObserver:self
                            forKeyPath:@"isLoggedIn"
                               options:NSKeyValueObservingOptionNew
                               context:nil];
    
    return self;
}

// call on importContext's queue, after saving it
- (void)pushImportToDisk {
    if (OSAtomicTestAndSet(0, &pushPending)) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.25 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        OSAtomicTestAndClear(0, &pushPending);
        NSManagedObjectContext *main = [(GCAppDelegate*)[NSApp delegate] managedObjectContext];
        NSError *e = nil;
        if ([main hasChanges] && ![main save:&e]) NSLog(@"main save failed: %@", e);
    });
}

- (void)addObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath
            options:(NSKeyValueObservingOptions)options context:(void *)context {
    [super addObserver:observer forKeyPath:keyPath options:options context:context];
    
    static NSString *const prefix = @"announcements.";
    if ([keyPath hasPrefix:prefix]) {
        NSString *courseId = [keyPath substringFromIndex:prefix.length];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateAnnouncementsForCourseId:courseId];
        });
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if ([object isKindOfClass:[GCLoginManager class]]) {
        if ([keyPath isEqualToString:@"isLoggedIn"]) {
            if ([change[NSKeyValueChangeNewKey] boolValue] == true) {
                [self updateCourses];
            } else {
                _courses = nil;
            }
        }
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (void)invalidateAllData {
    NSLog(@"WARNING: called invalidate all data, this will NOT refetch courses until the user logs back in.");
    
    self.courses = nil;
    [self.announcements removeAllObjects];
}

- (void)dealloc {
    [classUpdateTimer invalidate];
}

- (NSArray *)fetchCoursesWithPredicate:(NSPredicate *)predicate sortDescriptors:(NSArray *)sorts {
    NSFetchRequest *req = [NSFetchRequest fetchRequestWithEntityName:@"GCCourse"];
    req.predicate = predicate;
    req.sortDescriptors = sorts;
    req.relationshipKeyPathsForPrefetching = @[@"teacher"];
    NSError *err = nil;
    NSArray *result = [[[NSApp delegate] managedObjectContext] executeFetchRequest:req error:&err];
    if (err) NSLog(@"fetch failed: %@", err);
    return result ?: @[];
}

- (NSArray*)courses {
    return _courses;
}

- (NSArray*)announcementsForCourseId:(NSString*)courseId {
    NSArray* cached = self.announcements[courseId];
    if (!cached) [self updateAnnouncementsForCourseId:courseId];   // the first read starts the load
    return cached ?: @[];
}

#pragma mark - Course Cache Update Selectors

- (GCUserProfile*)getUserProfileWithId:(NSString*)userId context:(NSManagedObjectContext*)context {
    if (!userId || userId.length == 0) return nil;
    
    NSArray* result = [self getUserProfilesWithIds:@[userId] context:context];
    NSAssert(result.count == 1, @"getUserProfilesWithId:context: did not return ONE result when it was required to by getUserProfileWithId:context:");
    
    return result[0];
}

// NSArray of GCUserProfiles is to be returned
- (NSArray*)getUserProfilesWithIds:(NSArray*)userIds context:(NSManagedObjectContext*)context {
    if (!userIds || userIds.count == 0) return nil;
    NSMutableOrderedSet* wanted = [NSMutableOrderedSet orderedSetWithArray:userIds];
    
    NSMutableDictionary* byId = [NSMutableDictionary dictionary];
    NSMutableArray* toLoad = [NSMutableArray array];
    __block NSArray* ret = nil;
    
    [context performBlockAndWait:^{
        NSFetchRequest* fr = [NSFetchRequest fetchRequestWithEntityName:@"GCUserProfile"];
        fr.predicate = [NSPredicate predicateWithFormat:@"id IN %@", wanted.array];
        for (GCUserProfile* p in [context executeFetchRequest:fr error:NULL]) byId[p.id] = p;
        
        for (NSString* uid in wanted) {
            GCUserProfile* p = byId[uid];
            if (!p) {
                p = [NSEntityDescription insertNewObjectForEntityForName:@"GCUserProfile" inManagedObjectContext:context];
                p.id = uid;
                byId[uid] = p;
            }
            if (!p.name) [toLoad addObject:uid];
        }
        ret = [byId objectsForKeys:wanted.array notFoundMarker:[NSNull null]];
    }];
    
    if (toLoad.count) {
        BOOL flushNow;
        @synchronized (userProfilesToBeLoaded) {
            NSUInteger before = userProfilesToBeLoaded.count;
            [userProfilesToBeLoaded addObjectsFromArray:toLoad];
            OSAtomicAdd32((int32_t)(userProfilesToBeLoaded.count - before), &userProfilesBeingLoaded);
            flushNow = userProfilesToBeLoaded.count >= 256;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [loadingProfiles invalidate];
            if (flushNow) { [loadingProfiles invalidate]; loadingProfiles = nil; [self actuallyLoadTheUserProfilesInsteadOfOverloadingTheBloodyAPI]; }
            else if (![loadingProfiles isValid]) loadingProfiles = [NSTimer scheduledTimerWithTimeInterval:1 target:self
                                                                  selector:@selector(actuallyLoadTheUserProfilesInsteadOfOverloadingTheBloodyAPI)
                                                                  userInfo:nil repeats:NO];
        });
    }
    
    return ret;
}

- (void)actuallyLoadTheUserProfilesInsteadOfOverloadingTheBloodyAPI {
    loadingProfiles = nil;
    NSArray *load;
    @synchronized (userProfilesToBeLoaded) {
        load = [userProfilesToBeLoaded allObjects];
        [userProfilesToBeLoaded removeAllObjects];
    }
    for (int i = 0; i < load.count; i += 256) {
        NSLog(@"loading the profiles ACTUALLY %ld to do (item %d)", load.count-i, i/256);
        int end = MIN(256, load.count - i);
        [[GCDataFetcher main] getUserProfiles:[load subarrayWithRange:NSMakeRange(i, end)] completion:^(NSArray* response, NSError* error) {
            if (error || !response) {
                NSLog(@"loading %lu user profiles failed: %@", (unsigned long)load.count, error);
                OSAtomicAdd32((int)-end, &userProfilesBeingLoaded);
                return;
            }
            NSDictionary* paths = GCSchemaFor(kgRPCListPeople);
            NSMutableDictionary* byId = [NSMutableDictionary dictionary];
            [importContext performBlock:^{
                NSFetchRequest* fr = [NSFetchRequest fetchRequestWithEntityName:@"GCUserProfile"];
                fr.predicate = [NSPredicate predicateWithFormat:@"id IN %@", load];
                for (GCUserProfile* p in [importContext executeFetchRequest:fr error:NULL]) byId[p.id] = p;
                
                for (NSArray* item in GCArr(GCField(response, paths, @"data", nil))) {
                    NSString* uid = GCStr(GCField(item, paths, @"str", @"data"));
                    GCUserProfile* p = uid ? byId[uid] : nil;
                    if (!p) { NSLog(@"WARNING: profile response had an id we did not ask for: %@", item); continue; }
                    
                    p.name = GCStr(GCField(item, paths, @"fullName", @"data"));
                    p.emailAddress = GCStr(GCField(item, paths, @"email", @"data"));
                    p.photoUrl = GCAddHttpProtocolIfMissingToURLString(GCStr(GCField(item, paths, @"pfp", @"data")));
                    p.me = GCNum(GCField(item, paths, @"me", @"data"));
                }
                NSError* saveError = nil;
                if ([importContext hasChanges] && ![importContext save:&saveError]) NSLog(@"saving profiles failed: %@", saveError);
                [self pushImportToDisk];
                
                if (OSAtomicAdd32((int)-end, &userProfilesBeingLoaded) == 0) {
                    NSLog(@"userProfilesBeingLoaded is now zero. %lu handlers to run.", (unsigned long)userProfilesLoadedCompletion.count);
                    NSArray *handlers;
                    @synchronized (userProfilesLoadedCompletion) {
                        handlers = [userProfilesLoadedCompletion copy];
                        [userProfilesLoadedCompletion removeAllObjects];
                    }
                    for (void(^func)(void) in handlers) dispatch_async(dispatch_get_main_queue(), func);
                } else {
                    NSLog(@"waiting for userProfilesBeingLoaded (which is at %d)", userProfilesBeingLoaded);
                }
                NSLog(@"finished item %d", i/256);
            }];
        }];
    }
}

- (GCCourse*)courseWithId:(NSString *)courseId context:(NSManagedObjectContext *)context {
    NSFetchRequest* req = [NSFetchRequest fetchRequestWithEntityName:@"GCCourse"];
    req.predicate = [NSPredicate predicateWithFormat:@"id == %@", courseId];
    req.fetchLimit = 1;
    GCCourse* c = [[context executeFetchRequest:req error:NULL] firstObject];
    if (!c) {
        GCCourse* newCourse = [NSEntityDescription insertNewObjectForEntityForName:@"GCCourse" inManagedObjectContext:context];
        newCourse.id = courseId;
        return newCourse;
    }
    return c;
}
- (GCPost*)postWithId:(NSString*)announcementId context:(NSManagedObjectContext*)context {
    NSFetchRequest* req = [NSFetchRequest fetchRequestWithEntityName:@"GCPost"];
    req.predicate = [NSPredicate predicateWithFormat:@"id == %@", announcementId];
    req.fetchLimit = 1;
    GCPost* a = [[context executeFetchRequest:req error:NULL] firstObject];
    if (!a) {
        a = [NSEntityDescription insertNewObjectForEntityForName:@"GCPost" inManagedObjectContext:context];
        a.id = announcementId;
    }
    return a;
}
- (GCAnnouncement*)announcementWithId:(NSString*)announcementId context:(NSManagedObjectContext*)context {
    NSFetchRequest* req = [NSFetchRequest fetchRequestWithEntityName:@"GCAnnouncement"];
    req.predicate = [NSPredicate predicateWithFormat:@"id == %@", announcementId];
    req.fetchLimit = 1;
    GCAnnouncement* a = [[context executeFetchRequest:req error:NULL] firstObject];
    if (!a) {
        a = [NSEntityDescription insertNewObjectForEntityForName:@"GCAnnouncement" inManagedObjectContext:context];
        a.id = announcementId;
    }
    return a;
}
- (GCAttachment*)attachmentWithId:(NSString*)attachmentId context:(NSManagedObjectContext*)context {
    NSFetchRequest* req = [NSFetchRequest fetchRequestWithEntityName:@"GCAttachment"];
    req.predicate = [NSPredicate predicateWithFormat:@"id == %@", attachmentId];
    req.fetchLimit = 1;
    GCAttachment* a = [[context executeFetchRequest:req error:NULL] firstObject];
    if (!a) {
        a = [NSEntityDescription insertNewObjectForEntityForName:@"GCAttachment" inManagedObjectContext:context];
        a.id = attachmentId;
    }
    return a;
}
- (GCComment*)commentWithId:(NSString*)commentId context:(NSManagedObjectContext*)context {
    NSFetchRequest* req = [NSFetchRequest fetchRequestWithEntityName:@"GCComment"];
    req.predicate = [NSPredicate predicateWithFormat:@"id == %@", commentId];
    req.fetchLimit = 1;
    GCComment* a = [[context executeFetchRequest:req error:NULL] firstObject];
    if (!a) {
        a = [NSEntityDescription insertNewObjectForEntityForName:@"GCComment" inManagedObjectContext:context];
        a.id = commentId;
    }
    return a;
}

- (void)asyncAttachmentsWithPosts:(NSArray*)posts {
    if ([posts count] == 0) return;
//    OSAtomicIncrement32(&userProfilesBeingLoaded);
    [[GCDataFetcher main] listAllAttachmentsToPosts:posts completion:^(NSArray* data, NSError* err) {
        void(^finish)() = ^{
//            if (OSAtomicDecrement32(&userProfilesBeingLoaded) == 0) {
//                NSLog(@"attachments: userProfilesBeingLoaded is now zero. %lu handlers to run.", (unsigned long)userProfilesLoadedCompletion.count);
//                NSArray *handlers;
//                @synchronized (userProfilesLoadedCompletion) {
//                    handlers = [userProfilesLoadedCompletion copy];
//                    [userProfilesLoadedCompletion removeAllObjects];
//                }
//                for (void(^func)(void) in handlers) dispatch_async(dispatch_get_main_queue(), func);
//            }
        };
        
        if (err) {
            finish();
            NSLog(@"failed to load attachments for posts: %@", err);
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSAlert alertWithError:err] beginSheetModalForWindow:[[NSApp delegate] window] completionHandler:nil];
            });
            return;
        }
        [importContext performBlock:^{
            for (int i = 0; i < data.count; i++) {
                NSArray* subitem = data[i];
                if (![subitem[0] isEqualToString:@"wrb.fr"]) continue;
                GCPost* post = posts[[data[i][6] integerValue]];
                GCCourse* course = [(id)post course];
                
                NSDictionary *paths = GCSchemaFor(kgRPCListAttachmentsForPost);
                NSMutableArray* arr2 = [[NSMutableArray alloc] init];
                NSManagedObjectContext* context = importContext;
                NSArray* items = GCArr(GCField(@[subitem], paths, @"data", nil));
                for (int i = 0; i < items.count; i++) {
                    NSArray* item = items[i];
                    NSString* idStr = GCStr(GCField(item, paths, @"id", @"data"));
                    if (idStr == nil) {
                        NSLog(@"WARNING: while loading attachments, got something that doesn't have an id");
                        NSLog(@"Attachment: %@", item);
                        continue;
                    }
                    
                    NSString* (^repSize)(NSString*) = ^NSString*(NSString* input) {
                        return [input stringByReplacingOccurrencesOfString:@"{size}" withString:@"s720"];
                    };
                    
                    GCAttachment* attachment = [self attachmentWithId:idStr context:context];
                    attachment.name = GCStr(GCField(item, paths, @"name", @"data"));
                    attachment.driveId = GCStr(GCField(item, paths, @"driveId", @"data"));
                    attachment.materialType = GCNum(GCField(item, paths, @"materialType", @"data"));
                    attachment.mimeType = GCStr(GCField(item, paths, @"mimeType", @"data"));
                    attachment.displayIcon = repSize(GCStr(GCField(item, paths, @"displayIcon", @"data")));
                    attachment.link = GCStr(GCField(item, paths, @"link", @"data"));
                    attachment.status = GCNum(GCField(item, paths, @"status", @"data"));
                    attachment.driveFileName = GCStr(GCField(item, paths, @"driveFileName", @"data"));
                    attachment.driveFileThumbnail = repSize(GCStr(GCField(item, paths, @"driveFileThumbnail", @"data")));
                    attachment.driveFileLink = GCStr(GCField(item, paths, @"driveFileLink", @"data"));
                    attachment.driveFileViewerUploadLink = GCStr(GCField(item, paths, @"driveFileViewerUpload", @"data"));
                    attachment.driveShareMode = GCNum(GCField(item, paths, @"driveShareMode", @"data"));
                    attachment.driveInAppEditorLink = GCStr(GCField(item, paths, @"driveInAppPreview", @"data"));
                    attachment.displayType = GCNum(GCField(item, paths, @"displayType", @"data"));
                    
                    // these are apparently temporary images and expire...
                    NSString* icon  = attachment.displayIcon;
                    NSString* thumb = attachment.driveFileThumbnail;
                    dispatch_async(self->networkQueue, ^{
                        if (icon)  [GCImageCache loadImageFromURL:[NSURL URLWithString:icon]  completion:^(NSImage* _, NSError* __){}];
                        if (thumb) [GCImageCache loadImageFromURL:[NSURL URLWithString:thumb] completion:^(NSImage* _, NSError* __){}];
                    });
                    
                    [attachment addPostObject:post];
                    attachment.course = course;
                    
                    [arr2 addObject:attachment];
                }
                
                NSSet* returnedIds = [NSSet setWithArray:[arr2 valueForKey:@"id"]];
                NSFetchRequest* stale = [NSFetchRequest fetchRequestWithEntityName:@"GCAttachment"];
                stale.predicate = [NSPredicate predicateWithFormat:@"ANY post.id == %@ AND NOT (id IN %@)", post.id, returnedIds];
                for (GCCourse* old in [context executeFetchRequest:stale error:NULL]) {
                    [context deleteObject:old];
                }
                
                
            }
            NSError *saveError = nil;
            if ([importContext hasChanges]) {
                [importContext save:&saveError];
            }
            [self pushImportToDisk];
        }];
        finish();
    }];
}
- (void)asyncCommentsWithPosts:(NSArray*)arr {
    if ([arr count] == 0) return;
//    OSAtomicIncrement32(&userProfilesBeingLoaded);
    [[GCDataFetcher main] listCommentsToPosts:arr completion:^(NSArray* data, NSError* err) {
        void(^finish)() = ^{
//            if (OSAtomicDecrement32(&userProfilesBeingLoaded) == 0) {
//                NSLog(@"comments: userProfilesBeingLoaded is now zero. %lu handlers to run.", (unsigned long)userProfilesLoadedCompletion.count);
//                NSArray *handlers;
//                @synchronized (userProfilesLoadedCompletion) {
//                    handlers = [userProfilesLoadedCompletion copy];
//                    [userProfilesLoadedCompletion removeAllObjects];
//                }
//                for (void(^func)(void) in handlers) dispatch_async(dispatch_get_main_queue(), func);
//            }
        };
        
        if (err) {
            finish();
            NSLog(@"failed to load comments for posts: %@", err);
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSAlert alertWithError:err] beginSheetModalForWindow:[[NSApp delegate] window] completionHandler:nil];
            });
            return;
        }
        [importContext performBlock:^{
            for (int i = 0; i < data.count; i++) {
                NSArray* subitem = data[i];
                if (![subitem[0] isEqualToString:@"wrb.fr"]) continue;
                GCPost* post = arr[[data[i][6] integerValue]];
                GCCourse* course = [(id)post course];
                
                NSDictionary *paths = GCSchemaFor(kgRPCListCommentsForPost);
                NSMutableArray* arr = [[NSMutableArray alloc] init];
                NSArray* items = GCArr(GCField(@[subitem], paths, @"data", nil));
                NSMutableOrderedSet *authorIds = [NSMutableOrderedSet orderedSet];
                for (NSArray *it in items) {
                    NSString *aid = GCStr(GCField(it, paths, @"authorId", @"data"));
                    if (aid) [authorIds addObject:aid];
                }
                NSArray *profs = authorIds.count ? [self getUserProfilesWithIds:authorIds.array context:importContext] : @[];
                NSDictionary *profById = [NSDictionary dictionaryWithObjects:profs forKeys:[profs valueForKey:@"id"]];
                for (int i = 0; i < items.count; i++) {
                    NSArray* item = items[i];
                    NSString* idStr = GCStr(GCField(item, paths, @"id", @"data"));
                    if (idStr == nil) {
                        NSLog(@"WARNING: while loading comments, got something that doesn't have an id");
                        NSLog(@"Comment: %@", item);
                        continue;
                    }
                    
                    GCComment* comment = [self commentWithId:idStr context:importContext];
                    
                    comment.submissionRef = GCStr(GCField(item, paths, @"submissionRef", @"data"));
                    comment.type = GCNum(GCField(item, paths, @"type", @"data"));
                    comment.createTime = GCDateFromMs(GCNum(GCField(item, paths, @"createTime", @"data")));
                    comment.updateTime = GCDateFromMs(GCNum(GCField(item, paths, @"updateTime", @"data")));
                    comment.editTime = GCDateFromMs(GCNum(GCField(item, paths, @"editTime", @"data")));
                    comment.status = GCNum(GCField(item, paths, @"status", @"data"));
                    comment.visibility = GCNum(GCField(item, paths, @"visibility", @"data"));
                    comment.apiId = GCStr(GCField(item, paths, @"apiId", @"data"));
                    comment.plainText = GCStr(GCField(item, paths, @"plainText", @"data"));
                    comment.richText = GCStr(GCField(item, paths, @"richText", @"data"));
                    
                    comment.post = post;
                    comment.course = course;
                    comment.author = profById[GCStr(GCField(item, paths, @"authorId", @"data"))];
                    
                    [arr addObject:comment];
                }
                
                NSSet* returnedIds = [NSSet setWithArray:[arr valueForKey:@"id"]];
                NSFetchRequest* stale = [NSFetchRequest fetchRequestWithEntityName:@"GCComment"];
                stale.predicate = [NSPredicate predicateWithFormat:@"post.id == %@ AND NOT (id IN %@)", post.id, returnedIds];
                for (GCCourse* old in [importContext executeFetchRequest:stale error:NULL]) {
                    [importContext deleteObject:old];
                }
                
                
            }
            NSError *saveError = nil;
            if ([importContext hasChanges]) {
                [importContext save:&saveError];
            }
            [self pushImportToDisk];
        }];
        finish();
    }];
}

// we reuse this logic for every item with a post shape anyway.
- (void)parseValuesForPost:(GCPost*)item shape:(NSArray*)post paths:(NSDictionary*)paths context:(NSManagedObjectContext*)context {
    item.createTime = GCDateFromMs(GCNum(GCShapeField(post, paths, @"createTime", @"post")));
    item.updateTime = GCDateFromMs(GCNum(GCShapeField(post, paths, @"updateTime", @"post")));
    item.editTime   = GCDateFromMs(GCNum(GCShapeField(post, paths, @"editedTime", @"post")));
    item.title      = GCStr(GCShapeField(post, paths, @"title", @"post"));
    item.publishedStatus
                    = GCNum(GCShapeField(post, paths, @"publishedStatus", @"post"));
    item.publishTime= GCDateFromMs(GCNum(GCShapeField(post, paths, @"publishedTime", @"post")));
    item.sortingTime= GCDateFromMs(GCNum(GCShapeField(post, paths, @"sortingTime", @"post")));
    item.integrationName
                    = GCStr(GCShapeField(post, paths, @"integrationName", @"post"));
    item.apiId      = GCStr(GCShapeField(post, paths, @"apiId", @"post"));
    item.topicId    = GCStr(GCShapeField(post, paths, @"topicId", @"post"));
    item.isTargeted = GCNum(GCShapeField(post, paths, @"isTargeted", @"post"));
    item.orderToken = GCStr(GCShapeField(post, paths, @"orderToken", @"post"));
    item.plainText  = GCStr(GCShapeField(post, paths, @"plainText", @"post"));
    item.richText   = GCStr(GCShapeField(post, paths, @"richText", @"post"));
}

- (void)updateCourses {
    [self coursesWereUpdated];
    
    if (![[GCLoginManager main] isLoggedIn]) return;
    [[GCDataFetcher main] listCourses:^(NSArray* courses, NSError* err) {
        if (err) {
            NSLog(@"course refresh failed for %@:", err);
            return;
        }
        
        [importContext performBlock:^{
            NSDictionary *paths = GCSchemaFor(kgRPCListCourses);
            NSMutableArray* arr = [[NSMutableArray alloc] init];
            NSManagedObjectContext* context = importContext;
            //        NSLog(@"courses: %@", courses);
            //        NSLog(@", courses[0][2][2]: %@", courses[0][2][2]);
            //        NSLog(@" gcfield method: %@", GCArr(GCField(courses, paths, @"courses", nil)));
            NSArray* items = GCArr(GCField(courses, paths, @"courses", nil));
            for (int i = 0; i < items.count; i++) {
                NSArray* item = items[i];
                NSString* courseId = GCStr(GCField(item, paths, @"str", @"courses"));
                if (!courseId) {
                    NSLog(@"WARNING: while loading courses, found a course without a courseId.");
                    NSLog(@"Course data: %@", item);
                    continue;
                };
                
                GCCourse* course = [self courseWithId:courseId context:context];
                
                course.id                = courseId;
                course.name              = GCStr(GCField(item, paths, @"name", @"courses"));
                course.section           = GCStr(GCField(item, paths, @"section", @"courses"));
                course.courseDescription = GCStr(GCField(item, paths, @"description", @"courses"));
                course.room              = GCStr(GCField(item, paths, @"room", @"courses"));
                course.enrollmentCode    = GCStr(GCField(item, paths, @"joinCode", @"courses"));
                course.subject           = GCStr(GCField(item, paths, @"subject", @"courses"));
                course.orderToken        = GCStr(GCField(item, paths, @"locationToken", @"courses"));
                if (course.orderToken) {                           // CHANGE 2: guard nil
                    NSData* decodedData = [[NSData alloc] initWithBase64EncodedString:course.orderToken options:0];
                    const unsigned char* bytes = [decodedData bytes];
                    double sortValue = 0.0;
                    for (NSUInteger i = 0; i < decodedData.length; i++) sortValue += bytes[i] / pow(256.0, i + 1);
                    course.orderTokenSortable = @(sortValue);
                }
                course.courseState       = GCNum(GCField(item, paths, @"courseState", @"courses"));
                course.classRole         = GCNum(GCField(item, paths, @"role", @"courses"));
                course.creationTime      = GCDateFromMs(GCNum(GCField(item, paths, @"createTime", @"courses")));
                course.updateTime        = GCDateFromMs(GCNum(GCField(item, paths, @"updateTime", @"courses")));
                
                course.colorPrimary      = GCStr(GCField(item, paths, @"primary", @"courses"));
                course.colorBackground   = GCStr(GCField(item, paths, @"background", @"courses"));
                course.colorForeground   = GCStr(GCField(item, paths, @"foreground", @"courses"));
                course.colorShouldAdjustContrast = GCNum(GCField(item, paths, @"shouldShowWhiteOverlay", @"courses"));
                course.colorFavicon      = GCStr(GCField(item, paths, @"faviconForPage", @"courses"));
                course.banner            = GCStr(GCField(item, paths, @"customBannerUrl", @"courses"))
                ?: GCStr(GCField(item, paths, @"bannerUrl", @"courses"));
                
                // we will set this at the last point we might need to load data.
                if (i == items.count - 1) {
                    GCDataManager* __weak weakSelf = self;
                    [userProfilesLoadedCompletion addObject:^{
                        NSLog(@"setting self courses now");
                        weakSelf.courses = arr;
                    }];
                }
                
                NSMutableOrderedSet* teachersToLoad = [[NSMutableOrderedSet alloc] init];
                [teachersToLoad addObject:GCStr(GCField(item, paths, @"id_3", @"courses"))];
                for (id student in GCArr(GCField(item, paths, @"teachers", @"courses"))) {
                    NSString* sid = GCStr(GCField(student, paths, @"id_5", @"teachers"));
                    if (sid) [teachersToLoad addObject:sid];
                }
                if (teachersToLoad.count)
                    [[course mutableOrderedSetValueForKey: @"teacher"] addObjectsFromArray:[self getUserProfilesWithIds:[teachersToLoad array] context:context]];
                
                NSMutableArray* studentsToLoad = [[NSMutableArray alloc] init];
                for (id student in GCArr(GCField(item, paths, @"students", @"courses"))) {
                    NSString* sid = GCStr(GCField(student, paths, @"id_4", @"students"));
                    if (sid) [studentsToLoad addObject:sid];
                }
                if (studentsToLoad.count) [course addStudents:[NSSet setWithArray:[self getUserProfilesWithIds:studentsToLoad context:context]]];
                
                [arr addObject:course];
            }
            
            NSSet* returnedIds = [NSSet setWithArray:[arr valueForKey:@"id"]];
            NSFetchRequest* stale = [NSFetchRequest fetchRequestWithEntityName:@"GCCourse"];
            stale.predicate = [NSPredicate predicateWithFormat:@"NOT (id IN %@)", returnedIds];
            for (GCCourse* old in [context executeFetchRequest:stale error:NULL]) {
                [context deleteObject:old];
            }
            
            NSError *saveError = nil;
            if ([context hasChanges]) {
                [context save:&saveError];
            }
            [self pushImportToDisk];
            
            // stupid ahh code wwon't allow this to be weak...
            
//            teachersLoadedCompletion = ^(NSError* error) {
//                NSLog(@"loading teachersLoadedCompletion");
//                if (error) {
//                    NSLog(@"an error occurred to teachersLoadedCompletion: %@", error);
//                }
//                dispatch_async(dispatch_get_main_queue(), ^{
//                    ; // Triggers KVO
//                    [[NSNotificationCenter defaultCenter] postNotificationName:kGCNCClassesUpdated object:nil];
//                });
////                weakSelf->teachersLoadedCompletion = nil;
//            };
            //        if ([teachersBeingLoaded count] == 0)
//            teachersLoadedCompletion(saveError);
            NSLog(@"loaded self.courses");
        }];
    }];
}
- (void)updateAnnouncementsForCourseId:(NSString*)courseId {
    if (courseId.length == 0) return;
    
    [[[NSApp delegate] managedObjectContext] performBlock:^{
        NSFetchRequest* req = [NSFetchRequest fetchRequestWithEntityName:@"GCAnnouncement"];
        req.predicate = [NSPredicate predicateWithFormat:@"course.id == %@", courseId];
        req.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"updateTime" ascending:NO]];
        req.relationshipKeyPathsForPrefetching = @[@"author"];
        NSError* err = nil;
        NSArray* result = [[(GCAppDelegate*)[NSApp delegate] managedObjectContext] executeFetchRequest:req error:&err];
        
        if (err) {
            NSLog(@"announcement fetch failed: %@", err);
            _announcements[courseId] = nil;
        } else {
            [self.announcements willChangeValueForKey:courseId];
            self.announcements[courseId] = result;
            [self.announcements didChangeValueForKey:courseId];
            [[NSNotificationCenter defaultCenter] postNotificationName:kGCNCAnnouncementsUpdated object:nil userInfo:@{courseId: courseId}];
        }
    }];
    
    if ([announcementsInFlight containsObject:courseId]) return;
    [announcementsInFlight addObject:courseId];
    
    [[GCDataFetcher main] listAllAnnouncementsInCourse:courseId completion:^(NSArray* rawarraydata, NSError* err) {
        [announcementsInFlight removeObject:courseId];
        if (err) {
            NSLog(@"announcement refresh failed for %@: %@", courseId, err);
            return;
        }
        
        [importContext performBlockAndWait:^{
            NSDictionary *paths = GCSchemaFor(kgRPCListStreamForClass);
            NSMutableArray* arr = [[NSMutableArray alloc] init];
            NSManagedObjectContext* context = importContext;
            NSMutableDictionary* userProfileLoaded = [NSMutableDictionary dictionary];
            //        NSLog(@"courses: %@", courses);
            //        NSLog(@", courses[0][2][2]: %@", courses[0][2][2]);
            //        NSLog(@" gcfield method: %@", GCArr(GCField(courses, paths, @"courses", nil)));
            NSArray* items = GCArr(GCField(rawarraydata, paths, @"data", nil));
            for (int i = 0; i < items.count; i++) {
                NSNumber* type = GCNum(GCField(items[i], paths, @"type", @"data"));
                if ([type integerValue] != 3) {
                    NSLog(@"WARNING: while loading announcements, got something that doesn't have the correct type");
                    NSLog(@"Announcement data: %@", items[i]);
                    continue;
                }
                NSArray* item = GCArr(GCField(items[i], paths, @"announcement", @"data"));
                NSArray* post = GCArr(GCShapeRoot(item, paths, @"post", @"announcement"));
                NSString* announcementId = GCStr(GCShapeField(post, paths, @"id", @"post"));
                if (!announcementId) {
                    NSLog(@"WARNING: while loading announcements, found an announcement without a announcementId.");
                    NSLog(@"Announcement data: %@", item);
                    continue;
                };
                
                GCAnnouncement* announcement = [self announcementWithId:announcementId context:context];
                announcement.id         = announcementId;
                announcement.course     = [self courseWithId:GCStr(GCShapeField(post, paths, @"courseId", @"post")) context:context];
                [self parseValuesForPost:announcement shape:post paths:paths context:context];
                NSString* publisher     = GCStr(GCShapeField(post, paths, @"publisherId", @"post"));
                if (!publisher)publisher= GCStr(GCShapeField(post, paths, @"authorId", @"post"));
                id val;
                if ((val = [userProfileLoaded objectForKey:publisher])) {
                    announcement.author     = val;
                }
                else {
                    val = [self getUserProfileWithId:publisher context:context];
                    [userProfileLoaded setObject:val forKey:publisher];
                    announcement.author     = val;
                }
                [arr addObject:announcement];
            }
            
            NSSet* returnedIds = [NSSet setWithArray:[arr valueForKey:@"id"]];
            NSFetchRequest* stale = [NSFetchRequest fetchRequestWithEntityName:@"GCAnnouncement"];
            stale.predicate = [NSPredicate predicateWithFormat:@"course.id == %@ AND NOT (id IN %@)", courseId, returnedIds];
            for (GCCourse* old in [context executeFetchRequest:stale error:NULL]) {
                [context deleteObject:old];
            }
            
            [self asyncAttachmentsWithPosts:arr];
            [self asyncCommentsWithPosts:arr];
            
            NSError *saveError = nil;
            if ([context hasChanges]) {
                [context save:&saveError];
            }
            [self pushImportToDisk];
            
            // there's the likelihood we're not loading any user profiles
            // so let's check for that
            NSLog(@"userProfilesBeingLoaded before: %d", userProfilesBeingLoaded);
            if (userProfilesBeingLoaded == 0) {
                NSLog(@"loaded announcements FINALLY (user = 0)");
                [self.announcements willChangeValueForKey:courseId];
                self.announcements[courseId] = arr;
                [self.announcements didChangeValueForKey:courseId];
                [[NSNotificationCenter defaultCenter] postNotificationName:kGCNCAnnouncementsUpdated object:nil userInfo:@{courseId: courseId}];
            } else {
                GCDataManager* __weak weakSelf = self;
                [userProfilesLoadedCompletion addObject:^{
                    NSLog(@"loaded announcements FINALLY (waited completion)");
                    [weakSelf.announcements willChangeValueForKey:courseId];
                    weakSelf.announcements[courseId] = arr;
                    [weakSelf.announcements didChangeValueForKey:courseId];
                    [[NSNotificationCenter defaultCenter] postNotificationName:kGCNCAnnouncementsUpdated object:nil userInfo:@{courseId: courseId}];
                }];
            }
            NSLog(@"userProfilesBeingLoaded after: %d", userProfilesBeingLoaded);

            NSLog(@"loaded self.announcements[%@]", courseId);
        }];
        
    }];
}

- (void)coursesWereUpdated {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSFetchRequest *fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"GCCourse"];
        NSError *err = nil;
        NSArray *result = [[[NSApp delegate] managedObjectContext] executeFetchRequest:fetchRequest error:&err];
        
        if (err) {
            NSLog(@"Failed to fetch local courses from Core Data: %@", err);
            _courses = @[];
        } else {
            self.courses = result; // EXC_BAD_ACCESS code=EXC_i386_GPFLT
            [[NSNotificationCenter defaultCenter] postNotificationName:kGCNCClassesUpdated object:nil];
            //NSLog(@"result: %@", result);
            
        }
    });
}



@end
