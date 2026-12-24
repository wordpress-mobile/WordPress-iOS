#import "PostCategoryService.h"
#import "WordPress-Swift.h"
@import WordPressData;
@import WordPressKit;

NS_ASSUME_NONNULL_BEGIN

@implementation PostCategoryService

- (instancetype)initWithCoreDataStack:(id<CoreDataStack>)coreDataStack
{
    if ((self = [super init])) {
        _coreDataStack = coreDataStack;
    }
    return self;
}

- (NSError *)serviceErrorNoBlog
{
    return [NSError errorWithDomain:NSStringFromClass([self class])
                               code:PostCategoryServiceErrorsBlogNotFound
                           userInfo:nil];
}

- (NSError *)serviceErrorCategoryNotFound
{
    return [NSError errorWithDomain:NSStringFromClass([self class])
                               code:PostCategoryServiceErrorsCategoryNotFound
                           userInfo:nil];
}

- (NSError *)serviceErrorNoRemote
{
    NSString *description = NSLocalizedStringWithDefaultValue(@"taxonomy.error.noRemote",
                                                              nil,
                                                              [NSBundle mainBundle],
                                                              @"Sign in to WordPress.com again to update this site.",
                                                              @"Error message when categories or tags of a site can't be updated because the WordPress.com sign-in is no longer valid.");
    return [NSError errorWithDomain:NSStringFromClass([self class])
                               code:PostCategoryServiceErrorsNoRemoteForBlog
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

- (void)syncCategoriesForBlog:(Blog *)blog
                      success:(nullable void (^)(void))success
                      failure:(nullable void (^)(NSError *error))failure
{
    id<TaxonomyServiceRemote> remote = [self remoteForBlog:blog];
    if (!remote) {
        if (failure) {
            failure([self serviceErrorNoRemote]);
        }
        return;
    }
    NSManagedObjectID *blogID = blog.objectID;
    [remote getCategoriesWithSuccess:^(NSArray *categories) {
                               NSError * __block error = nil;
                               [self.coreDataStack performAndSaveUsingBlock:^(NSManagedObjectContext *context) {
                                   Blog *blog = (Blog *)[context existingObjectWithID:blogID error:nil];
                                   if (!blog) {
                                       error = [self serviceErrorNoBlog];
                                       return;
                                   }
                                   [self mergeCategories:categories forBlog:blog inContext:context];
                               } completion: ^{
                                   if (error) {
                                       if (failure) {
                                           failure(error);
                                       }
                                   } else {
                                       if (success) {
                                           success();
                                       }
                                   }
                               } onQueue: dispatch_get_main_queue()];
                           } failure:failure];
}

- (void)syncCategoriesForBlog:(Blog *)blog
                       number:(nullable NSNumber *)number
                       offset:(nullable NSNumber *)offset
                      success:(nullable void (^)(NSArray <PostCategory *> *categories))success
                      failure:(nullable void (^)(NSError *error))failure
{
    id<TaxonomyServiceRemote> remote = [self remoteForBlog:blog];
    if (!remote) {
        if (failure) {
            failure([self serviceErrorNoRemote]);
        }
        return;
    }
    RemoteTaxonomyPaging *paging = [[RemoteTaxonomyPaging alloc] init];
    paging.number = number ?: @(100);
    paging.offset = offset ?: @(0);
    NSManagedObjectID *blogID = blog.objectID;
    [remote getCategoriesWithPaging:paging
                            success:^(NSArray<RemotePostCategory *> *categories) {
                                [self.coreDataStack performAndSaveUsingBlock:^(NSManagedObjectContext *context) {
                                    Blog *blog = (Blog *)[context existingObjectWithID:blogID error:nil];
                                    if (!blog) {
                                        if (failure) {
                                            failure([self serviceErrorNoBlog]);
                                        }
                                        return;
                                    }
                                    [self mergeCategories:categories forBlog:blog inContext:context];
                                } completion: ^{
                                    if (success) {
                                        NSManagedObjectContext *context = [self.coreDataStack mainContext];
                                        NSArray *postCategories = [categories wp_map:^id(RemotePostCategory *obj) {
                                            return [PostCategory lookupWithBlogObjectID:blogID categoryID:obj.categoryID inContext:context];
                                        }];
                                        success(postCategories);
                                    }
                                } onQueue: dispatch_get_main_queue()];
                            } failure:failure];
}

- (void)createCategoryWithName:(NSString *)name
        parentCategoryObjectID:(nullable NSManagedObjectID *)parentCategoryObjectID
               forBlogObjectID:(NSManagedObjectID *)blogObjectID
                       success:(void (^)(PostCategory *category))success
                       failure:(void (^)(NSError *error))failure
{
    NSParameterAssert(name != nil);
    Blog * __block blog = nil;

    RemotePostCategory *remoteCategory = [RemotePostCategory new];
    remoteCategory.name = name;

    [self.coreDataStack.mainContext performBlockAndWait:^{
        blog = [self.coreDataStack.mainContext existingObjectWithID:blogObjectID error:nil];
        if (parentCategoryObjectID) {
            PostCategory *parent = [self.coreDataStack.mainContext existingObjectWithID:parentCategoryObjectID error:nil];
            remoteCategory.parentID = parent.categoryID;
        }
    }];

    id<TaxonomyServiceRemote> remote = [self remoteForBlog:blog];
    if (!remote) {
        if (failure) {
            failure([self serviceErrorNoRemote]);
        }
        return;
    }
    [remote createCategory:remoteCategory
                   success:^(RemotePostCategory *receivedCategory) {
                       NSError * __block error = nil;
                       [self.coreDataStack performAndSaveUsingBlock:^(NSManagedObjectContext *context) {
                           Blog *blog = [context existingObjectWithID:blogObjectID error:nil];
                           if (!blog) {
                               error = [self serviceErrorNoBlog];
                               return;
                           }
                           PostCategory *newCategory = [PostCategory createWithBlogObjectID:blogObjectID inContext:context];
                           newCategory.categoryID = receivedCategory.categoryID;
                           if ([remote isKindOfClass:[TaxonomyServiceRemoteXMLRPC class]]) {
                               newCategory.categoryName = remoteCategory.name;
                               newCategory.parentID = remoteCategory.parentID;
                           } else {
                               newCategory.categoryName = receivedCategory.name;
                               newCategory.parentID = receivedCategory.parentID;
                           }
                           if (newCategory.parentID == nil) {
                               newCategory.parentID = @0;
                           }
                       } completion:^{
                           // Deliver exactly one callback. `failure` is invoked from the
                           // main-queue completion (not the background save block) so the
                           // no-blog path matches the threading of the success path.
                           if (error) {
                               failure(error);
                           } else {
                               PostCategory *newCategory = [PostCategory lookupWithBlogObjectID:blogObjectID
                                                                           categoryID:receivedCategory.categoryID
                                                                            inContext:[self.coreDataStack mainContext]];
                               if (newCategory) {
                                   success(newCategory);
                               } else {
                                   // The category was created remotely but couldn't be
                                   // resolved locally (e.g. the response had no usable ID).
                                   // Report failure rather than dropping the callback.
                                   failure([self serviceErrorCategoryNotFound]);
                               }
                           }
                           if ([remote isKindOfClass:[TaxonomyServiceRemoteXMLRPC class]]) {
                               // XML-RPC only returns ID, let's fetch the new category as
                               // filters might change the content
                               [self syncCategoriesForBlog:blog success:nil failure:nil];
                           }
                       } onQueue: dispatch_get_main_queue()];
                   } failure:failure];
}

- (void)mergeCategories:(NSArray <RemotePostCategory *> *)remoteCategories forBlog:(Blog *)blog inContext:(NSManagedObjectContext *)context
{
    NSSet *remoteSet = [NSSet setWithArray:[remoteCategories valueForKey:@"categoryID"]];
    NSSet *localSet = [blog.categories valueForKey:@"categoryID"];
    NSMutableSet *toDelete = [localSet mutableCopy];
    [toDelete minusSet:remoteSet];

    if ([toDelete count] > 0) {
        NSSet *blogCategories = [blog.categories copy];
        for (PostCategory *category in blogCategories) {
            if ([toDelete containsObject:category.categoryID]) {
                [context deleteObject:category];
            }
        }
    }

    NSMutableArray *categories = [NSMutableArray arrayWithCapacity:remoteCategories.count];

    for (RemotePostCategory *remoteCategory in remoteCategories) {
        if (remoteCategory.categoryID) {
            PostCategory *category = [PostCategory lookupWithBlogObjectID:blog.objectID categoryID:remoteCategory.categoryID inContext:context];
            if (!category) {
                category = [PostCategory createWithBlogObjectID:blog.objectID inContext:context];
                category.categoryID = remoteCategory.categoryID;
            }
            category.categoryName = remoteCategory.name;
            if (remoteCategory.parentID) {
                category.parentID = remoteCategory.parentID;
            }

            [categories addObject:category];
        }
    }
}

- (nullable id<TaxonomyServiceRemote>)remoteForBlog:(Blog *)blog {
    if ([blog supports:BlogFeatureWpComRESTAPI] && blog.wordPressComRestApi) {
        return [[TaxonomyServiceRemoteREST alloc] initWithWordPressComRestApi:blog.wordPressComRestApi siteID:blog.dotComID];
    }
    if (blog.isMissingRequiredWordPressComToken) {
        return nil;
    }
    // Prefer the core REST API (wp/v2) for self-hosted sites. Some hosts
    // block the XML-RPC term methods, which breaks categories (#25758).
    TaxonomyServiceRemoteCoreREST *coreREST = [[TaxonomyServiceRemoteCoreREST alloc] initWithBlog:blog];
    if (coreREST) {
        return coreREST;
    }
    if (blog.xmlrpcApi) {
        return [[TaxonomyServiceRemoteXMLRPC alloc] initWithApi:blog.xmlrpcApi username:blog.username password:blog.xmlrpcPassword];
    }
    return nil;
}

@end

NS_ASSUME_NONNULL_END
