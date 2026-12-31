// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface UnrarBridge : NSObject
+ (NSArray<NSString *> * _Nullable)extractArchiveAtPath:(NSString *)source
                                           toDirectory:(NSString *)folder
                                          cancellation:(NSProgress *)cancellation
                                                 error:(NSError * _Nullable * _Nullable)failure;
@end
NS_ASSUME_NONNULL_END
