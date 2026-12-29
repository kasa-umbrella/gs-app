// Trains one capture with an app preset, holding out every 8th photo, and prints one result line.
#include "msplat_c_api.h"
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: bench <capture> <metallib> <fast|standard|quality> <name> [fraction] [every] [until]\n"); return 2; }
    bool fast = !strcmp(argv[3], "fast"), quality = !strcmp(argv[3], "quality");
    msplat_set_metallib_path(argv[2]);
    // Same values as TrainingPreset+Parameters.swift.
    MsplatConfig c = msplat_default_config();
    c.iterations = fast ? 1000 : 2000; c.shDegree = 1; c.shDegreeInterval = fast ? 500 : 1000;
    c.warmupLength = fast ? 200 : 500; c.numDownscales = 0; c.keepCrs = true;
    c.bgColor[0] = c.bgColor[1] = c.bgColor[2] = 0;
    if (argc > 5) c.evidencePruneFraction = atof(argv[5]);
    if (argc > 6) c.evidencePruneEvery = atoi(argv[6]);
    if (argc > 7) c.evidencePruneUntil = atoi(argv[7]);
    MsplatDataset d = msplat_dataset_create(argv[1], quality ? 2 : 4, true, 8);
    MsplatTrainer t = msplat_trainer_create(d, c);
    msplat_sync();
    int peak = 0;
    auto t0 = std::chrono::steady_clock::now();
    for (int i = 0; i < c.iterations; i++) { int n = msplat_trainer_step(t).splatCount; if (n > peak) peak = n; }
    msplat_sync();
    double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    MsplatEvalMetrics m = msplat_trainer_evaluate(t);
    char e[256]; if (msplat_take_gpu_error(e, sizeof e)) { fprintf(stderr, "GPU error: %s\n", e); return 1; }
    printf("RESULT %-9s %-16s time %.2f s  splats %d  peak %d  PSNR %.2f  SSIM %.4f  test %d\n", argv[3], argv[4], s, m.numGaussians, peak, m.psnr, m.ssim, m.numTest);
}
