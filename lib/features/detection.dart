import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';
import '../models/detection_event.dart';
import 'driver_tracking.dart';
import 'face_placement.dart';

// Behaviour detection with the YOLO model.
// 1 Detection types & models · 2 Events · 3 Model speed stats
// · 4 Model service · 5 Detection controller & benchmark

// ── 1. Detection types & model options ───────────────────────────────────────

enum BehaviourDetectionStatus {
  waiting,
  processing,
  detections,
  noDetections,
  error,
  unavailable,
  stopped,
}

class BehaviourDetection {
  const BehaviourDetection({
    required this.className,
    required this.confidence,
    required this.normalizedBox,
  });

  final String className;
  final double confidence;
  final Rect normalizedBox;
}

class BehaviourDetectionSnapshot {
  const BehaviourDetectionSnapshot({
    required this.status,
    this.detections = const [],
    this.updatedAt,
    this.timing,
    this.crop,
  });

  final BehaviourDetectionStatus status;

  /// Driver crop used for this result (upright, not mirrored); null = full
  /// frame. Boxes in [detections] are already mapped to the full frame.
  final Rect? crop;
  final List<BehaviourDetection> detections;
  final DateTime? updatedAt;

  /// Measured latency of the inference that produced this result.
  final InferenceTiming? timing;

  static const waiting = BehaviourDetectionSnapshot(
    status: BehaviourDetectionStatus.waiting,
  );
}

abstract interface class BehaviourModelRunner {
  bool get isLoaded;

  Future<List<BehaviourDetection>> predictJpeg(Uint8List jpegBytes);
}

abstract interface class BehaviourDetectionFeed {
  ValueListenable<BehaviourDetectionSnapshot> get behaviourDetections;
}

abstract interface class CameraFrameJpegEncoder {
  /// [crop] (upright, 0–1, same aspect as the frame) is cut out after the
  /// rotation, before the JPEG is made; null = full frame.
  Future<Uint8List> encode(FaceAnalysisFrame frame, {Rect? crop});
}

enum BehaviourModelOption {
  // Only models bundled in assets/models are listed (19 Nov 2026 set). Older
  // ids keep a label in [_retiredLabels] so History records still read well.
  yolo26nW8a32Input416(
    id: 'yolo26n_w8a32_416',
    label: 'YOLO26n · W8A32 · 416 px',
    assetPath: 'assets/models/yolo26n_w8a32_416.tflite',
    description: '2.8 MB',
    architecture: 'YOLO26n',
    quantisation: 'W8A32',
    inputSize: 416,
  ),
  yolo26nW8a32Input512(
    id: 'yolo26n_w8a32_512',
    label: 'YOLO26n · W8A32 · 512 px',
    assetPath: 'assets/models/yolo26n_w8a32_512.tflite',
    description: '2.8 MB',
    architecture: 'YOLO26n',
    quantisation: 'W8A32',
    inputSize: 512,
  ),
  yolo26nW8a32Input640(
    id: 'yolo26n_w8a32_640',
    label: 'YOLO26n · W8A32 · 640 px',
    assetPath: 'assets/models/yolo26n_w8a32_640.tflite',
    description: '2.9 MB',
    architecture: 'YOLO26n',
    quantisation: 'W8A32',
    inputSize: 640,
  ),
  yolo26nInt8Input416(
    id: 'yolo26n_int8_416',
    label: 'YOLO26n · INT8 · 416 px',
    assetPath: 'assets/models/yolo26n_int8_416.tflite',
    description: '2.9 MB',
    architecture: 'YOLO26n',
    quantisation: 'INT8',
    inputSize: 416,
  ),
  yolo26nInt8Input512(
    id: 'yolo26n_int8_512',
    label: 'YOLO26n · INT8 · 512 px',
    assetPath: 'assets/models/yolo26n_int8_512.tflite',
    description: '3.0 MB',
    architecture: 'YOLO26n',
    quantisation: 'INT8',
    inputSize: 512,
  ),
  yolo26nInt8Input640(
    id: 'yolo26n_int8_640',
    label: 'YOLO26n · INT8 · 640 px',
    assetPath: 'assets/models/yolo26n_int8_640.tflite',
    description: '3.0 MB',
    architecture: 'YOLO26n',
    quantisation: 'INT8',
    inputSize: 640,
  ),
  yolo26nFp32Input640(
    id: 'yolo26n_fp32_640',
    label: 'YOLO26n · FP32 · 640 px',
    assetPath: 'assets/models/yolo26n_fp32_640.tflite',
    description: '9.9 MB',
    architecture: 'YOLO26n',
    quantisation: 'FP32',
    inputSize: 640,
  );

  const BehaviourModelOption({
    required this.id,
    required this.label,
    required this.assetPath,
    required this.description,
    required this.architecture,
    required this.quantisation,
    required this.inputSize,
  });

  /// Stable identifier stored with settings and per-session performance.
  final String id;
  final String label;

  /// Bundled .tflite file.
  final String assetPath;
  final String description;

  /// Network, e.g. "YOLO26n".
  final String architecture;

  /// Weight/activation precision, e.g. "W8A32" (8-bit weights, 32-bit
  /// float activations).
  final String quantisation;

  /// Square input image size in pixels.
  final int inputSize;

  static const defaultOption = BehaviourModelOption.yolo26nInt8Input512;

  static BehaviourModelOption? tryFromId(String? id) {
    for (final option in values) {
      if (option.id == id) return option;
    }
    return null;
  }

  /// Display label for a stored id, including models no longer bundled.
  static String labelForId(String id) =>
      tryFromId(id)?.label ?? _retiredLabels[id] ?? id;

  static const _retiredLabels = {
    'yolo26n_fp32': 'YOLO26n · FP32 (TFLite)',
    'yolo26n_fp32_416': 'YOLO26n · FP32 416 px (TFLite)',
    'yolo26n_w8a32': 'YOLO26n · INT8 weights (TFLite)',
    'yolo26n_w8a16_416':
        'YOLO26n · INT8 weights, INT16 activations 416 px (TFLite)',
  };
}

// ── 2. Detection events (categories, duplicate filter) ───────────────────────

enum DetectionEventCategory {
  fatigue('Fatigue'),
  distraction('Distraction');

  const DetectionEventCategory(this.label);

  final String label;
}

DetectionEventCategory categoryForEventType(String eventType) {
  final category = tryCategoryForEventType(eventType);
  if (category == null) {
    throw ArgumentError.value(eventType, 'eventType', 'Unknown event type.');
  }
  return category;
}

DetectionEventCategory? tryCategoryForEventType(String eventType) {
  final normalized = eventType.toLowerCase().replaceAll(
    RegExp(r'[^a-z0-9]'),
    '',
  );
  return switch (normalized) {
    'drowsyeye' || 'yawn' || 'nodding' => DetectionEventCategory.fatigue,
    'eatingdrinking' ||
    'hairandmakeup' ||
    'talkingphone' ||
    'textingphone' ||
    'turning' => DetectionEventCategory.distraction,
    _ => null,
  };
}

/// The model and the face rules can report the same nod / turn / eye
/// closure; one event type is saved at most once within this window.
const duplicateEventWindow = Duration(seconds: 3);

/// Turns fresh model outputs into one local event per continuous class episode.
/// A completed inference frame without a class ends that class's episode.
class DetectionEventTracker {
  DetectionEventTracker({required this.sessionId});

  final int sessionId;
  final Set<String> _activeClasses = {};
  List<String> _lastEnded = const [];

  /// Classes whose episode ended in the last [consume] call: a completed
  /// frame without the class, or a model error/stop.
  List<String> get lastEnded => _lastEnded;

  List<DetectionEvent> consume(BehaviourDetectionSnapshot snapshot) {
    _lastEnded = const [];
    if (snapshot.status == BehaviourDetectionStatus.processing ||
        snapshot.status == BehaviourDetectionStatus.waiting) {
      return const [];
    }
    if (snapshot.status != BehaviourDetectionStatus.detections &&
        snapshot.status != BehaviourDetectionStatus.noDetections) {
      _lastEnded = List.unmodifiable(_activeClasses);
      _activeClasses.clear();
      return const [];
    }

    final current = <String, double>{};
    if (snapshot.status == BehaviourDetectionStatus.detections) {
      for (final detection in snapshot.detections) {
        final className = _canonicalClass(detection.className);
        if (!_countedClasses.contains(className)) continue;
        final prior = current[className];
        if (prior == null || detection.confidence > prior) {
          current[className] = detection.confidence;
        }
      }
    }

    final detectedAt = snapshot.updatedAt ?? DateTime.now();
    final events = <DetectionEvent>[];
    for (final entry in current.entries) {
      if (_activeClasses.add(entry.key)) {
        events.add(
          DetectionEvent(
            sessionId: sessionId,
            eventType: entry.key,
            detectedAt: detectedAt,
            confidence: entry.value.clamp(0, 1).toDouble(),
          ),
        );
      }
    }
    _lastEnded = List.unmodifiable(
      _activeClasses.where((name) => !current.containsKey(name)),
    );
    _activeClasses
      ..clear()
      ..addAll(current.keys);
    return List.unmodifiable(events);
  }

  static String _canonicalClass(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '_');

  // Every model class except `awake`, which is the normal state and only
  // shown on the Monitoring badge (with its confidence), never recorded.
  static const _countedClasses = {
    'drowsy_eye',
    'yawn',
    'nodding',
    'turning',
    'eating_drinking',
    'hair_and_makeup',
    'talking_phone',
    'texting_phone',
  };
}

// ── 3. Model speed statistics ────────────────────────────────────────────────

/// Timing of one behaviour-model inference, measured in the app.
class InferenceTiming {
  const InferenceTiming({required this.encode, required this.inference});

  /// Camera frame to JPEG conversion before the model is called.
  final Duration encode;

  /// Model call as seen from Dart: transfer, pre-processing, network and
  /// post-processing (NMS).
  final Duration inference;

  Duration get total => encode + inference;
}

/// Latency statistics for one model over one monitoring session.
class InferencePerformanceSummary {
  const InferencePerformanceSummary({
    required this.modelId,
    required this.inferenceCount,
    required this.meanMs,
    required this.p50Ms,
    required this.p95Ms,
    required this.minMs,
    required this.maxMs,
    required this.meanEncodeMs,
  });

  final String modelId;
  final int inferenceCount;
  final double meanMs;
  final double p50Ms;
  final double p95Ms;
  final double minMs;
  final double maxMs;
  final double meanEncodeMs;

  /// Mean time from camera frame to model result.
  double get meanEndToEndMs => meanMs + meanEncodeMs;

  /// Frames per second the model call alone could sustain back to back.
  double get inferenceFps => _fps(meanMs);

  /// Frames per second for the whole frame-to-result path (encode + model).
  double get pipelineFps => _fps(meanEndToEndMs);

  /// Frames actually analysed per second of monitoring. The app throttles the
  /// model to about one frame per second, so this stays at or below ~1.
  double? analysedFps(Duration sessionDuration) =>
      sessionDuration.inMilliseconds <= 0
          ? null
          : inferenceCount / (sessionDuration.inMilliseconds / 1000);

  Map<String, Object?> toMap(int sessionId) => {
    'session_id': sessionId,
    'model_id': modelId,
    'inference_count': inferenceCount,
    'mean_ms': meanMs,
    'p50_ms': p50Ms,
    'p95_ms': p95Ms,
    'min_ms': minMs,
    'max_ms': maxMs,
    'mean_encode_ms': meanEncodeMs,
  };

  factory InferencePerformanceSummary.fromMap(Map<String, Object?> map) =>
      InferencePerformanceSummary(
        modelId: map['model_id'] as String,
        inferenceCount: map['inference_count'] as int,
        meanMs: (map['mean_ms'] as num).toDouble(),
        p50Ms: (map['p50_ms'] as num).toDouble(),
        p95Ms: (map['p95_ms'] as num).toDouble(),
        minMs: (map['min_ms'] as num).toDouble(),
        maxMs: (map['max_ms'] as num).toDouble(),
        meanEncodeMs: (map['mean_encode_ms'] as num).toDouble(),
      );
}

double _fps(double ms) => ms <= 0 ? 0 : 1000 / ms;

/// Collects inference timings during a session.
class InferencePerformanceTracker {
  InferencePerformanceTracker(this.modelId);

  final String modelId;
  final List<double> _inferenceMs = [];
  final List<double> _encodeMs = [];

  int get count => _inferenceMs.length;

  double? get latestMs => _inferenceMs.isEmpty ? null : _inferenceMs.last;

  double? get meanMs => _inferenceMs.isEmpty ? null : _mean(_inferenceMs);

  void add(InferenceTiming timing) {
    _inferenceMs.add(timing.inference.inMicroseconds / 1000);
    _encodeMs.add(timing.encode.inMicroseconds / 1000);
  }

  /// Null until at least one inference completed.
  InferencePerformanceSummary? summarize() {
    if (_inferenceMs.isEmpty) return null;
    final sorted = List.of(_inferenceMs)..sort();
    return InferencePerformanceSummary(
      modelId: modelId,
      inferenceCount: sorted.length,
      meanMs: _mean(sorted),
      p50Ms: percentile(sorted, 50),
      p95Ms: percentile(sorted, 95),
      minMs: sorted.first,
      maxMs: sorted.last,
      meanEncodeMs: _mean(_encodeMs),
    );
  }

  static double _mean(List<double> values) =>
      values.reduce((a, b) => a + b) / values.length;

  /// Nearest-rank percentile of an ascending, non-empty list.
  static double percentile(List<double> sorted, double p) {
    final rank = (p / 100 * sorted.length).ceil();
    return sorted[math.max(0, math.min(sorted.length - 1, rank - 1))];
  }
}

/// Cross-session latency comparison for one model.
class ModelPerformanceComparison {
  const ModelPerformanceComparison({
    required this.modelId,
    required this.sessionCount,
    required this.inferenceCount,
    required this.meanMs,
    required this.meanP95Ms,
    required this.meanEncodeMs,
  });

  final String modelId;
  final int sessionCount;
  final int inferenceCount;

  /// Inference-weighted mean latency across sessions.
  final double meanMs;

  /// Average of the per-session p95 values.
  final double meanP95Ms;
  final double meanEncodeMs;

  double get inferenceFps => _fps(meanMs);
  double get pipelineFps => _fps(meanMs + meanEncodeMs);

  /// Groups per-session summaries by model, fastest model first.
  static List<ModelPerformanceComparison> compare(
    Iterable<InferencePerformanceSummary> sessions,
  ) {
    final byModel = <String, List<InferencePerformanceSummary>>{};
    for (final session in sessions) {
      if (session.inferenceCount <= 0) continue;
      byModel.putIfAbsent(session.modelId, () => []).add(session);
    }
    final result = [
      for (final entry in byModel.entries)
        () {
          final items = entry.value;
          final total = items.fold<int>(0, (sum, s) => sum + s.inferenceCount);
          double weighted(double Function(InferencePerformanceSummary) f) =>
              items.fold<double>(0, (sum, s) => sum + f(s) * s.inferenceCount) /
              total;
          return ModelPerformanceComparison(
            modelId: entry.key,
            sessionCount: items.length,
            inferenceCount: total,
            meanMs: weighted((s) => s.meanMs),
            meanP95Ms:
                items.fold<double>(0, (sum, s) => sum + s.p95Ms) / items.length,
            meanEncodeMs: weighted((s) => s.meanEncodeMs),
          );
        }(),
    ]..sort((a, b) => a.meanMs.compareTo(b.meanMs));
    return result;
  }
}

// ── 4. Model service (load model, run on a frame) ────────────────────────────

/// Owns the bundled TFLite behaviour model (run on CPU through the
/// ultralytics_yolo plugin). Predictions are intentionally not mapped to
/// driver states or alerts here.
class BehaviourModelService implements BehaviourModelRunner {
  BehaviourModelService._();

  static final BehaviourModelService instance = BehaviourModelService._();

  BehaviourModelOption _selected = BehaviourModelOption.defaultOption;
  YOLO? _model;
  Future<bool>? _loadOperation;
  String? _lastFailure;

  /// The model that is loaded, or will be loaded by [loadBundledModel].
  BehaviourModelOption get selectedModel => _selected;

  /// Runtime in use, or why loading failed.
  String get runtimeDetail =>
      isLoaded ? 'LiteRT · CPU' : _lastFailure ?? 'Not loaded';

  @override
  bool get isLoaded => _model?.isInitialized ?? false;

  /// Switches to [option], releasing the previous model. Returns whether the
  /// new model loaded. Callers must not switch during a monitoring session.
  Future<bool> selectModel(BehaviourModelOption option) async {
    if (option == _selected) return loadBundledModel();
    await _loadOperation?.catchError((_) => false);
    _selected = option;
    await _release();
    return loadBundledModel();
  }

  Future<bool> loadBundledModel() async {
    if (isLoaded) return true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    final current = _loadOperation;
    if (current != null) return current;

    final operation = _load(_selected);
    _loadOperation = operation;
    try {
      return await operation;
    } finally {
      if (identical(_loadOperation, operation)) _loadOperation = null;
    }
  }

  Future<bool> _load(BehaviourModelOption option) async {
    final model = YOLO(modelPath: option.assetPath, task: YOLOTask.detect);
    try {
      final loaded = await model.loadModel();
      if (!loaded) _lastFailure = 'Model could not be loaded.';
      // Also discard it if the driver picked another model while loading.
      if (!loaded || option != _selected) {
        await model.dispose();
        return false;
      }
      _model = model;
      _lastFailure = null;
      return true;
    } catch (error) {
      _lastFailure = 'Model could not be loaded.';
      debugPrint('Behaviour model load failed: $error');
      try {
        await model.dispose();
      } catch (_) {}
      return false;
    }
  }

  @override
  Future<List<BehaviourDetection>> predictJpeg(Uint8List jpegBytes) async {
    final model = _model;
    if (model == null || !model.isInitialized) {
      throw StateError('The local behavior model is not loaded.');
    }
    // The model runs at the lower `awake` threshold; every other class is
    // filtered back to the usual 0.25 (driver's decision, 24 Nov 2026).
    final response = await model.predict(
      jpegBytes,
      confidenceThreshold: awakeConfidenceThreshold,
    );
    return applyClassThresholds(parseDetections(response['detections']));
  }

  /// Usual minimum confidence for every class (the plugin default).
  static const riskConfidenceThreshold = 0.25;

  /// Lower minimum for `awake` only, so the Monitoring badge can show it more
  /// often. `awake` is display only, so events, score and alerts are the same
  /// as at 0.25.
  static const awakeConfidenceThreshold = 0.15;

  /// Keeps `awake` at [awakeConfidenceThreshold] or above and every other
  /// class at [riskConfidenceThreshold] or above.
  @visibleForTesting
  static List<BehaviourDetection> applyClassThresholds(
    List<BehaviourDetection> detections,
  ) => List.unmodifiable(
    detections.where(
      (d) =>
          d.confidence >=
          (d.className.toLowerCase().trim() == 'awake'
              ? awakeConfidenceThreshold
              : riskConfidenceThreshold),
    ),
  );

  Future<void> _release() async {
    final model = _model;
    _model = null;
    await model?.dispose();
  }

  @visibleForTesting
  Future<void> disposeForTesting() async {
    _loadOperation = null;
    await _release();
  }

  /// Converts the plugin's raw detection maps, skipping malformed entries.
  @visibleForTesting
  static List<BehaviourDetection> parseDetections(Object? rawDetections) {
    if (rawDetections is! List) return const [];
    final detections = <BehaviourDetection>[];
    for (final raw in rawDetections) {
      if (raw case {
        'className': final String className,
        'confidence': final num confidence,
        'normalizedBox': {
          'left': final num left,
          'top': final num top,
          'right': final num right,
          'bottom': final num bottom,
        },
      } when [confidence, left, top, right, bottom].every((v) => v.isFinite)) {
        detections.add(
          BehaviourDetection(
            className: className,
            confidence: confidence.toDouble(),
            normalizedBox: Rect.fromLTRB(
              left.toDouble(),
              top.toDouble(),
              right.toDouble(),
              bottom.toDouble(),
            ),
          ),
        );
      }
    }
    return List.unmodifiable(detections);
  }
}

class AndroidCameraFrameEncoder implements CameraFrameJpegEncoder {
  AndroidCameraFrameEncoder({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('roadaware/model_frame');

  final MethodChannel _channel;

  @override
  Future<Uint8List> encode(FaceAnalysisFrame frame, {Rect? crop}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('Camera model inference is available on Android.');
    }
    final jpeg = await _channel.invokeMethod<Uint8List>('encodeNv21Jpeg', {
      'bytes': frame.bytes,
      'width': frame.width,
      'height': frame.height,
      'rotation': frame.rotation,
      if (crop != null) ...{
        'cropLeft': crop.left,
        'cropTop': crop.top,
        'cropRight': crop.right,
        'cropBottom': crop.bottom,
      },
    });
    if (jpeg == null || jpeg.isEmpty) {
      throw const FormatException('Camera frame encoding returned no image.');
    }
    return jpeg;
  }
}

// ── 5. Detection controller & benchmark ──────────────────────────────────────

class BehaviourDetectionController
    extends ValueNotifier<BehaviourDetectionSnapshot> {
  BehaviourDetectionController(
    this._model,
    this._encoder, {
    DateTime Function()? clock,
    Rect? Function()? cropRegion,
  }) : _clock = clock ?? DateTime.now,
       _cropRegion = cropRegion ?? (() => ModelCropRegion.current),
       super(BehaviourDetectionSnapshot.waiting);

  final BehaviourModelRunner _model;
  final CameraFrameJpegEncoder _encoder;
  final DateTime Function() _clock;

  /// Driver crop for the next frame (adaptive ROI); read once per frame.
  final Rect? Function() _cropRegion;
  DateTime? _lastFrameAt;
  Future<void>? _pending;
  bool _closed = false;

  Future<void> process(FaceAnalysisFrame Function() getFrame) {
    if (_closed || _pending != null) return Future<void>.value();
    final now = _clock();
    if (_lastFrameAt != null &&
        now.difference(_lastFrameAt!) < const Duration(seconds: 1)) {
      return Future<void>.value();
    }
    _lastFrameAt = now;
    if (!_model.isLoaded) {
      value = BehaviourDetectionSnapshot(
        status: BehaviourDetectionStatus.waiting,
      );
      return Future<void>.value();
    }

    final pending = _processFrame(getFrame);
    _pending = pending;
    return pending.whenComplete(() => _pending = null);
  }

  void markUnavailable() {
    if (_closed) return;
    value = const BehaviourDetectionSnapshot(
      status: BehaviourDetectionStatus.unavailable,
    );
  }

  Future<void> _processFrame(FaceAnalysisFrame Function() getFrame) async {
    value = BehaviourDetectionSnapshot(
      status: BehaviourDetectionStatus.processing,
    );
    try {
      final crop = _cropRegion();
      final result = await runTimedInference(
        _model,
        _encoder,
        getFrame(),
        crop: crop,
      );
      final detections = result.detections;
      if (_closed) return;
      value = BehaviourDetectionSnapshot(
        status:
            detections.isEmpty
                ? BehaviourDetectionStatus.noDetections
                : BehaviourDetectionStatus.detections,
        detections: List.unmodifiable(detections),
        updatedAt: _clock(),
        timing: result.timing,
        crop: crop,
      );
    } catch (_) {
      if (!_closed) {
        value = BehaviourDetectionSnapshot(
          status: BehaviourDetectionStatus.error,
        );
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    value = const BehaviourDetectionSnapshot(
      status: BehaviourDetectionStatus.stopped,
    );
    await _pending;
  }
}

Future<({List<BehaviourDetection> detections, InferenceTiming timing})>
runTimedInference(
  BehaviourModelRunner model,
  CameraFrameJpegEncoder encoder,
  FaceAnalysisFrame frame, {
  Rect? crop,
}) async {
  final stopwatch = Stopwatch()..start();
  final jpegBytes = await encoder.encode(frame, crop: crop);
  final encode = stopwatch.elapsed;
  stopwatch.reset();
  final detections = await model.predictJpeg(jpegBytes);
  return (
    detections:
        crop == null
            ? detections
            : List<BehaviourDetection>.unmodifiable(
              detections.map(
                (d) => BehaviourDetection(
                  className: d.className,
                  confidence: d.confidence,
                  normalizedBox: AdaptiveRoiController.toFullFrame(
                    d.normalizedBox,
                    crop,
                  ),
                ),
              ),
            ),
    timing: InferenceTiming(encode: encode, inference: stopwatch.elapsed),
  );
}

class ModelBenchmark {
  const ModelBenchmark._();

  static const defaultRuns = 30;
  static const defaultWarmup = 3;

  /// A uniform grey NV21 frame of a typical front-camera preview size.
  static FaceAnalysisFrame syntheticFrame({
    int width = 640,
    int height = 480,
    int rotation = 270,
  }) {
    final bytes = Uint8List(width * height * 3 ~/ 2)
      ..fillRange(0, width * height * 3 ~/ 2, 128);
    return FaceAnalysisFrame(
      bytes: bytes,
      width: width,
      height: height,
      rotation: rotation,
    );
  }

  /// Warm-up runs (first-run shader compilation, caches) are not recorded.
  static Future<InferencePerformanceSummary?> run({
    required BehaviourModelRunner model,
    required CameraFrameJpegEncoder encoder,
    required String modelId,
    int runs = defaultRuns,
    int warmup = defaultWarmup,
    FaceAnalysisFrame? frame,
  }) async {
    final input = frame ?? syntheticFrame();
    for (var i = 0; i < warmup; i++) {
      await runTimedInference(model, encoder, input);
    }
    final tracker = InferencePerformanceTracker(modelId);
    for (var i = 0; i < runs; i++) {
      final result = await runTimedInference(model, encoder, input);
      tracker.add(result.timing);
    }
    return tracker.summarize();
  }
}
