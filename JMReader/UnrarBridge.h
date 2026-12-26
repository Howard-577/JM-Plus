#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface UnrarBridge : NSObject
+ (NSArray<NSString *> * _Nullable)extractArchiveAtPath:(NSString *)source
                                           toDirectory:(NSString *)folder
                                                 error:(NSError * _Nullable * _Nullable)failure;
@end
NS_ASSUME_NONNULL_END
