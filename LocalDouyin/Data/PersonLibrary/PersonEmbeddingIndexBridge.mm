#import "PersonEmbeddingIndexBridge.h"

#include "hnswlib.h"
#include <memory>
#include <vector>

@interface PersonHNSWIndexBridge () {
    std::unique_ptr<hnswlib::InnerProductSpace> _space;
    std::unique_ptr<hnswlib::HierarchicalNSW<float>> _index;
    NSInteger _dimension;
}
@end

@implementation PersonHNSWIndexBridge

- (nullable instancetype)initWithDimension:(NSInteger)dimension
                              maxElements:(NSInteger)maxElements
                                        M:(NSInteger)M
                          efConstruction:(NSInteger)efConstruction
                                 efSearch:(NSInteger)efSearch
                                    error:(NSError **)error {
    self = [super init];
    if (!self) { return nil; }
    if (dimension <= 0 || maxElements <= 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"PersonHNSWIndexBridge"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"invalid dimension or maxElements"}];
        }
        return nil;
    }
    _dimension = dimension;
    _space = std::make_unique<hnswlib::InnerProductSpace>((size_t)dimension);
    _index = std::make_unique<hnswlib::HierarchicalNSW<float>>(
        _space.get(),
        (size_t)maxElements,
        (size_t)M,
        (size_t)efConstruction
    );
    _index->setEf((size_t)efSearch);
    return self;
}

- (BOOL)addVector:(const float *)vector internalID:(NSInteger)internalID error:(NSError **)error {
    if (!_index || !vector) {
        if (error) {
            *error = [NSError errorWithDomain:@"PersonHNSWIndexBridge"
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"index not ready"}];
        }
        return NO;
    }
    try {
        _index->addPoint(vector, (size_t)internalID);
        return YES;
    } catch (const std::exception &ex) {
        if (error) {
            *error = [NSError errorWithDomain:@"PersonHNSWIndexBridge"
                                         code:3
                                     userInfo:@{NSLocalizedDescriptionKey: @(ex.what())}];
        }
        return NO;
    }
}

- (NSArray<NSNumber *> *)search:(const float *)query k:(NSInteger)k {
    if (!_index || !query || k <= 0) { return @[]; }
    const size_t topK = (size_t)k;
    auto result = _index->searchKnn(query, topK);
    NSMutableArray<NSNumber *> *ids = [NSMutableArray arrayWithCapacity:result.size()];
    while (!result.empty()) {
        [ids addObject:@((NSInteger)result.top().second)];
        result.pop();
    }
    return ids;
}

- (NSInteger)count {
    if (!_index) { return 0; }
    return (NSInteger)_index->cur_element_count;
}

- (BOOL)saveToPath:(NSString *)path error:(NSError **)error {
    if (!_index) { return NO; }
    try {
        _index->saveIndex([path UTF8String]);
        return YES;
    } catch (const std::exception &ex) {
        if (error) {
            *error = [NSError errorWithDomain:@"PersonHNSWIndexBridge"
                                         code:4
                                     userInfo:@{NSLocalizedDescriptionKey: @(ex.what())}];
        }
        return NO;
    }
}

+ (nullable instancetype)loadFromPath:(NSString *)path
                            dimension:(NSInteger)dimension
                             efSearch:(NSInteger)efSearch
                                error:(NSError **)error {
    PersonHNSWIndexBridge *bridge = [[PersonHNSWIndexBridge alloc] init];
    if (!bridge) { return nil; }
    bridge->_dimension = dimension;
    bridge->_space = std::make_unique<hnswlib::InnerProductSpace>((size_t)dimension);
    try {
        bridge->_index = std::make_unique<hnswlib::HierarchicalNSW<float>>(
            bridge->_space.get(),
            [path UTF8String]
        );
        bridge->_index->setEf((size_t)efSearch);
        return bridge;
    } catch (const std::exception &ex) {
        if (error) {
            *error = [NSError errorWithDomain:@"PersonHNSWIndexBridge"
                                         code:5
                                     userInfo:@{NSLocalizedDescriptionKey: @(ex.what())}];
        }
        return nil;
    }
}

@end
