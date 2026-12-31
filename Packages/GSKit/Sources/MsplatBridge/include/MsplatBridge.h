// Objective-C wrapper around the msplat C API.
// Every call catches C++ exceptions and GPU command buffer failures and reports them as NSError.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const MSPErrorDomain;

typedef NS_ERROR_ENUM(MSPErrorDomain, MSPErrorCode) {
    MSPErrorCodeEngine = 1,   // msplat threw an exception
    MSPErrorCodeGPU = 2,      // a Metal command buffer failed
};

@interface MSPConfig : NSObject
@property (nonatomic) NSInteger iterations;
@property (nonatomic) NSInteger shDegree;
@property (nonatomic) NSInteger shDegreeInterval;
@property (nonatomic) NSInteger warmupLength;
@property (nonatomic) NSInteger numDownscales;
@property (nonatomic) BOOL keepCrs;
@property (nonatomic) float backgroundRed;
@property (nonatomic) float backgroundGreen;
@property (nonatomic) float backgroundBlue;
/// Evidence-guided pruning (InstantGS): share of the Gaussians removed each time. 0 turns it off.
@property (nonatomic) float evidencePruneFraction;
@property (nonatomic) NSInteger evidencePruneEvery;
@property (nonatomic) NSInteger evidencePruneUntil;
/// Corrections of each photo's camera, learned together with the scene. 0 turns each off.
/// Step size of camera positions (scene units) and angles (radians).
@property (nonatomic) float poseLearningRate;
/// Step size of the log brightness of each photo, per color channel.
@property (nonatomic) float exposureLearningRate;
/// Weight of the relative error against the depth files named in transforms.json.
@property (nonatomic) float depthWeight;
@end

@interface MSPTrainer : NSObject

/// Path of the default.metallib that matches the running platform. Call once before creating a trainer.
+ (void)setMetallibPath:(NSString *)path;

/// Discards a GPU failure recorded before this point (for example while no trainer was alive).
+ (void)clearGPUError;

/// Loads a nerfstudio dataset (transforms.json) and creates a trainer for it.
- (nullable instancetype)initWithDatasetPath:(NSString *)path
                                   downscale:(float)downscale
                                      config:(MSPConfig *)config
                                       error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSInteger iteration;
@property (nonatomic, readonly) NSInteger splatCount;
@property (nonatomic, readonly) NSInteger cameraCount;

/// Runs one training step.
- (BOOL)stepWithError:(NSError **)error;

/// Camera-to-world matrix (row-major, 16 floats) of a dataset camera, in msplat's normalized coordinates.
- (void)cameraPoseAtIndex:(NSInteger)index matrix:(float *)matrix16;

/// Renders RGBA8 pixels from a pose in msplat's normalized coordinates, using the intrinsics of a dataset camera.
- (nullable NSData *)renderRGBAFromPose:(const float *)matrix16
                       referenceCamera:(NSInteger)index
                                 width:(NSInteger *)width
                                height:(NSInteger *)height
                                 error:(NSError **)error;

- (BOOL)saveCheckpointToPath:(NSString *)path error:(NSError **)error;
- (BOOL)loadCheckpointFromPath:(NSString *)path error:(NSError **)error;
- (BOOL)exportPlyToPath:(NSString *)path error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
