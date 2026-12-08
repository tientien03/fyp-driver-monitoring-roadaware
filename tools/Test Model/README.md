# Android 模型测试

手机连接 USB、开启 USB 调试并允许电脑授权后，在此文件夹的 PowerShell 执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\run-benchmarks.ps1 -Threads 4 -Runs 100
```

自动扫描 models/ 及子文件夹里的全部 .tflite。新增模型直接放进去，无需修改脚本。使用 TFLite / CPU 4 线程 / XNNPACK，每个模型预热 5 次，再正式测试 100 次。无需安装 APK。

结果保存在 results/时间戳/：每个模型的日志、手机信息和汇总 CSV。每次新建目录，不覆盖历史结果。FPS = 1000 / 平均推理耗时（ms），不含摄像头、预处理和后处理。

| 路径 | 用途 |
|---|---|
| models/ | 原始模型，目前 8 个；best.tflite 和 yolo26n_fp32_640.tflite 哈希不同，都保留 |
| run-benchmarks.ps1 | 日常测速入口 |
| results/ | 各次测试结果；早期散落的记录收在 legacy/ |
| tools/benchmark_model | 手机端 arm64 命令行测速工具 |
| archive/apps/ | 摄像头测试 APK 和旧 benchmark APK |
| archive/android-test/ | 摄像头测试 App 源码、内置模型及原构建文件 |

## Benchmark running logic

The entry point is `run-benchmarks.ps1` on the Windows computer. It coordinates testing through Android Debug Bridge (ADB). The executable `tools/benchmark_model` runs TensorFlow Lite inference on the Android phone; model inference does not run on the computer.

```text
PowerShell: run-benchmarks.ps1
  -> check ADB and exactly one authorized Android device
  -> discover and sort models/**/*.tflite
  -> copy benchmark executable to phone using ADB
  -> for each model, sequentially:
       copy model to phone
       run TFLite CPU inference with XNNPACK enabled
       collect benchmark output and save raw log
       extract average inference latency and calculate throughput
  -> export CSV summary to results/<timestamp>/
```

| Setting | Value / behavior |
|---|---|
| Runtime | TensorFlow Lite Android arm64 command-line benchmark |
| Optimisation | XNNPACK enabled; delegation coverage depends on supported model operations, with other operations handled by the CPU runtime |
| CPU threads | `-Threads`, default 4 |
| Model directory | `-ModelFolder`, default `models/`; recursive discovery, excluding archive and Android App source copies |
| Warmup | 5 requested invocations, excluded from reported inference average |
| Measured runs | `-Runs`, default 30; documented command requests 100 |
| Time limits | Minimum duration 0 seconds; maximum duration 120 seconds per benchmark phase, so check raw logs for actual completed counts |
| Input | Benchmark-generated synthetic tensors; no images or camera stream are supplied by the script |
| Latency | Benchmark's average inference time in microseconds, divided by 1000 to obtain milliseconds |
| FPS / throughput | `1000 / mean latency (ms)`, calculated before rounding; sequential batch-1 results represent inference-only FPS |
| Initialization | Model loading, runtime initialization and warmup are reported separately from the measured inference average |
| Failure handling | Inference failures are marked `FAILED` and testing continues; connection/setup/copy failures stop the script |

Each result directory contains `device.txt` (phone model and Android build fingerprint), per-model raw logs, and `benchmark_cpu<threads>.csv` with model path, threads, requested runs, mean latency, calculated throughput and status. Preserve the raw logs to verify actual run counts and delegate behavior. Preserve the exact benchmark binary and model files to reproduce a measurement; the download URL points to a changing nightly build.

This workflow measures inference speed, not recognition accuracy or complete camera pipeline FPS. For comparisons, use the same runtime binary, phone, settings and thermal conditions, and avoid running multiple benchmarks simultaneously. GPU and NPU performance are not measured by this script.

## 摄像头 App（归档）

archive/apps/DriverModelTest.apk 内置最初的三个 640 模型，不会随 models/ 自动更新；尚未在手机上完成运行验证。原 benchmark APK 曾被 Google Play Protect 拦截，日常测速使用上面的命令行方式即可。

App 支持前后摄像头、模型切换、置信度调节，以及 CPU 4 线程测速。输入为 RGB / 255、114 灰色 letterbox、NCHW Float32 640×640；检测框按标准 YOLO xywh 像素坐标解码，使用按类别 NMS（IoU 0.45）。类别顺序：

awake, drowsy_eye, eating_drinking, hair_and_makeup, nodding, talking_phone, texting_phone, turning, yawn

重新构建：使用 Gradle 8.14.3，运行 gradle -p archive/android-test assembleDebug。SDK 路径在项目的 local.properties 中。App 仅申请相机权限，不保存画面，也没有网络权限。

测速工具来源：https://storage.googleapis.com/tensorflow-nightly-public/prod/tensorflow/release/lite/tools/nightly/latest/android_aarch64_benchmark_model
