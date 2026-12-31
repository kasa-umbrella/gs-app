#import "MsplatBridge.h"
#include "msplat_c_api.h"
#include <exception>
#include <vector>

NSErrorDomain const MSPErrorDomain = @"MsplatBridge";

static NSError *MSPMakeError(MSPErrorCode code, NSString *message) {
    return [NSError errorWithDomain:MSPErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// Runs body, turning C++ exceptions and recorded GPU failures into an NSError.
static BOOL MSPGuard(NSError **error, void (^body)(void)) {
    NSError *failure = nil;
    try {
        body();
    } catch (const std::exception &e) {
        failure = MSPMakeError(MSPErrorCodeEngine, [NSString stringWithUTF8String:e.what()] ?: @"msplat error");
    } catch (...) {
        failure = MSPMakeError(MSPErrorCodeEngine, @"msplat error");
    }
    char buffer[512];
    if (msplat_take_gpu_error(buffer, sizeof(buffer))) {
        // A GPU failure wins: whatever the call produced is not trustworthy.
        failure = MSPMakeError(MSPErrorCodeGPU, [NSString stringWithUTF8String:buffer] ?: @"GPU error");
    }
    if (failure) {
        if (error) *error = failure;
        return NO;
    }
    return YES;
}

@implementation MSPConfig
- (instancetype)init {
    if ((self = [super init])) {
        MsplatConfig c = msplat_default_config();
        _iterations = c.iterations;
        _shDegree = c.shDegree;
        _shDegreeInterval = c.shDegreeInterval;
        _warmupLength = c.warmupLength;
        _numDownscales = c.numDownscales;
        _keepCrs = c.keepCrs;
        _backgroundRed = c.bgColor[0];
        _backgroundGreen = c.bgColor[1];
        _backgroundBlue = c.bgColor[2];
        _evidencePruneFraction = c.evidencePruneFraction;
        _evidencePruneEvery = c.evidencePruneEvery;
        _evidencePruneUntil = c.evidencePruneUntil;
        _poseLearningRate = c.poseLr;
        _exposureLearningRate = c.exposureLr;
        _depthWeight = c.depthWeight;
    }
    return self;
}
@end

@implementation MSPTrainer {
    MsplatDataset _dataset;
    MsplatTrainer _trainer;
    NSInteger _cameraCount;
}

+ (void)setMetallibPath:(NSString *)path {
    msplat_set_metallib_path(path.fileSystemRepresentation);
}

+ (void)clearGPUError {
    msplat_take_gpu_error(NULL, 0);
}

- (nullable instancetype)initWithDatasetPath:(NSString *)path
                                   downscale:(float)downscale
                                      config:(MSPConfig *)config
                                       error:(NSError **)error {
    if (!(self = [super init])) return nil;
    MsplatConfig c = msplat_default_config();
    c.iterations = (int)config.iterations;
    c.shDegree = (int)config.shDegree;
    c.shDegreeInterval = (int)config.shDegreeInterval;
    c.warmupLength = (int)config.warmupLength;
    c.numDownscales = (int)config.numDownscales;
    c.keepCrs = config.keepCrs;
    c.bgColor[0] = config.backgroundRed;
    c.bgColor[1] = config.backgroundGreen;
    c.bgColor[2] = config.backgroundBlue;
    c.evidencePruneFraction = config.evidencePruneFraction;
    c.evidencePruneEvery = (int)config.evidencePruneEvery;
    c.evidencePruneUntil = (int)config.evidencePruneUntil;
    c.poseLr = config.poseLearningRate;
    c.exposureLr = config.exposureLearningRate;
    c.depthWeight = config.depthWeight;

    __block MsplatDataset dataset = NULL;
    __block MsplatTrainer trainer = NULL;
    __block NSInteger count = 0;
    const char *cpath = path.fileSystemRepresentation;
    BOOL ok = MSPGuard(error, ^{
        dataset = msplat_dataset_create(cpath, downscale, false, 8);
        count = msplat_dataset_num_train(dataset);
        trainer = msplat_trainer_create(dataset, c);
        msplat_sync();
    });
    if (!ok) {
        if (trainer) msplat_trainer_destroy(trainer);
        if (dataset) msplat_dataset_destroy(dataset);
        return nil;
    }
    _dataset = dataset;
    _trainer = trainer;
    _cameraCount = count;
    return self;
}

- (void)dealloc {
    try {
        if (_trainer) msplat_trainer_destroy(_trainer);
        if (_dataset) msplat_dataset_destroy(_dataset);
    } catch (...) {
    }
    msplat_take_gpu_error(NULL, 0);
}

- (NSInteger)iteration { return msplat_trainer_iteration(_trainer); }
- (NSInteger)splatCount { return msplat_trainer_splat_count(_trainer); }
- (NSInteger)cameraCount { return _cameraCount; }

- (BOOL)stepWithError:(NSError **)error {
    MsplatTrainer t = _trainer;
    return MSPGuard(error, ^{ msplat_trainer_step(t); });
}

- (void)cameraPoseAtIndex:(NSInteger)index matrix:(float *)matrix16 {
    msplat_dataset_camera_pose(_dataset, (int)index, matrix16);
}

- (nullable NSData *)renderRGBAFromPose:(const float *)matrix16
                       referenceCamera:(NSInteger)index
                                 width:(NSInteger *)width
                                height:(NSInteger *)height
                                 error:(NSError **)error {
    MsplatTrainer t = _trainer;
    __block NSMutableData *data = nil;
    __block int w = 0, h = 0;
    BOOL ok = MSPGuard(error, ^{
        msplat_trainer_render_pose_to_buffer(t, matrix16, (int)index, NULL, &w, &h);
        data = [NSMutableData dataWithLength:(NSUInteger)w * (NSUInteger)h * 4];
        msplat_trainer_render_pose_to_buffer(t, matrix16, (int)index, (uint8_t *)data.mutableBytes, &w, &h);
        msplat_sync();
    });
    if (!ok) return nil;
    if (width) *width = w;
    if (height) *height = h;
    return data;
}

- (BOOL)saveCheckpointToPath:(NSString *)path error:(NSError **)error {
    MsplatTrainer t = _trainer;
    const char *cpath = path.fileSystemRepresentation;
    return MSPGuard(error, ^{
        msplat_sync();
        msplat_trainer_save_checkpoint(t, cpath);
    });
}

- (BOOL)loadCheckpointFromPath:(NSString *)path error:(NSError **)error {
    MsplatTrainer t = _trainer;
    const char *cpath = path.fileSystemRepresentation;
    return MSPGuard(error, ^{
        msplat_trainer_load_checkpoint(t, cpath);
        msplat_sync();
    });
}

- (BOOL)exportPlyToPath:(NSString *)path error:(NSError **)error {
    MsplatTrainer t = _trainer;
    const char *cpath = path.fileSystemRepresentation;
    return MSPGuard(error, ^{
        msplat_sync();
        msplat_trainer_export_ply(t, cpath);
    });
}

@end
