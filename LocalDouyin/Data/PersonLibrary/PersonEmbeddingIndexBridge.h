#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// hnswlib 封装；向量须 L2 归一化，距离为 1 - innerProduct。
@interface PersonHNSWIndexBridge : NSObject

- (nullable instancetype)initWithDimension:(NSInteger)dimension
                              maxElements:(NSInteger)maxElements
                                        M:(NSInteger)M
                          efConstruction:(NSInteger)efConstruction
                                 efSearch:(NSInteger)efSearch
                                    error:(NSError * _Nullable * _Nullable)error;

- (BOOL)addVector:(const float *)vector internalID:(NSInteger)internalID error:(NSError * _Nullable * _Nullable)error;
- (NSArray<NSNumber *> *)search:(const float *)query k:(NSInteger)k;
- (NSInteger)count;

- (BOOL)saveToPath:(NSString *)path error:(NSError * _Nullable * _Nullable)error;
+ (nullable instancetype)loadFromPath:(NSString *)path
                            dimension:(NSInteger)dimension
                             efSearch:(NSInteger)efSearch
                                error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
