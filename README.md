# Developing an Edge AI Driver Monitoring System Using Computer Vision for Ride-Hailing Fatigue and Distraction Detection - RoadAware

**On-device driver monitoring for ride-hailing drivers.** Fatigue and distraction detection with the phone's front camera: offline, private, real time.

![Platform](https://img.shields.io/badge/platform-Android%207.0%2B-3DDC84)
![Flutter](https://img.shields.io/badge/Flutter-Dart%203.7-02569B)
![Model](https://img.shields.io/badge/model-YOLO26n%20TFLite-111F68)
![Privacy](https://img.shields.io/badge/data-on%20device%20only-2E7D32)

> Final Year Project: *Developing an Edge AI Driver Monitoring System Using Computer Vision for Ride-Hailing Fatigue and Distraction Detection*. Test phone: Huawei P30 (Android 10).

## Why RoadAware

Ride-hailing drivers work long, irregular hours and handle navigation, trip requests and passenger messages on the phone. Working-hour limits and platform records cannot show whether a driver is tired or distracted **right now**, and dedicated in-car monitoring systems are expensive. RoadAware turns the phone the driver already has into a driver monitor, and all processing stays on the phone.

## Features

| | Feature | What it does |
|---|---|---|
| 🎯 | **Personal calibration** | 30 s of live face data gives a personal eye-openness (EAR) and head-pose baseline. The driver can already be driving while it calibrates. |
| 😴 | **Fatigue detection** | Drowsy eyes, yawns and nodding. YOLO detections are confirmed by ML Kit face measurements, and ML Kit alone also catches long eye closures and completed nods. |
| 📱 | **Distraction detection** | Talking or texting on the phone, eating or drinking, grooming, and turning away from the road |
| 🔔 | **Real-time alerts** | Alarm sound, vibration and an on-screen warning, with a cooldown so alerts don't repeat constantly |
| 🧍 | **Driver tracking** | Only the driver's face counts. Passengers are ignored, and a lost driver is found again automatically. |
| 🗺️ | **Background monitoring** | Keeps monitoring over other apps (e.g. Google Maps). A notification and a floating bubble are always visible while it runs. |
| 📊 | **Safety score** | Minute-by-minute score out of 100 that shows what cost the points |
| 📈 | **History & Trends** | Past sessions, charts, risk patterns and CSV export |
| 💡 | **Driving tips** | Rule-based tips, or tips from an on-device AI model (Qwen2.5-1.5B via llama.cpp) |

## How it works

```mermaid
flowchart LR
    CAM[Front camera] --> MLK[ML Kit face mesh<br/>EAR · MAR · head pose]
    CAM --> YOLO[YOLO26n<br/>≤ 1 inference/s]
    MLK --> TRK[Driver tracking<br/>driver vs passengers]
    YOLO --> TRK
    TRK --> RULES[Temporal rules<br/>+ personal calibration]
    RULES --> EVT[Events & alerts]
    RULES --> SCORE[Safety score<br/>per minute]
    EVT --> DB[(Local SQLite)]
    SCORE --> DB
    DB --> UI[History · Summary · Tips]
```

1. **Face analysis** (Google ML Kit) measures eye openness (EAR), mouth openness (MAR) and head angles about five times per second.
2. **The behaviour model** (Ultralytics YOLO26n, INT8 TFLite) classifies the frame about once per second into nine classes:

   | Category | Classes |
   |---|---|
   | Normal | `awake` (display only) |
   | Fatigue | `drowsy_eye`, `yawn`, `nodding` |
   | Distraction | `talking_phone`, `texting_phone`, `eating_drinking`, `hair_and_makeup`, `turning` |

3. **Temporal rules** combine the two, using the driver's personal calibration. For example:
   - **Drowsy eyes:** the model's `drowsy_eye` plus eyes closed for at least 1.5 s, or eyes closed for at least 2.5 s from face analysis alone.
   - **Turning:** the head turned more than 29° for at least 0.9 s. A model `turning` counts only if this happened in the last 2.5 s.
   - **Nodding:** the head drops 12° or more within 1.2 s and comes back up within 3 s. A model `nodding` counts only if such a drop happened in the last 2.5 s.
4. **Events, alerts and the score** come only from the **driver's** boxes. Each session is stored locally.
5. **After the session**, the Session Summary shows the score breakdown and up to four driving tips. The tips come from fixed rules on the stored session totals; on-device AI tips are generated only when the driver asks.

## Safety score

Every minute starts at 100 and loses points for what happened in that minute:

| Cause | Penalty |
|---|---|
| Fatigue share of the minute > 15 / 25 / 40 % | −15 / −25 / −35 |
| Distraction share > 20 / 35 % | −15 / −25 |
| Fatigue warning raised | −20 (once per minute) |
| Texting / turning / talking episode | −15 / −15 / −8 each |
| Yawns > 5 / 10 | −5 / −10 |
| Blinks per minute > 15 / 25 | −5 / −10 |

The session score is the average of its minutes, weighted by the time actually observed:

| Score | Risk |
|---|---|
| ≥ 70 | **Low** |
| 40–69 | **Medium** |
| < 40 | **High** |

Each minute score is kept between 0 and 100. Minutes with less than 30 s of valid camera time are left out of the minute-level analysis, and History & Trends reports the observation coverage (observed time ÷ monitored time). Low coverage produces a tip to improve the camera position.

## Privacy

- 📷 Camera frames are processed in memory and are **never saved or uploaded**.
- 💾 Sessions, events and settings stay in a **local SQLite database** on the phone. They can be exported as CSV or cleared.
- 🚫 No accounts, no cloud sync, no tracking.
- 👁️ Monitoring is never hidden: a notification and a bubble are always visible in the background.

## Tech stack

| Layer | Technology |
|---|---|
| App | Flutter (Dart 3.7+), Material UI, `fl_chart` |
| Behaviour model | Ultralytics YOLO26n via `ultralytics_yolo` (TFLite / LiteRT, CPU) |
| Face analysis | Google ML Kit face mesh and face detection (native Kotlin) |
| Camera | `camera` plugin (foreground), CameraX (background) |
| Background | `flutter_foreground_task` foreground service + overlay bubble |
| Storage | `sqflite` (SQLite, schema v22) |
| On-device AI tips | Qwen2.5-1.5B-Instruct (Q4_0 GGUF) via llama.cpp (C++ / JNI) |

## Getting started

### Prerequisites

- Flutter SDK with Dart **3.7** or later
- Android SDK and NDK **30.0.16248370** (for the llama.cpp build)
- An Android phone, **Android 7.0 (API 24)** or later, with USB debugging turned on

### Build and install

```powershell
# 1. Get the packages
flutter pub get

# 2. Optional: pre-install the on-device AI model (about 940 MB, not in git).
#    Without it, the app offers a one-time download in Settings instead.
powershell -ExecutionPolicy Bypass -File tools\fetch_llm_model.ps1

# 3. Install on the connected phone
flutter install --debug        # or: flutter run
```

### First run

1. Allow the **camera** (and notification / overlay permissions for background monitoring).
2. Mount the phone so it faces the driver.
3. **Setup → Calibration**: look at the road for about 30 s.
4. Monitoring starts automatically after the countdown. Tap the red **End Session** button to stop and see the session summary.

> No car nearby? In **Settings → Demo data → Load demo** you can load 10 synthetic sessions to explore History & Trends.

## Testing

```powershell
flutter analyze     # static analysis
flutter test        # unit and widget tests
```

On-device model benchmark (phone connected over adb):

```powershell
powershell -ExecutionPolicy Bypass -File tools\benchmark_on_device.ps1
```

Automated tests use synthetic data only, never real facial or behavioural data.

## Model training

The behaviour model was trained in [`model training/FYP Model Training.ipynb`](model%20training/FYP%20Model%20Training.ipynb), which runs in **Google Colab** with Google Drive mounted.

| Step | What the notebook does |
|---|---|
| Dataset | Downloads the labelled *Driver Fatigue and Distraction Detection* dataset (version 4, YOLO format) from Roboflow, with train / valid / test splits |
| Data understanding | Split sizes, class distribution, box sizes and sample images |
| Data preparation | Cleans labels and images, checks every image has a label file, and previews the augmentation (flip, small affine, brightness and contrast) |
| Model building | Trains and compares four detectors: **YOLOv8n**, **YOLO26n**, **Faster R-CNN (MobileNetV3-Large 320 FPN)** and **RetinaNet (MobileNetV2-FPN)**, each with a baseline, hyperparameter tuning (Optuna for the TorchVision models) and a final tuned run |
| Evaluation | Overall and per-class precision, recall and mAP, computational efficiency, error analysis, robustness, then a model shortlist |
| Deployment | Exports YOLO26n to TFLite (FP32, W8A32 and INT8) at 416, 512 and 640 px, compares accuracy against latency, and picks **INT8 512 px** (`yolo26n_int8_512.tflite`) as the app default |

The exported models are in [`assets/models/`](assets/models/). To run the notebook again, use your own Roboflow API key (for example from Colab *Secrets*) and point `FYP_FOLDER` to your own Drive folder.

## Project structure

```text
lib/
├── main.dart, app_shell.dart   # entry point, central routing and session control
├── features/                   # one file per feature: detection, calibration,
│                               # risk_rules, driver_tracking, alerts, analytics…
├── screens/                    # all UI: home, setup, calibration, monitoring,
│                               # history, session summary, settings, help
├── data/                       # SQLite database, CSV export, demo data
├── models/                     # domain types (session, detection event)
└── theme/                      # shared theme tokens
android/app/src/main/
├── kotlin/…                    # native channels: ML Kit, CameraX, alerts, LLM
└── cpp/                        # llama.cpp JNI bridge
assets/models/                  # YOLO26n TFLite models (INT8 512 px is the default)
docs/                           # specification (source of truth) and diagrams
test/                           # unit and widget tests
tools/                          # model fetch, benchmark and evaluation scripts
model training/                 # Colab notebook: dataset analysis, training, evaluation, TFLite export
```

## Limitations

- Thresholds and penalties are **prototype values** approved for this project. They are not clinically validated.
- Model accuracy comes from the training dataset. Real-car performance still needs field testing.
- Detection quality depends on lighting, phone placement and whether the face is visible.
- The on-device AI model is large (about 940 MB) and can take tens of seconds to write tips on a mid-range phone. Rule-based tips are always available.
- RoadAware supports driver awareness only.

## Acknowledgements

[Ultralytics YOLO](https://github.com/ultralytics/ultralytics) · [Google ML Kit](https://developers.google.com/ml-kit) · [llama.cpp](https://github.com/ggml-org/llama.cpp) · [Qwen2.5](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct) · Prompt font ([OFL](assets/fonts/OFL.txt))
