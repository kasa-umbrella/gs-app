// Trains one capture with an app preset, holding out every 8th photo, and prints one result line.
#include "msplat_c_api.h"
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: bench <capture> <metallib> <fast|standard|quality> <name> [corrections 0|1] [fraction] [every] [until]\n"); return 2; }
    bool fast = !strcmp(argv[3], "fast"), quality = !strcmp(argv[3], "quality");
    msplat_set_metallib_path(argv[2]);
    // Same values as TrainingPreset+Parameters.swift.
    MsplatConfig c = msplat_default_config();
    c.iterations = fast ? 1000 : quality ? 3000 : 2000; c.shDegree = 1; c.shDegreeInterval = fast ? 500 : 1000;
    c.warmupLength = fast ? 200 : 500; c.numDownscales = 0; c.keepCrs = true;
    c.bgColor[0] = c.bgColor[1] = c.bgColor[2] = 0;
    if (argc > 5 && atoi(argv[5])) { c.poseLr = 1e-3f; c.exposureLr = 1e-2f; c.depthWeight = 0.05f; }
    if (argc > 6) c.evidencePruneFraction = atof(argv[6]);
    if (argc > 7) c.evidencePruneEvery = atoi(argv[7]);
    if (argc > 8) c.evidencePruneUntil = atoi(argv[8]);
    MsplatDataset d = msplat_dataset_create(argv[1], quality ? 2 : 4, true, 8);
    MsplatTrainer t = msplat_trainer_create(d, c);
    msplat_sync();
    int peak = 0;
    auto t0 = std::chrono::steady_clock::now();
    for (int i = 0; i < c.iterations; i++) { int n = msplat_trainer_step(t).splatCount; if (n > peak) peak = n; }
    msplat_sync();
    double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    // The held-out photos have camera errors too, so correct them against the finished scene first.
    msplat_trainer_align_test_cameras(t, 60, 2e-3f, 2e-2f);
    msplat_trainer_align_test_cameras(t, 60, 3e-4f, 3e-3f);
    MsplatEvalMetrics m = msplat_trainer_evaluate(t);
    char e[256]; if (msplat_take_gpu_error(e, sizeof e)) { fprintf(stderr, "GPU error: %s\n", e); return 1; }
    printf("RESULT %-9s %-16s time %.2f s  splats %d  peak %d  PSNR %.2f  SSIM %.4f  test %d\n", argv[3], argv[4], s, m.numGaussians, peak, m.psnr, m.ssim, m.numTest);
}
