#import <Metal/Metal.h>
NS_ASSUME_NONNULL_BEGIN
@interface OMGpu : NSObject
@property (readonly) id<MTLDevice> device;
@property (readonly) id<MTLCommandQueue> queue;
+ (nullable OMGpu *)gpuWithRegistryID:(uint64_t)rid;
- (nullable id<MTLRenderPipelineState>)pipeline:(NSString *)name format:(MTLPixelFormat)format; // "layer" か "shape"
@end
NS_ASSUME_NONNULL_END
