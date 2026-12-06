//
//  GCDataFetcher.m
//  Classroom
//
//  Created by Adithiya Venkatakrishnan on 15/04/2026.
//  Copyright (c) 2026 atomtables. All rights reserved.
//

#import "GCDataFetcher.h"
#import "GCLoginManager.h"
#import "GCDataManager.h"
#import "GCAppDelegate.h"
#import "GCMainWindow.h"
#import "Models.h"

#if !OS_OBJECT_USE_OBJC
#define GC_DISPATCH_RELEASE(obj) if (obj) { dispatch_release(obj); }
#else
#define GC_DISPATCH_RELEASE(obj)
#endif

@interface GCCancellableConnection : NSObject <NSURLConnectionDataDelegate>
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) NSMutableData *receivedData;
@property (nonatomic, strong) NSURLResponse *response;
@property (nonatomic, copy) void (^completionHandler)(NSURLResponse *res, NSData *data, NSError *err);
@property (nonatomic, copy) void (^onCleanup)(GCCancellableConnection *conn);

- (instancetype)initWithRequest:(NSURLRequest *)request
                          queue:(NSOperationQueue *)queue
                     completion:(void (^)(NSURLResponse *res, NSData *data, NSError *err))completion;
- (void)start;
- (void)cancelImmediately;
@end

@implementation GCCancellableConnection

- (instancetype)initWithRequest:(NSURLRequest *)request
                          queue:(NSOperationQueue *)queue
                     completion:(void (^)(NSURLResponse *res, NSData *data, NSError *err))completion {
    self = [super init];
    if (self) {
        _receivedData = [[NSMutableData alloc] init];
        _completionHandler = [completion copy];
        _connection = [[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:NO];
        [_connection setDelegateQueue:queue];
    }
    return self;
}

- (void)start {
    [self.connection start];
}

- (void)finishWithResponse:(NSURLResponse *)res data:(NSData *)data error:(NSError *)err {
    void (^handler)(NSURLResponse *, NSData *, NSError *) = nil;
    void (^cleanup)(GCCancellableConnection *) = nil;
    
    @synchronized (self) {
        handler = self.completionHandler;
        cleanup = self.onCleanup;
        self.completionHandler = nil;
        self.onCleanup = nil;
    }
    
    if (cleanup) {
        cleanup(self);
    }
    if (handler) {
        handler(res, data, err);
    }
}

- (void)cancelImmediately {
    [self.connection cancel];
    NSError *cancelError = [NSError errorWithDomain:NSURLErrorDomain
                                               code:NSURLErrorCancelled
                                           userInfo:nil];
    [self finishWithResponse:nil data:nil error:cancelError];
}

#pragma mark - NSURLConnectionDataDelegate

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    self.response = response;
    [self.receivedData setLength:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    [self.receivedData appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    [self finishWithResponse:self.response data:[self.receivedData copy] error:nil];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    [self finishWithResponse:self.response data:nil error:error];
}

@end

#define null [NSNull null]

@interface GCDataFetcher ()

@property (nonatomic) NSOperationQueue* opQueue;
@property (nonatomic) dispatch_queue_t networkQueue;

@property (atomic) BOOL inited;
@property (nonatomic, strong) NSString* bl;
@property (nonatomic, strong) NSString* fsid;
@property (nonatomic, strong) NSString* attoken;
@property (nonatomic, strong) NSString* batchEndpoint;

@property (nonatomic, strong) NSMutableSet *activeConnections;
@property (nonatomic, assign) NSUInteger loadGeneration;

@end

#define okForHTTP [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~"]


@implementation GCDataFetcher {
    id timer;
    int reqid;
    dispatch_semaphore_t semaphore;
}

+ (instancetype)main {
    static GCDataFetcher* item;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        item = [[GCDataFetcher alloc] init];
    });
    return item;
}

- (id)init {
    self = [super init];
    self.networkQueue = dispatch_queue_create("dev.atomtables.Classroom.networkQueue", DISPATCH_QUEUE_CONCURRENT);
    self.opQueue = [[NSOperationQueue alloc] init];
    semaphore = dispatch_semaphore_create(0);
    self.activeConnections = [[NSMutableSet alloc] init];
    reqid = (rand() % 10000);
    
    return self;
}

#pragma mark - HELPERS

- (NSMutableURLRequest*)makeAuthenticatedRequestWithURL:(NSString*)url {
    NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    
    [req setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10.9; rv:153.0) Gecko/20100101 Firefox/153.0" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"en-US,en;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    [req setValue:@"1" forHTTPHeaderField:@"x-same-domain"];
    [req setValue:@"classroom.google.com" forHTTPHeaderField:@"Alt-Used"];
    [req setValue:@"empty" forHTTPHeaderField:@"Sec-Fetch-Dest"];
    [req setValue:@"cors" forHTTPHeaderField:@"Sec-Fetch-Mode"];
    [req setValue:@"same-origin" forHTTPHeaderField:@"Sec-Fetch-Site"];
    [req setValue:@"u=4" forHTTPHeaderField:@"Priority"];
    [req setValue:@"no-cache" forHTTPHeaderField:@"Pragma"];
    [req setValue:@"no-cache" forHTTPHeaderField:@"Cache-Control"];
    [req setValue:@"https://classroom.google.com" forHTTPHeaderField:@"Origin"];
    [req setValue:[[GCLoginManager main] cookies] forHTTPHeaderField:@"Cookie"];
    
    reqid += 100000;
    
    return req;
}

- (BOOL)startCancellableRequest:(NSURLRequest *)req
                     generation:(NSUInteger)generation
                     completion:(void (^)(NSURLResponse *res, NSData *data, NSError *err))completion {
    GCCancellableConnection *conn = nil;
    
    @synchronized (self.activeConnections) {
        if (generation != self.loadGeneration) {
            if (completion) {
                NSError *cancelErr = [NSError errorWithDomain:NSURLErrorDomain
                                                         code:NSURLErrorCancelled
                                                     userInfo:nil];
                completion(nil, nil, cancelErr);
            }
            return NO;
        }
        
        conn = [[GCCancellableConnection alloc] initWithRequest:req
                                                          queue:self.opQueue
                                                     completion:completion];
        __weak typeof(self) weakSelf = self;
        conn.onCleanup = ^(GCCancellableConnection *finishedConn) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            @synchronized (strongSelf.activeConnections) {
                [strongSelf.activeConnections removeObject:finishedConn];
            }
        };
        
        [self.activeConnections addObject:conn];
        [conn start];
    }
    
    return YES;
}

- (BOOL)stopAllLoading {
    NSSet *connectionsToCancel = nil;
    
    @synchronized (self.activeConnections) {
        self.loadGeneration++;
        connectionsToCancel = [self.activeConnections copy];
        [self.activeConnections removeAllObjects];
    }
    
    for (GCCancellableConnection *conn in connectionsToCancel) {
        [conn cancelImmediately];
    }
    
    return YES;
}

- (BOOL)retrieveRequiredValuesFromScrapedGoogleClassroomPage {
    NSUInteger currentGen;
    @synchronized (self.activeConnections) {
        currentGen = self.loadGeneration;
    }
    
    NSMutableURLRequest* req = [self makeAuthenticatedRequestWithURL:@"https://classroom.google.com/h/st"];
    __block NSURLResponse* res = nil;
    __block NSError* err = nil;
    __block NSData* data = nil;
    
    dispatch_semaphore_t scrapeSem = dispatch_semaphore_create(0);
    BOOL started = [self startCancellableRequest:req generation:currentGen completion:^(NSURLResponse *response, NSData *responseData, NSError *error) {
        res = response;
        data = responseData;
        err = error;
        dispatch_semaphore_signal(scrapeSem);
    }];
    
    if (!started) {
        GC_DISPATCH_RELEASE(scrapeSem);
        return NO;
    }
    
    dispatch_semaphore_wait(scrapeSem, DISPATCH_TIME_FOREVER);
    GC_DISPATCH_RELEASE(scrapeSem);
    
    if (err || ((NSHTTPURLResponse*)res).statusCode != 200) {
        if (err.code != NSURLErrorCancelled) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSAlert alertWithError:err] beginSheetModalForWindow:[[NSApp delegate] window] completionHandler:^(NSModalResponse _){}];
            });
            NSLog(@"retrieveRequiredValuesFromScrapedGoogleClassroomPage err: %@", err);
            NSLog(@"the data: %@", [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]);
            [[GCLoginManager main] refresh];
        }
        dispatch_semaphore_signal(semaphore);
        return NO;
    }
    
    NSString* dataString = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSRange start = [dataString rangeOfString:@"window.WIZ_global_data = "];
    if (start.location == NSNotFound) {
        NSLog(@"retrieveRequiredValuesFromScrapedGoogleClassroomPage err: values not found for WIZ_GLOBAL_DATA");
        dispatch_semaphore_signal(semaphore);
        return NO;
    }
    NSRange end = [dataString rangeOfString:@"\"};</script>" options:0 range:NSMakeRange(start.location, dataString.length - start.location)];
    
    NSString* item = [dataString substringWithRange:NSMakeRange(start.location + start.length, end.location - start.location - start.length + 2)];
    NSDictionary* wizGlobalData = [NSJSONSerialization JSONObjectWithData:[item dataUsingEncoding:NSUTF8StringEncoding]
                                                                  options:0
                                                                    error:&err];
    if (err) {
        [[NSAlert alertWithError:err] beginSheetModalForWindow:[[NSApp delegate] window] completionHandler:^(NSModalResponse _){}];
        NSLog(@"retrieveRequiredValuesFromScrapedGoogleClassroomPage err: %@", err);
        return NO;
    }
    
    self.bl = wizGlobalData[@"cfb2h"];
    self.fsid = wizGlobalData[@"FdrFJe"];
    self.attoken = wizGlobalData[@"SNlM0e"];
    self.batchEndpoint = wizGlobalData[@"Im6cmf"];
    NSAssert(self.bl, @"wiz_global_data.bl was null. Data was read successfully.");
    NSAssert(self.fsid, @"wiz_global_data.fsid was null. Data was read successfully.");
    NSAssert(self.attoken, @"wiz_global_data.attoken was null. Data was read successfully.");
    NSAssert(self.batchEndpoint, @"wiz_global_data.batchEndpoint was null. Data was read successfully.");
    
#warning THIS NEEDS TO BE REPLACED WITH SOMETHING MUCH BETTER, separation of logic (as seen in ap gov)
    NSString *rawProfile = GCStr(wizGlobalData[@"x3UoP"]);
    if ([rawProfile hasPrefix:@"%.@."]) {
        NSString *jsonArrayString = [NSString stringWithFormat:@"[%@", [rawProfile substringFromIndex:4]];
        NSError *profileErr = nil;
        NSArray *x3Arr = GCArr([NSJSONSerialization JSONObjectWithData:[jsonArrayString dataUsingEncoding:NSUTF8StringEncoding]
                                                               options:0
                                                                 error:&profileErr]);
        if (profileErr || x3Arr.count < 5) {
            NSLog(@"Failed to parse x3UoP profile: %@ %@", profileErr, jsonArrayString);
        } else {
            NSArray *idWrapper = GCArr(x3Arr[0]);
            NSString *uid = idWrapper.count > 0 ? GCStr(idWrapper[0]) : nil;
            NSString *fullName = GCStr(x3Arr[1]);
            NSString *email = GCStr(x3Arr[2]);
            NSString *rawPhoto = GCStr(x3Arr[4]);
            
            if (uid.length > 0) {
                NSManagedObjectContext *context = [[NSApp delegate] managedObjectContext]; // Replace with your MOC property
                [context performBlockAndWait:^{
                    NSFetchRequest *fr = [NSFetchRequest fetchRequestWithEntityName:@"GCUserProfile"];
                    fr.predicate = [NSPredicate predicateWithFormat:@"id == %@", uid];
                    fr.fetchLimit = 1;
                    
                    GCUserProfile *profile = [[context executeFetchRequest:fr error:NULL] firstObject];
                    if (!profile) {
                        profile = [NSEntityDescription insertNewObjectForEntityForName:@"GCUserProfile"
                                                                inManagedObjectContext:context];
                        profile.id = uid;
                    }
                    
                    profile.name = fullName;
                    profile.emailAddress = email;
                    extern NSString* GCAddHttpProtocolIfMissingToURLString(NSString* string);
                    profile.photoUrl = GCAddHttpProtocolIfMissingToURLString(rawPhoto);
                    profile.me = @YES;
                    
                    NSError *saveError = nil;
                    if ([context hasChanges] && ![context save:&saveError]) {
                        NSLog(@"saving scraped user profile failed: %@", saveError);
                    }
                    [[GCDataManager shared] performSelector:@selector(pushImportToDisk)];
                    
                    [[GCLoginManager main] setAccountOwner:profile];
                }];
            }
        }
    }
    
    self.inited = true;
    
    NSLog(@"loaded the retrieve: bl %@ fsid %@ attoken %@", self.bl, self.fsid, self.attoken);
    return YES;
}

- (void)makeBatchExecuteCallTo:(NSString*)_id body:(NSArray*)body comp:(void (^)(NSArray* courses, NSError*))comp {
    NSUInteger currentGen;
    @synchronized (self.activeConnections) {
        currentGen = self.loadGeneration;
    }
    
    dispatch_async(self.networkQueue, ^{
        @synchronized (self.activeConnections) {
            if (currentGen != self.loadGeneration) {
                if (comp) {
                    NSError *cancelErr = [NSError errorWithDomain:NSURLErrorDomain
                                                             code:NSURLErrorCancelled
                                                         userInfo:nil];
                    comp(nil, cancelErr);
                }
                return;
            }
        }
        
        if (!self.inited) {
            NSError* error = [NSError errorWithDomain:@"Not ready!" code:-6969 userInfo:nil];
            comp(nil, error);
        };
        NSMutableURLRequest* req = [self makeAuthenticatedRequestWithURL:[NSString stringWithFormat:@"https://classroom.google.com%@/data/batchexecute?rpcids=%@&source-path=%@&f.sid=%@&hl=en&_reqid=%d&bl=%@", self.batchEndpoint, _id, [@"/u/7/h/st" stringByAddingPercentEncodingWithAllowedCharacters:okForHTTP], self.fsid, reqid, self.bl]];
        
        NSError* err;
        NSString* jsonData = [[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:body options:0 error:&err] encoding:NSUTF8StringEncoding]stringByAddingPercentEncodingWithAllowedCharacters:okForHTTP];
        NSData* bodyData = [[NSString stringWithFormat:@"f.req=%@&at=%@&", jsonData, [self.attoken stringByAddingPercentEncodingWithAllowedCharacters:okForHTTP]] dataUsingEncoding:NSUTF8StringEncoding];
        if (err) {
            NSLog(@"there was an error forming a request: %@", err);
            abort();
        }
        
        [req setHTTPMethod:@"POST"];
        [req setValue:@"application/x-www-form-urlencoded;charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        [req setHTTPBody:bodyData];
        
        [self startCancellableRequest:req generation:currentGen completion:^(NSURLResponse* res, NSData* data, NSError* err) {
            if (err){
                if ([err.domain isEqualToString:NSURLErrorDomain] && err.code == NSURLErrorCancelled) {
                    NSLog(@"cancelled");
                } else {
                    NSLog(@"error was received: %@", err);
                    NSAlert* alert = [NSAlert alertWithError:err];
                    dispatch_async(dispatch_get_main_queue(), ^{[alert beginSheetModalForWindow:[[NSApp delegate] window] completionHandler:^(NSModalResponse _){}];});
                };
                
                comp(nil, err);
                return;
            };
            
            NSData* mdata = [data subdataWithRange:NSMakeRange(4, [data length] - 4)];
            
            // we gotta parse out this array
            NSMutableArray* content = [[NSJSONSerialization JSONObjectWithData:mdata
                                                                       options:0
                                                                         error:&err] mutableCopy];
            if (err){
                NSAlert* alert = [NSAlert alertWithError:err];
                dispatch_async(dispatch_get_main_queue(), ^{[alert beginSheetModalForWindow:[[NSApp delegate] window] completionHandler:^(NSModalResponse _){}];});
                NSLog(@"error was received decoding json: %@", err);
                comp(nil, err);
                return;
            };
            
            // the data at [0][2] must be non-null and non-empty for a request to succeed.
            BOOL sawResult = NO;
            for (NSUInteger i = 0; i < content.count; i++) {
                NSArray *row = content[i];
                if (![row isKindOfClass:[NSArray class]] || row.count == 0 ||
                    ![row[0] isEqual:@"wrb.fr"]) continue;
                
                sawResult = YES;
                id raw = row.count > 2 ? row[2] : nil;
                if (![raw isKindOfClass:[NSString class]] || [raw isEqualToString:@"[]\n"]) {
                    NSLog(@"rpc failed, row: %@", row);
                    comp(nil, [NSError errorWithDomain:AppErrorDomain code:DataFetchFailedErrorCode
                                              userInfo:@{NSLocalizedDescriptionKey: @"The client was unable to fetch the necessary data from the server."}]);
                    return;
                }
                
                NSError *parseErr = nil;
                id parsed = [NSJSONSerialization JSONObjectWithData:[raw dataUsingEncoding:NSUTF8StringEncoding]
                                                            options:0 error:&parseErr];
                if (!parsed) {
                    NSLog(@"failed to parse rpc payload: %@", parseErr);
                    comp(nil, parseErr);
                    return;
                }
                
                NSMutableArray *m = [row mutableCopy];
                m[2] = parsed;
                content[i] = m;
            }
            
            if (!sawResult) {
                NSLog(@"no data returned form server");
                comp(nil, [NSError errorWithDomain:AppErrorDomain code:DataFetchFailedErrorCode
                                          userInfo:@{NSLocalizedDescriptionKey: @"The client was unable to fetch the necessary data from the server."}]);
            }
            comp(content, nil);
        }];
    });
}

#pragma mark - PUBLIC

- (BOOL)listCourses:(void (^)(NSArray*, NSError*))comp {
    [(GCMainWindow*)[[NSApp delegate] window] addLoadingItem:@"allCourses" type:@"courses"];
    
    NSArray* bodyJSON = @[@[@[kgRPCListCourses, @"[[null,null,1,1],[1,1,1,1,1,1,1,1,[null,1,null,1,null,1,[1,1,1,1,1,1],null,[1],1,1,1,1,[1,1],[1,1]],1,1,null,null,null,1,null,null,1,null,null,[1,1,1,1,1,1,1],1,1,null,1,null,null,null,[1,1],1,1,1,1,1,1,1,1,null,1,1,[null,null,null,null,1,1,null,null,1,null,null,null,null,null,null,null,null,1,1,1,1,1,1],[1,null,1,1,1,1,1,0,0,1],[1,1,1],[1,1,null,1],1,1,1,[[[1,1,1],1],[[[1,1]]],1],null,1,[1,1],null,null,1,null,[null,null,1],1],[[null,[[1]]],null,null,[1,2,3],null,null,[1,2]]]", null, @"generic"]]];
    
    [self makeBatchExecuteCallTo:kgRPCListCourses body:bodyJSON comp:^(NSArray* courses, NSError* err) {
        if (err) NSLog(@"an error occurred listing courses: %@", err);
        NSLog(@"Courses have been fetched");
        comp(courses, err);
        [(GCMainWindow*)[[NSApp delegate] window] removeLoadingItem:@"allCourses" type:@"courses"];
    }];
    
    return YES;
}

- (BOOL)getUserProfile:(NSString*)userId completion:(void (^)(NSArray* profileData, NSError*))comp {
    return [self getUserProfiles:@[userId] completion:comp];
}
- (BOOL)getUserProfiles:(NSArray*)userIds completion:(void (^)(NSArray* profileData, NSError*))comp {
    for (NSString* userId in userIds) {
        [(GCMainWindow*)[[NSApp delegate] window] addLoadingItem:userId type:@"user profiles"];
    }
    
    NSError* err;
    NSMutableArray* refs = [NSMutableArray arrayWithCapacity:userIds.count];
    for (NSString* userId in userIds)
        [refs addObject:@[null, @[userId]]];
    NSArray* reqItem = @[
                          @[null, null, @1, @0],
                          @[@1, @1, null, @1, null, @1, null, null, @1, @1, @1, @1, null, null, @1],
                          @[@[null, refs]]
                          ];
    
    NSString* reqStr = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:reqItem options:0 error:&err] encoding:NSUTF8StringEncoding];
    NSArray* bodyJSON = @[@[@[kgRPCListPeople, reqStr, null, @"generic"]]];
    
    [self makeBatchExecuteCallTo:kgRPCListPeople body:bodyJSON comp:^(NSArray* item, NSError* err) {
        if (err) NSLog(@"an error occurred getting user profiles: %@", err);
        comp(item, err);
        for (NSString* userId in userIds) {
            [(GCMainWindow*)[[NSApp delegate] window] removeLoadingItem:userId type:@"user profiles"];
        }
    }];
    
    return YES;
}

- (BOOL)listAllAttachmentsToPost:(NSString*)postId course:(NSString*)courseId completion:(void (^)(NSArray*, NSError*))comp {
    [(GCMainWindow*)[[NSApp delegate] window] addLoadingItem:[NSString stringWithFormat:@"attachments:%@", postId] type:@"attachments"];
    
    NSArray* bodyJSON = @[@[@[kgRPCListAttachmentsForPost, [@"[[null,null,1,0],[[\"%@\",[\"%@\"]]],[[null,1,1,1,1,1,null,1,1,1,1,1,1,null,[[1,1,1,1,1],1,1,1,1,1,1],[[1,1,1,1,1],1,1,1,[1,1],1],1,null,1,[[1,1,1,1,1],1,1],1,[[1,1,1,1,1],1]]]]" formatWith:postId, courseId], null, @"generic"]]];
    
    [self makeBatchExecuteCallTo:kgRPCListAttachmentsForPost body:bodyJSON comp:^(NSArray* courses, NSError* err) {
        if (err) NSLog(@"an error occurred listing attachments for post %@ (course %@): %@", postId, courseId, err);
        NSLog(@"Attachments for post %@ (course %@) have been fetched", postId, courseId);
        comp(courses, err);
        [(GCMainWindow*)[[NSApp delegate] window] removeLoadingItem:[NSString stringWithFormat:@"attachments:%@", postId] type:@"attachments"];
    }];
    
    return YES;
}

- (BOOL)listAllAttachmentsToPosts:(NSArray*)posts completion:(void (^)(NSArray*, NSError*))comp {
    NSString* token = [@"attachments:all:%@:%d:%@" formatWith:[posts.firstObject id], [posts count], [posts.lastObject id]];
    [(GCMainWindow*)[[NSApp delegate] window] addLoadingItem:token type:@"attachments"];
    
    NSArray* bodyJSON = @[[@[] mutableCopy]];
    for (int i = 0; i < posts.count; i++) {
        [bodyJSON[0] addObject:@[kgRPCListAttachmentsForPost, [@"[[null,null,1,0],[[\"%@\",[\"%@\"]]],[[null,1,1,1,1,1,null,1,1,1,1,1,1,null,[[1,1,1,1,1],1,1,1,1,1,1],[[1,1,1,1,1],1,1,1,[1,1],1],1,null,1,[[1,1,1,1,1],1,1],1,[[1,1,1,1,1],1]]]]" formatWith:[posts[i] id], [(id)posts[i] course].id], null, [@(i) stringValue]]];
    }
    
    [self makeBatchExecuteCallTo:kgRPCListAttachmentsForPost body:bodyJSON comp:^(NSArray* courses, NSError* err) {
        if (err) NSLog(@"an error occurred listing attachments for many posts (token:%@): %@", token, err);
        NSLog(@"Attachments for many posts (token %@) have been fetched", token);
        comp(courses, err);
        [(GCMainWindow*)[[NSApp delegate] window] removeLoadingItem:token type:@"attachments"];
    }];
    
    return YES;
}

- (BOOL)listAllAnnouncementsInCourse:(NSString *)courseId completion:(void (^)(NSArray *, NSError *))comp {
    [(GCMainWindow*)[[NSApp delegate] window] addLoadingItem:[NSString stringWithFormat:@"announcements:%@", courseId] type:@"announcements"];
    
    NSError* err;
    NSArray* reqItem = @[
                         @[@1000, null, @1, @0],
                         @[@[@[@1, @1, @1, @1, @1, null, null, @[@1, @1, @1, null, @1, @1, @1], @1, @1, @1, @1, @1, @1, null, null, null, null, @1, null, null, null, @1, @[@1], @1, @[null, null, @1, @1, @1, null, @1]], @[@1, @1, @1, @1, @1, @1, @[@1], @1, null, @[@1, @1], @1, @1, null, @1, @[@[@1, @1, @[], @[null, @1]], @1, @1], null, null, null, @1], @[@1, @1], @1, @[@1, @1]], @[@[@1, @1, @1, @1, @1, null, null, @[@1, @1, @1, null, @1, @1, @1],  @1, @1, @1, @1, @1, @1, null, null,  null, null, @1, null,  null,null, @1, @[@1], @1, @[null, null, @1, @1, @1, null, @1]]], @[@[@1, @1, @1, @1, @1, null, null, @[@1, @1, @1, null, @1, @1, @1], @1, @1, @1, @1, @1, @1, null, null, null, null, @1, null, null, null, @1, @[@1], @1, @[null, null, @1, @1, @1, null, @1]], @[@1, @1, @1, @1, @1, @1, @[@1], @1, null, @[@1, @1], @1, @1, null, @1, @[@[@1, @1, @[], @[null, @1]], @1, @1], null, null, null, @1], @[@1]], null, null, @[@[@1, @1, @1, @1, @1,  null, null, @[@1, @1, @1, null, @1, @1, @1], @1, @1, @1, @1, @1, @1, null, null, null, null, @1, null, null, null, @1, @[@1], @1, @[null, null, @1, @1, @1, null, @1]]]],
                         @[@[@[@2,@3], @[@[courseId]], @[@3], @[@2]]]
                         ];
    
    NSString* reqStr = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:reqItem options:0 error:&err] encoding:NSUTF8StringEncoding];
    NSArray* bodyJSON = @[@[@[kgRPCListStreamForClass, reqStr, null, @"generic"]]];
    
    [self makeBatchExecuteCallTo:kgRPCListStreamForClass body:bodyJSON comp:^(NSArray* courses, NSError* err) {
        if (err) NSLog(@"an error occurred listing announcements for course %@: %@", courseId, err);
        NSLog(@"Announcements for course %@ have been fetched", courseId);
        comp(courses, err);
        [(GCMainWindow*)[[NSApp delegate] window] removeLoadingItem:[NSString stringWithFormat:@"announcements:%@", courseId] type:@"announcements"];
    }];
    
    return YES;
}

- (BOOL)listCommentsToPost:(NSString*)postId course:(NSString*)courseId completion:(void (^)(NSArray*, NSError*))comp {
    [(GCMainWindow*)[[NSApp delegate] window] addLoadingItem:[@"comments:%@" formatWith:postId] type:@"comments"];
    
    NSError* err;
    NSArray* reqItem = @[
                         @[@1000, null, @1, @0],
                         @[@1,@1,@1,@1,null,null,@[@1],@1,null,@3,@[@1,null,@1]],
                         @[@[null,null,@[@2,@3]],@[@[/*post id*/postId,@[/*courseid*/courseId]]],null,null,@[@[@2]]]
                         ];
    
    NSString* reqStr = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:reqItem options:0 error:&err] encoding:NSUTF8StringEncoding];
    NSArray* bodyJSON = @[@[@[kgRPCListCommentsForPost, reqStr, null, @"generic"]]];
    
    [self makeBatchExecuteCallTo:kgRPCListCommentsForPost body:bodyJSON comp:^(NSArray* courses, NSError* err) {
        if (err) NSLog(@"an error occurred listing comments for course %@: %@", courseId, err);
        else NSLog(@"comments for course %@ have been fetched", courseId);
        comp(courses, err);
        [(GCMainWindow*)[[NSApp delegate] window] removeLoadingItem:[@"comments:%@" formatWith:postId] type:@"comments"];
    }];
    
    return YES;
}

- (BOOL)listCommentsToPosts:(NSArray*)posts completion:(void (^)(NSArray*, NSError*))comp {
    NSString* token = [@"comments:all:%@:%d:%@" formatWith:[posts.firstObject id], [posts count], [posts.lastObject id]];
    [(GCMainWindow*)[[NSApp delegate] window] addLoadingItem:token type:@"comments"];
    
    NSArray* bodyJSON = @[[@[] mutableCopy]];
    for (int i = 0; i < posts.count; i++) {
        [bodyJSON[0] addObject:@[kgRPCListCommentsForPost, [@"[[100,null,1,0],[1,1,1,1,null,null,[1],1,null,3,[1,null,1]],[[null,null,[2,3]],[[%@,[%@]]],null,null,[[2]]]]" formatWith:[posts[i] id], [posts[i] course].id], null, [@(i) stringValue]]];
    }
    
    [self makeBatchExecuteCallTo:kgRPCListCommentsForPost body:bodyJSON comp:^(NSArray* courses, NSError* err) {
        if (err) NSLog(@"an error occurred listing comments for many posts (token:%@): %@", token, err);
        NSLog(@"comments for many posts (token %@) have been fetched", token);
        comp(courses, err);
        [(GCMainWindow*)[[NSApp delegate] window] removeLoadingItem:token type:@"comments"];
    }];
    
    return YES;
}

@end

#undef null