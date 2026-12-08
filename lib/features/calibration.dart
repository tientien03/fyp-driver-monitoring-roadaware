import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'driver_tracking.dart';
import 'face_placement.dart';

// 1. Baseline, thresholds & settings

class AdaptiveThresholdService {
  const AdaptiveThresholdService();

  AdaptiveThresholds calculate(
    CalibrationBaseline baseline,
    CalibrationConfig config,
  ) => AdaptiveThresholds(
    eyeClosureThreshold: baseline.averageEar * config.eyeClosureRatioMultiplier,
    blinkThreshold: baseline.averageEar * config.blinkDetectionRatioMultiplier,
    yawLeftThreshold: baseline.minYaw - config.yawSafetyMarginDegrees,
    yawRightThreshold: baseline.maxYaw + config.yawSafetyMarginDegrees,
    pitchUpThreshold: baseline.minPitch - config.pitchSafetyMarginDegrees,
    pitchDownThreshold: baseline.maxPitch + config.pitchSafetyMarginDegrees,
    rollLeftThreshold: baseline.minRoll - config.rollSafetyMarginDegrees,
    rollRightThreshold: baseline.maxRoll + config.rollSafetyMarginDegrees,
    prolongedEyeClosureDuration: config.prolongedEyeClosureDuration,
    headDeviationPersistence: config.headDeviationPersistence,
  );
}

class CalibrationSample {
  const CalibrationSample({required this.timestamp, required this.features});

  final DateTime timestamp;
  final FaceFeatures features;
}

class CalibrationBaseline {
  const CalibrationBaseline({
    required this.averageEar,
    required this.minEar,
    required this.maxEar,
    required this.averageBlinkDuration,
    required this.averageYaw,
    required this.averagePitch,
    required this.averageRoll,
    required this.minYaw,
    required this.maxYaw,
    required this.minPitch,
    required this.maxPitch,
    required this.minRoll,
    required this.maxRoll,
    required this.averageFaceCenterX,
    required this.averageFaceCenterY,
    required this.averageFaceScale,
    required this.sampleCount,
    this.blinkCount = 0,
    this.blinksPerMinute,
  });

  final double averageEar;
  final double minEar;
  final double maxEar;
  final double averageBlinkDuration;
  final double averageYaw;
  final double averagePitch;
  final double averageRoll;
  final double minYaw;
  final double maxYaw;
  final double minPitch;
  final double maxPitch;
  final double minRoll;
  final double maxRoll;
  final double averageFaceCenterX;
  final double averageFaceCenterY;
  final double averageFaceScale;
  final int sampleCount;

  /// Natural blinks (closure ≤ 1.2 s) counted during calibration.
  final int blinkCount;

  /// [blinkCount] per minute of valid calibration time; null if no time.
  final double? blinksPerMinute;
}

class AdaptiveThresholds {
  const AdaptiveThresholds({
    required this.eyeClosureThreshold,
    double? blinkThreshold,
    required this.yawLeftThreshold,
    required this.yawRightThreshold,
    required this.pitchUpThreshold,
    required this.pitchDownThreshold,
    required this.rollLeftThreshold,
    required this.rollRightThreshold,
    required this.prolongedEyeClosureDuration,
    required this.headDeviationPersistence,
  }) : blinkThreshold = blinkThreshold ?? eyeClosureThreshold;

  /// Drowsy-eye cutoff (EAR at or below it counts as closed).
  final double eyeClosureThreshold;

  /// Blink cutoff, kept separate so loosening the drowsy-eye cutoff
  /// (27 Nov 2026) does not change the blink count or its score penalty.
  final double blinkThreshold;
  final double yawLeftThreshold;
  final double yawRightThreshold;
  final double pitchUpThreshold;
  final double pitchDownThreshold;
  final double rollLeftThreshold;
  final double rollRightThreshold;
  final Duration prolongedEyeClosureDuration;
  final Duration headDeviationPersistence;
}

class CalibrationResult {
  const CalibrationResult({
    required this.baseline,
    required this.thresholds,
    this.driverBounds,
    this.driverTrackingId,
  });

  final CalibrationBaseline baseline;
  final AdaptiveThresholds thresholds;
  final Rect? driverBounds;
  final int? driverTrackingId;
}

class CalibrationConfig {
  const CalibrationConfig({
    this.targetDuration = const Duration(seconds: 30),
    this.minimumSamples = 10,
    // 27 Nov 2026: 0.80 -> 0.75, fewer false eye-closure warnings.
    this.eyeClosureRatioMultiplier = 0.75,
    this.blinkDetectionRatioMultiplier = 0.80,
    this.yawSafetyMarginDegrees = 13,
    this.pitchSafetyMarginDegrees = 6,
    this.rollSafetyMarginDegrees = 8,
    this.prolongedEyeClosureDuration = const Duration(milliseconds: 800),
    this.headDeviationPersistence = const Duration(milliseconds: 900),
    this.maximumNaturalBlinkDuration = const Duration(milliseconds: 1200),
    this.minimumBrightness = 35,
    this.maximumBrightness = 220,
    this.minimumFaceScale = 0.12,
    this.maximumFaceScale = 0.75,
    this.minimumCenterX = 0.15,
    this.maximumCenterX = 0.85,
    this.minimumCenterY = 0.10,
    this.maximumCenterY = 0.90,
  });

  final Duration targetDuration;
  final int minimumSamples;
  final double eyeClosureRatioMultiplier;
  final double blinkDetectionRatioMultiplier;
  final double yawSafetyMarginDegrees;
  final double pitchSafetyMarginDegrees;
  final double rollSafetyMarginDegrees;
  final Duration prolongedEyeClosureDuration;
  final Duration headDeviationPersistence;
  final Duration maximumNaturalBlinkDuration;
  final double minimumBrightness;
  final double maximumBrightness;
  final double minimumFaceScale;
  final double maximumFaceScale;
  final double minimumCenterX;
  final double maximumCenterX;
  final double minimumCenterY;
  final double maximumCenterY;
}

class CalibrationState {
  const CalibrationState({
    this.progress = 0,
    this.validDuration = Duration.zero,
    this.isRunning = false,
    this.isPaused = true,
    this.isComplete = false,
    this.faceDetected = false,
    this.eyesDetected = false,
    this.headPoseDetected = false,
    this.lightingGood = false,
    this.positionGood = false,
    this.faceScaleGood = false,
    this.currentInstruction = 'Waiting for camera measurements.',
    this.qualityWarning,
    this.sampleCount = 0,
    this.blinkCount = 0,
    this.liveFeatures,
    this.result,
  });

  final double progress;
  final Duration validDuration;
  final bool isRunning;
  final bool isPaused;
  final bool isComplete;
  final bool faceDetected;
  final bool eyesDetected;
  final bool headPoseDetected;
  final bool lightingGood;
  final bool positionGood;
  final bool faceScaleGood;
  final String currentInstruction;
  final String? qualityWarning;
  final int sampleCount;

  /// Natural blinks counted so far in this calibration.
  final int blinkCount;
  final FaceFeatures? liveFeatures;
  final CalibrationResult? result;
}

//  2. Face features (EAR, mouth, head angles)

class FaceFeatureConfig {
  const FaceFeatureConfig({
    this.minimumBrightness = 35,
    this.maximumBrightness = 220,
    this.minimumFaceScale = 0.12,
    this.maximumFaceScale = 0.75,
    this.minimumCenterX = 0.15,
    this.maximumCenterX = 0.85,
    this.minimumCenterY = 0.10,
    this.maximumCenterY = 0.90,
  });

  final double minimumBrightness;
  final double maximumBrightness;
  final double minimumFaceScale;
  final double maximumFaceScale;
  final double minimumCenterX;
  final double maximumCenterX;
  final double minimumCenterY;
  final double maximumCenterY;
}

class FaceFeatures {
  const FaceFeatures({
    required this.leftEar,
    required this.rightEar,
    required this.averageEar,
    required this.mouthOpenRatio,
    required this.yaw,
    required this.pitch,
    required this.roll,
    required this.faceCenterX,
    required this.faceCenterY,
    required this.faceScale,
    required this.imageBrightness,
    required this.faceDetected,
    required this.eyesDetected,
    required this.headPoseAvailable,
    required this.lightingGood,
    required this.facePositionGood,
    required this.faceScaleGood,
  });

  final double? leftEar;
  final double? rightEar;
  final double? averageEar;
  final double? mouthOpenRatio;
  final double? yaw;
  final double? pitch;
  final double? roll;
  final double? faceCenterX;
  final double? faceCenterY;
  final double? faceScale;
  final double? imageBrightness;
  final bool faceDetected;
  final bool eyesDetected;
  final bool headPoseAvailable;
  final bool lightingGood;
  final bool facePositionGood;
  final bool faceScaleGood;

  bool get isUsable =>
      faceDetected &&
      eyesDetected &&
      headPoseAvailable &&
      lightingGood &&
      facePositionGood &&
      faceScaleGood;
}

class FaceFeatureService {
  const FaceFeatureService({this.config = const FaceFeatureConfig()});

  final FaceFeatureConfig config;

  FaceFeatures extract(FaceObservation? face) {
    // A fully closed eye can measure exactly 0; that is a valid reading.
    final leftEar = _nonNegativeFinite(face?.leftEyeOpenRatio);
    final rightEar = _nonNegativeFinite(face?.rightEyeOpenRatio);
    final yaw = _finite(face?.headYawDegrees);
    final pitch = _finite(face?.headPitchDegrees);
    final roll = _finite(face?.headRollDegrees);
    final centerX = _unit(face?.faceCenterX);
    final centerY = _unit(face?.faceCenterY);
    final faceScale = _unit(face?.faceScale);
    final brightness = _finite(face?.imageBrightness);
    final bounds = face?.bounds;

    return FaceFeatures(
      leftEar: leftEar,
      rightEar: rightEar,
      averageEar:
          leftEar == null || rightEar == null ? null : (leftEar + rightEar) / 2,
      mouthOpenRatio: _nonNegativeFinite(face?.mouthOpenRatio),
      yaw: yaw,
      pitch: pitch,
      roll: roll,
      faceCenterX: centerX,
      faceCenterY: centerY,
      faceScale: faceScale,
      imageBrightness: brightness,
      faceDetected: face != null,
      eyesDetected: leftEar != null && rightEar != null,
      headPoseAvailable: yaw != null && pitch != null && roll != null,
      lightingGood:
          brightness != null &&
          brightness >= config.minimumBrightness &&
          brightness <= config.maximumBrightness,
      facePositionGood:
          centerX != null &&
          centerY != null &&
          bounds != null &&
          bounds.left > 0 &&
          bounds.top > 0 &&
          bounds.right < 1 &&
          bounds.bottom < 1 &&
          centerX >= config.minimumCenterX &&
          centerX <= config.maximumCenterX &&
          centerY >= config.minimumCenterY &&
          centerY <= config.maximumCenterY,
      faceScaleGood:
          faceScale != null &&
          faceScale >= config.minimumFaceScale &&
          faceScale <= config.maximumFaceScale,
    );
  }

  double? _finite(double? value) =>
      value != null && value.isFinite ? value : null;

  double? _nonNegativeFinite(double? value) =>
      value != null && value.isFinite && value >= 0 ? value : null;

  double? _unit(double? value) =>
      value != null && value.isFinite && value >= 0 && value <= 1
          ? value
          : null;
}

//  3. Live calibration controller

class LiveCalibrationController extends ChangeNotifier {
  LiveCalibrationController({
    this.config = const CalibrationConfig(),
    FaceFeatureService? faceFeatureService,
    AdaptiveThresholdService adaptiveThresholdService =
        const AdaptiveThresholdService(),
  }) : _faceFeatureService =
           faceFeatureService ??
           FaceFeatureService(
             config: FaceFeatureConfig(
               minimumBrightness: config.minimumBrightness,
               maximumBrightness: config.maximumBrightness,
               minimumFaceScale: config.minimumFaceScale,
               maximumFaceScale: config.maximumFaceScale,
               minimumCenterX: config.minimumCenterX,
               maximumCenterX: config.maximumCenterX,
               minimumCenterY: config.minimumCenterY,
               maximumCenterY: config.maximumCenterY,
             ),
           ),
       _adaptiveThresholdService = adaptiveThresholdService;

  final CalibrationConfig config;
  final FaceFeatureService _faceFeatureService;
  final AdaptiveThresholdService _adaptiveThresholdService;
  CalibrationState _state = const CalibrationState();
  CalibrationState get state => _state;

  final List<CalibrationSample> _samples = [];
  final List<Duration> _blinkDurations = [];

  final DriverTargetTracker _driver = DriverTargetTracker();
  Duration _validDuration = Duration.zero;
  DateTime? _lastValidFrameAt;
  DateTime? _blinkStartedAt;
  double? _previousEar;
  double? _openEarReference;

  Timer? _demoTimer;
  bool _demo = false;

  /// True while the demo calibration runs or after it produced the result.
  bool get isDemo => _demo;

  /// Demo version only: fills the progress over [duration] and completes
  /// with [demoBaseline]. No face measurements are taken; live snapshots are
  /// ignored until [start] is called again.
  void startDemo({Duration duration = const Duration(seconds: 3)}) {
    start();
    _demo = true;
    final began = DateTime.now();
    _demoTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      final progress = (DateTime.now().difference(began).inMilliseconds /
              duration.inMilliseconds)
          .clamp(0.0, 1.0);
      final done = progress >= 1;
      if (done) timer.cancel();
      _state = CalibrationState(
        progress: progress,
        validDuration: config.targetDuration * progress,
        isRunning: !done,
        isPaused: false,
        isComplete: done,
        faceDetected: true,
        eyesDetected: true,
        headPoseDetected: true,
        lightingGood: true,
        positionGood: true,
        faceScaleGood: true,
        currentInstruction:
            done
                ? 'Demo calibration complete.'
                : 'Demo calibration: using a typical baseline.',
        result:
            done
                ? CalibrationResult(
                  baseline: demoBaseline,
                  thresholds: _adaptiveThresholdService.calculate(
                    demoBaseline,
                    config,
                  ),
                )
                : null,
      );
      notifyListeners();
    });
  }

  /// A typical forward-looking driver, used only by [startDemo]. It is not
  /// measured from anyone (sampleCount 0).
  static const demoBaseline = CalibrationBaseline(
    averageEar: 0.28,
    minEar: 0.24,
    maxEar: 0.32,
    averageBlinkDuration: 0.15,
    averageYaw: 0,
    averagePitch: 0,
    averageRoll: 0,
    minYaw: -4,
    maxYaw: 4,
    minPitch: -4,
    maxPitch: 4,
    minRoll: -3,
    maxRoll: 3,
    averageFaceCenterX: 0.5,
    averageFaceCenterY: 0.45,
    averageFaceScale: 0.35,
    sampleCount: 0,
  );

  @override
  void dispose() {
    _demoTimer?.cancel();
    super.dispose();
  }

  void start() {
    _demoTimer?.cancel();
    _demo = false;
    _samples.clear();
    _blinkDurations.clear();
    _validDuration = Duration.zero;
    _lastValidFrameAt = null;
    _blinkStartedAt = null;
    _previousEar = null;
    _openEarReference = null;
    _driver.reset();
    _state = const CalibrationState(isRunning: true);
    notifyListeners();
  }

  static const _maxFrameGap = Duration(milliseconds: 500);
  static const _maxFrameCredit = Duration(milliseconds: 250);

  void accept(FacePlacementSnapshot snapshot, {DateTime? receivedAt}) {
    if (_demo || !_state.isRunning || _state.isComplete) return;
    final now = receivedAt ?? DateTime.now();
    final faceStatus =
        snapshot.status == FacePlacementStatus.visible ||
        snapshot.status == FacePlacementStatus.multipleFaces ||
        snapshot.status == FacePlacementStatus.noFace;
    // Calibration is interactive: after a long loss, simply select again.
    if (_driver.status == DriverTrackingStatus.lost) _driver.reset();
    final tracking =
        faceStatus
            ? _driver.update(snapshot.faces, now)
            : DriverTrackingSnapshot.searching;
    final features = _faceFeatureService.extract(tracking.driver);

    if (!features.isUsable) {
      _lastValidFrameAt = _blinkStartedAt = _previousEar = null;
      _state = _snapshotState(
        snapshot.status,
        features,
        paused: true,
        tracking: tracking.status,
      );
    } else {
      final gap = now.difference(_lastValidFrameAt ?? now);
      if (!gap.isNegative && gap <= _maxFrameGap) {
        _validDuration += gap > _maxFrameCredit ? _maxFrameCredit : gap;
      }
      _lastValidFrameAt = now;
      _trackBlink(features.averageEar!, now);
      _samples.add(CalibrationSample(timestamp: now, features: features));
      final ready =
          _validDuration >= config.targetDuration &&
          _samples.length >= config.minimumSamples;
      _state = _snapshotState(
        snapshot.status,
        features,
        paused: false,
        isComplete: ready,
        result: ready ? _calculateResult() : null,
        tracking: tracking.status,
      );
    }
    notifyListeners();
  }

  void _trackBlink(double ear, DateTime now) {
    final prior = _previousEar;
    final reference = _openEarReference;
    if (_blinkStartedAt == null &&
        prior != null &&
        reference != null &&
        prior >= reference * config.blinkDetectionRatioMultiplier &&
        ear < reference * config.blinkDetectionRatioMultiplier) {
      _blinkStartedAt = now;
    } else if (_blinkStartedAt case final startedAt?) {
      if (ear >= (reference ?? ear) * config.blinkDetectionRatioMultiplier) {
        final duration = now.difference(startedAt);
        if (!duration.isNegative &&
            duration <= config.maximumNaturalBlinkDuration) {
          _blinkDurations.add(duration);
        }
        _blinkStartedAt = null;
      }
    }
    if (_blinkStartedAt == null &&
        (reference == null || ear > reference * 0.85)) {
      _openEarReference =
          reference == null ? ear : reference * 0.95 + ear * 0.05;
    }
    _previousEar = ear;
  }

  CalibrationResult _calculateResult() {
    final features = _samples.map((sample) => sample.features).toList();
    final ears = features.map((value) => value.averageEar!).toList();
    final yaws = features.map((value) => value.yaw!).toList();
    final pitches = features.map((value) => value.pitch!).toList();
    final rolls = features.map((value) => value.roll!).toList();
    final baseline = CalibrationBaseline(
      averageEar: _mean(ears),
      minEar: ears.reduce(math.min),
      maxEar: ears.reduce(math.max),
      averageBlinkDuration:
          _blinkDurations.isEmpty
              ? 0
              : _mean(
                    _blinkDurations.map(
                      (value) => value.inMicroseconds.toDouble(),
                    ),
                  ) /
                  Duration.microsecondsPerSecond,
      averageYaw: _mean(yaws),
      averagePitch: _mean(pitches),
      averageRoll: _mean(rolls),
      minYaw: yaws.reduce(math.min),
      maxYaw: yaws.reduce(math.max),
      minPitch: pitches.reduce(math.min),
      maxPitch: pitches.reduce(math.max),
      minRoll: rolls.reduce(math.min),
      maxRoll: rolls.reduce(math.max),
      averageFaceCenterX: _mean(features.map((value) => value.faceCenterX!)),
      averageFaceCenterY: _mean(features.map((value) => value.faceCenterY!)),
      averageFaceScale: _mean(features.map((value) => value.faceScale!)),
      sampleCount: features.length,
      blinkCount: _blinkDurations.length,
      blinksPerMinute:
          _validDuration > Duration.zero
              ? _blinkDurations.length *
                  Duration.microsecondsPerMinute /
                  _validDuration.inMicroseconds
              : null,
    );
    return CalibrationResult(
      baseline: baseline,
      thresholds: _adaptiveThresholdService.calculate(baseline, config),
      driverBounds: _driver.lastKnownBounds,
      driverTrackingId: _driver.snapshot.driver?.trackingId,
    );
  }

  CalibrationState _snapshotState(
    FacePlacementStatus status,
    FaceFeatures features, {
    required bool paused,
    bool isComplete = false,
    CalibrationResult? result,
    DriverTrackingStatus tracking = DriverTrackingStatus.searching,
  }) {
    final instruction = _instruction(status, features, tracking);
    return CalibrationState(
      progress: _progress,
      validDuration: _validDuration,
      isRunning: !isComplete,
      isPaused: paused,
      isComplete: isComplete,
      faceDetected: features.faceDetected,
      eyesDetected: features.eyesDetected,
      headPoseDetected: features.headPoseAvailable,
      lightingGood: features.lightingGood,
      positionGood: features.facePositionGood,
      faceScaleGood: features.faceScaleGood,
      currentInstruction: instruction,
      qualityWarning: paused ? instruction : null,
      sampleCount: _samples.length,
      blinkCount: _blinkDurations.length,
      liveFeatures: features,
      result: result,
    );
  }

  String _instruction(
    FacePlacementStatus status,
    FaceFeatures features,
    DriverTrackingStatus tracking,
  ) {
    if (status == FacePlacementStatus.multipleFaces &&
        tracking != DriverTrackingStatus.tracked) {
      return 'Several faces visible. Selecting the driver: the nearest face '
          'in the driver area. Hold still.';
    }
    if (status == FacePlacementStatus.error ||
        status == FacePlacementStatus.unavailable ||
        status == FacePlacementStatus.stopped) {
      return 'Face analysis is unavailable. Retry the camera.';
    }
    if (status == FacePlacementStatus.noFace || !features.faceDetected) {
      return 'Keep your face clearly visible.';
    }
    if (!features.lightingGood) {
      return 'Improve lighting so your face is clear.';
    }
    if (!features.eyesDetected) {
      return 'Make sure both eyes are visible.';
    }
    if (!features.headPoseAvailable) {
      return 'Look forward naturally.';
    }
    if (!features.facePositionGood) {
      return 'Keep your face centered in the camera.';
    }
    if (!features.faceScaleGood) {
      return features.faceScale != null &&
              features.faceScale! > _faceFeatureService.config.maximumFaceScale
          ? 'Move the phone slightly farther away.'
          : 'Move the phone closer or adjust the camera.';
    }
    return 'Look forward naturally and maintain your normal posture.';
  }

  double get _progress =>
      (_validDuration.inMicroseconds / config.targetDuration.inMicroseconds)
          .clamp(0.0, 1.0);

  double _mean(Iterable<double> values) {
    final list = values.toList();
    if (list.isEmpty) return 0;
    return list.reduce((left, right) => left + right) / list.length;
  }
}
