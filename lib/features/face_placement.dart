import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'driver_tracking.dart';

// Face analysis (Android ML Kit) and face placement checks.
// 0 On/off setting · 1 Face data · 2 Placement snapshot · 3 Android analyzer
// · 4 Frame converter · 5 Placement controller · 6 Overlay

// ── 0. Face analysis setting (Settings → Detection) ───────────────────────────

/// Face analysis (ML Kit) on or off. Off = model-only detection: no
/// calibration, and YOLO drowsy_eye / nodding / turning count without an
/// eye or head-angle check. Frame brightness is still measured. Read when a
/// camera starts, so a change applies from the next session. Saved in
/// app_settings under [settingKey]; on by default.
class FaceAnalysisSetting {
  FaceAnalysisSetting._();

  static const settingKey = 'face_analysis';
  static final ValueNotifier<bool> notifier = ValueNotifier(true);

  static bool get enabled => notifier.value;
  static set enabled(bool value) => notifier.value = value;
}

// ── 1. Face data (frame, landmarks, observation) ─────────────────────────────

enum FaceLandmarkKind {
  leftEye('leftEye'),
  rightEye('rightEye'),
  noseBase('noseBase'),
  mouthLeft('mouthLeft'),
  mouthRight('mouthRight'),
  mouthBottom('mouthBottom');

  const FaceLandmarkKind(this.wireName);

  final String wireName;
}

class FaceAnalysisFrame {
  const FaceAnalysisFrame({
    required this.bytes,
    required this.width,
    required this.height,
    required this.rotation,
  });

  final Uint8List bytes;
  final int width;
  final int height;

  /// Mean luma (0–255) of the NV21 Y plane, sampled every 16th pixel. It is
  /// available even when no face is found (e.g. a very dark cabin).
  double get meanBrightness {
    final pixels = math.min(width * height, bytes.length);
    if (pixels <= 0) return 0;
    var sum = 0;
    var count = 0;
    for (var i = 0; i < pixels; i += 16) {
      sum += bytes[i];
      count++;
    }
    return sum / count;
  }

  final int rotation;
}

class FaceObservation {
  FaceObservation({
    required this.bounds,
    List<Offset> landmarks = const [],
    Map<FaceLandmarkKind, Offset> landmarkPoints = const {},
    this.eyeOpenRatio,
    this.leftEyeOpenRatio,
    this.rightEyeOpenRatio,
    this.mouthOpenRatio,
    this.headPitchDegrees,
    this.headYawDegrees,
    this.headRollDegrees,
    this.imageBrightness,
    this.faceCenterX,
    this.faceCenterY,
    this.faceScale,
    this.trackingId,
  }) : landmarks = List.unmodifiable(landmarks),
       landmarkPoints = Map.unmodifiable(landmarkPoints);

  /// ML Kit's short-lived tracking id (same face across frames); null when
  /// unavailable. Never stored and never used as an identity.
  final int? trackingId;

  /// Coordinates normalized to the upright input image, before mirroring.
  final Rect bounds;
  final List<Offset> landmarks;
  final Map<FaceLandmarkKind, Offset> landmarkPoints;
  final double? eyeOpenRatio;
  final double? leftEyeOpenRatio;
  final double? rightEyeOpenRatio;
  final double? mouthOpenRatio;
  final double? headPitchDegrees;
  final double? headYawDegrees;
  final double? headRollDegrees;

  /// Mean sampled NV21 luma for this frame, in the range 0–255.
  final double? imageBrightness;
  final double? faceCenterX;
  final double? faceCenterY;
  final double? faceScale;

  FaceObservation mirrored() => FaceObservation(
    bounds: Rect.fromLTRB(
      1 - bounds.right,
      bounds.top,
      1 - bounds.left,
      bounds.bottom,
    ),
    landmarks:
        landmarks.map((point) => Offset(1 - point.dx, point.dy)).toList(),
    landmarkPoints: landmarkPoints.map(
      (kind, point) => MapEntry(kind, Offset(1 - point.dx, point.dy)),
    ),
    eyeOpenRatio: eyeOpenRatio,
    leftEyeOpenRatio: leftEyeOpenRatio,
    rightEyeOpenRatio: rightEyeOpenRatio,
    mouthOpenRatio: mouthOpenRatio,
    headPitchDegrees: headPitchDegrees,
    headYawDegrees: headYawDegrees == null ? null : -headYawDegrees!,
    headRollDegrees: headRollDegrees == null ? null : -headRollDegrees!,
    imageBrightness: imageBrightness,
    faceCenterX: faceCenterX == null ? null : 1 - faceCenterX!,
    faceCenterY: faceCenterY,
    faceScale: faceScale,
    trackingId: trackingId,
  );
}

class FaceAnalysisUnavailable implements Exception {
  const FaceAnalysisUnavailable();
}

abstract interface class FaceAnalyzer {
  Future<void> initialize();
  Future<List<FaceObservation>> detect(FaceAnalysisFrame frame);
  Future<void> close();
}

// ── 2. Placement snapshot (status shown to the driver) ───────────────────────

enum FacePlacementStatus {
  checking,
  noFace,
  multipleFaces,
  visible,
  unavailable,
  error,
  stopped,

  // Face analysis switched off in Settings; only brightness is measured.
  off,
}

enum CameraPlacementResult {
  checking,
  noFace,
  multipleFaces,
  tooClose,
  suitable,
  unavailable,
}

enum FaceCalibrationDisplayState { idle, recording, recorded }

class FacePlacementSnapshot {
  FacePlacementSnapshot(
    this.status, {
    List<FaceObservation> faces = const [],
    this.calibrationState = FaceCalibrationDisplayState.idle,
    this.frameBrightness,
  }) : faces = List.unmodifiable(faces);

  factory FacePlacementSnapshot.detected(
    List<FaceObservation> faces, {
    FaceCalibrationDisplayState calibrationState =
        FaceCalibrationDisplayState.idle,
    double? frameBrightness,
  }) => FacePlacementSnapshot(
    faces.isEmpty
        ? FacePlacementStatus.noFace
        : faces.length > 1
        ? FacePlacementStatus.multipleFaces
        : FacePlacementStatus.visible,
    faces: faces,
    calibrationState: calibrationState,
    frameBrightness: frameBrightness,
  );

  final FacePlacementStatus status;
  final List<FaceObservation> faces;
  final FaceCalibrationDisplayState calibrationState;

  /// Mean luma (0–255) of the analysed frame, with or without a face.
  final double? frameBrightness;

  CameraPlacementResult get placementResult {
    switch (status) {
      case FacePlacementStatus.checking:
        return CameraPlacementResult.checking;
      case FacePlacementStatus.noFace:
        return CameraPlacementResult.noFace;
      case FacePlacementStatus.multipleFaces:
        return CameraPlacementResult.multipleFaces;
      case FacePlacementStatus.unavailable ||
          FacePlacementStatus.error ||
          FacePlacementStatus.stopped ||
          FacePlacementStatus.off:
        return CameraPlacementResult.unavailable;
      case FacePlacementStatus.visible:
        final face = faces.single;
        final bounds = face.bounds;
        if (bounds.left <= 0 ||
            bounds.top <= 0 ||
            bounds.right >= 1 ||
            bounds.bottom >= 1) {
          return CameraPlacementResult.tooClose;
        }
        return CameraPlacementResult.suitable;
    }
  }

  bool get isSuitable => placementResult == CameraPlacementResult.suitable;

  String get guidance {
    switch (status) {
      case FacePlacementStatus.checking:
        return 'Checking for a face…';
      case FacePlacementStatus.noFace:
        return 'No face detected. Face the camera and check the lighting.';
      case FacePlacementStatus.multipleFaces:
        return 'More than one face detected. Position the camera toward the driver.';
      case FacePlacementStatus.unavailable:
        return 'Face positioning unavailable on this device. Use the preview to position yourself.';
      case FacePlacementStatus.error:
        return 'Face analysis could not run. Tap Retry camera to try again.';
      case FacePlacementStatus.stopped:
        return 'Face positioning is not running.';
      case FacePlacementStatus.off:
        return 'Face analysis is off in Settings. Use the preview to position yourself.';
      case FacePlacementStatus.visible:
        return switch (placementResult) {
          CameraPlacementResult.tooClose =>
            'Part of your face is outside the image. Adjust the phone until your whole face is visible.',
          CameraPlacementResult.suitable =>
            'Full face visible. Upper-body visibility is not checked in this preview.',
          _ => 'Checking camera placement…',
        };
    }
  }
}

// ── 3. Android face analyzer (native channel) ────────────────────────────────

class AndroidFaceAnalyzer implements FaceAnalyzer {
  AndroidFaceAnalyzer({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('roadaware/face_placement');

  final MethodChannel _channel;
  int? _session;

  @override
  Future<void> initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw const FaceAnalysisUnavailable();
    }
    _session = await _channel.invokeMethod<int>('create');
    if (_session == null) throw const FaceAnalysisUnavailable();
  }

  @override
  Future<List<FaceObservation>> detect(FaceAnalysisFrame frame) async {
    final session = _session;
    if (session == null) throw const FaceAnalysisUnavailable();
    final response = await _channel.invokeListMethod<Object?>('detect', {
      'session': session,
      'bytes': frame.bytes,
      'width': frame.width,
      'height': frame.height,
      'rotation': frame.rotation,
    });
    if (response == null) {
      throw const FormatException('Missing face analysis result');
    }
    return response.map((entry) {
      final map = entry as Map<Object?, Object?>;
      double number(Object? value) {
        final result = (value as num).toDouble();
        if (!result.isFinite) {
          throw const FormatException('Invalid face coordinate');
        }
        return result;
      }

      final bounds = Rect.fromLTRB(
        number(map['left']),
        number(map['top']),
        number(map['right']),
        number(map['bottom']),
      );
      if (bounds.width <= 0 || bounds.height <= 0) {
        throw const FormatException('Invalid face bounds');
      }
      final rawLandmarks = map['landmarks'];
      final landmarkPoints = <FaceLandmarkKind, Offset>{};
      final unlabelledLandmarks = <Offset>[];
      if (rawLandmarks is Map<Object?, Object?>) {
        for (final entry in rawLandmarks.entries) {
          final kind =
              FaceLandmarkKind.values
                  .where((kind) => kind.wireName == entry.key)
                  .firstOrNull;
          if (kind != null) {
            final point = entry.value as Map<Object?, Object?>;
            landmarkPoints[kind] = Offset(
              number(point['x']),
              number(point['y']),
            );
          }
        }
      } else if (rawLandmarks is List<Object?>) {
        for (final entry in rawLandmarks) {
          final point = entry as Map<Object?, Object?>;
          unlabelledLandmarks.add(
            Offset(number(point['x']), number(point['y'])),
          );
        }
      } else {
        throw const FormatException('Invalid facial landmark result');
      }

      return FaceObservation(
        bounds: bounds,
        landmarks: unlabelledLandmarks,
        landmarkPoints: landmarkPoints,
        eyeOpenRatio:
            map['eyeOpenRatio'] == null ? null : number(map['eyeOpenRatio']),
        leftEyeOpenRatio:
            map['leftEyeOpenRatio'] == null
                ? null
                : number(map['leftEyeOpenRatio']),
        rightEyeOpenRatio:
            map['rightEyeOpenRatio'] == null
                ? null
                : number(map['rightEyeOpenRatio']),
        mouthOpenRatio:
            map['mouthOpenRatio'] == null
                ? null
                : number(map['mouthOpenRatio']),
        headPitchDegrees:
            map['headPitchDegrees'] == null
                ? null
                : number(map['headPitchDegrees']),
        headYawDegrees:
            map['headYawDegrees'] == null
                ? null
                : number(map['headYawDegrees']),
        headRollDegrees:
            map['headRollDegrees'] == null
                ? null
                : number(map['headRollDegrees']),
        imageBrightness:
            map['imageBrightness'] == null
                ? null
                : number(map['imageBrightness']),
        faceCenterX:
            map['faceCenterX'] == null ? null : number(map['faceCenterX']),
        faceCenterY:
            map['faceCenterY'] == null ? null : number(map['faceCenterY']),
        faceScale: map['faceScale'] == null ? null : number(map['faceScale']),
        trackingId: (map['trackingId'] as num?)?.toInt(),
      );
    }).toList();
  }

  @override
  Future<void> close() async {
    final session = _session;
    _session = null;
    if (session != null) {
      await _channel.invokeMethod<void>('close', {'session': session});
    }
  }
}

// 4. Frame converter (CameraImage → FaceAnalysisFrame)
int frontCameraImageRotation(
  int sensorOrientation,
  DeviceOrientation orientation,
) {
  final deviceRotation = switch (orientation) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeLeft => 90,
    DeviceOrientation.portraitDown => 180,
    DeviceOrientation.landscapeRight => 270,
  };
  return (sensorOrientation + deviceRotation) % 360;
}

/// Same as [frontCameraImageRotation] for a back camera, which turns the
/// other way as the phone rotates. Testing only (see [CameraLensOverride]).
int backCameraImageRotation(
  int sensorOrientation,
  DeviceOrientation orientation,
) {
  final deviceRotation = switch (orientation) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeLeft => 90,
    DeviceOrientation.portraitDown => 180,
    DeviceOrientation.landscapeRight => 270,
  };
  return (sensorOrientation - deviceRotation + 360) % 360;
}

class ImagePlaneBytes {
  const ImagePlaneBytes({
    required this.bytes,
    required this.rowStride,
    required this.pixelStride,
  });

  final Uint8List bytes;
  final int rowStride;
  final int pixelStride;
}

/// Packs YUV420 planes respecting device row padding and chroma pixel strides.
Uint8List packYuv420ToNv21(
  int width,
  int height,
  List<ImagePlaneBytes> planes,
) {
  if (width <= 0 ||
      height <= 0 ||
      width.isOdd ||
      height.isOdd ||
      planes.length != 3) {
    throw const FormatException('Unsupported camera image dimensions');
  }
  final output = Uint8List(width * height * 3 ~/ 2);
  int sample(ImagePlaneBytes plane, int row, int column) {
    if (plane.rowStride <= 0 || plane.pixelStride <= 0) {
      throw const FormatException('Unsupported camera plane strides');
    }
    final index = row * plane.rowStride + column * plane.pixelStride;
    if (index >= plane.bytes.length) {
      throw const FormatException('Incomplete camera plane');
    }
    return plane.bytes[index];
  }

  var target = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      output[target++] = sample(planes[0], y, x);
    }
  }
  for (var y = 0; y < height ~/ 2; y++) {
    for (var x = 0; x < width ~/ 2; x++) {
      output[target++] = sample(planes[2], y, x); // V then U: NV21.
      output[target++] = sample(planes[1], y, x);
    }
  }
  return output;
}

/// Converts a [CameraImage] to a [FaceAnalysisFrame] for the analyzer. Throws
FaceAnalysisFrame cameraFrameForAnalysis(CameraImage image, int rotation) {
  if (image.width.isOdd || image.height.isOdd) {
    throw const FormatException('Unsupported camera image dimensions');
  }
  final expectedLength = image.width * image.height * 3 ~/ 2;
  final Uint8List bytes;
  if (image.planes.length == 1 &&
      (image.format.group == ImageFormatGroup.nv21 ||
          image.format.group == ImageFormatGroup.yuv420) &&
      image.planes.single.bytesPerRow == image.width &&
      image.planes.single.bytes.length == expectedLength) {
    // CameraX can label requested NV21 as YUV420 despite packing one NV21 plane.
    bytes = image.planes.single.bytes;
  } else if (image.format.group == ImageFormatGroup.yuv420 &&
      image.planes.length == 3) {
    bytes = packYuv420ToNv21(
      image.width,
      image.height,
      image.planes
          .map(
            (plane) => ImagePlaneBytes(
              bytes: plane.bytes,
              rowStride: plane.bytesPerRow,
              pixelStride: plane.bytesPerPixel ?? 1,
            ),
          )
          .toList(),
    );
  } else {
    throw const FormatException('Unsupported camera image format');
  }
  return FaceAnalysisFrame(
    bytes: bytes,
    width: image.width,
    height: image.height,
    rotation: rotation,
  );
}

// 5. Placement controller
class FacePlacementController extends ValueNotifier<FacePlacementSnapshot> {
  /// [enabled] defaults to [FaceAnalysisSetting.enabled] at creation.
  FacePlacementController(
    this._analyzer, {
    DateTime Function()? clock,
    bool? enabled,
  }) : _clock = clock ?? DateTime.now,
       _enabled = enabled ?? FaceAnalysisSetting.enabled,
       super(FacePlacementSnapshot(FacePlacementStatus.checking));

  final FaceAnalyzer _analyzer;
  final DateTime Function() _clock;

  // False: ML Kit is never started; frames give brightness only.
  final bool _enabled;
  bool _initialized = false;
  bool _closed = false;
  bool _failed = false;
  Future<void>? _pending;
  DateTime? _lastFrame;
  int _generation = 0;

  Future<void> initialize() async {
    if (!_enabled) {
      _initialized = !_closed; // stays `checking` until the first frame
      return;
    }
    try {
      await _analyzer.initialize();
      _initialized = !_closed;
    } on FaceAnalysisUnavailable {
      if (!_closed) {
        value = FacePlacementSnapshot(FacePlacementStatus.unavailable);
      }
    } catch (error, stackTrace) {
      debugPrint('Face analysis initialization failed: $error\n$stackTrace');
      fail();
    }
  }

  Future<void> process(FaceAnalysisFrame Function() getFrame) {
    if (!_initialized || _closed || _failed || _pending != null) {
      return Future.value();
    }
    final now = _clock();
    final minimumInterval =
        value.calibrationState == FaceCalibrationDisplayState.recording
            ? const Duration(milliseconds: 100)
            : const Duration(milliseconds: 200);
    if (_lastFrame != null && now.difference(_lastFrame!) < minimumInterval) {
      return Future.value();
    }
    _lastFrame = now;
    final pending = _process(getFrame, _generation);
    _pending = pending;
    return pending.whenComplete(() => _pending = null);
  }

  Future<void> _process(
    FaceAnalysisFrame Function() getFrame,
    int generation,
  ) async {
    try {
      final frame = getFrame();
      if (!_enabled) {
        if (!_closed && generation == _generation) {
          value = FacePlacementSnapshot(
            FacePlacementStatus.off,
            calibrationState: value.calibrationState,
            frameBrightness: frame.meanBrightness,
          );
        }
        return;
      }
      final faces = await _analyzer.detect(frame);
      if (!_closed && generation == _generation) {
        value = FacePlacementSnapshot.detected(
          faces.map((face) => face.mirrored()).toList(),
          calibrationState: value.calibrationState,
          frameBrightness: frame.meanBrightness,
        );
      }
    } catch (error, stackTrace) {
      debugPrint('Face frame analysis failed: $error\n$stackTrace');
      fail();
    }
  }

  void fail() {
    _failed = true;
    ++_generation;
    if (!_closed) {
      value = FacePlacementSnapshot(
        FacePlacementStatus.error,
        calibrationState: value.calibrationState,
      );
    }
  }

  void resetForRotation() {
    ++_generation;
    if (!_closed && !_failed && _initialized) {
      value = FacePlacementSnapshot(
        FacePlacementStatus.checking,
        calibrationState: value.calibrationState,
      );
    }
  }

  void setCalibrationDisplayState(FaceCalibrationDisplayState state) {
    if (_closed) return;
    value = FacePlacementSnapshot(
      value.status,
      faces: value.faces,
      calibrationState: state,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    ++_generation;
    value = FacePlacementSnapshot(FacePlacementStatus.stopped);
    await _pending;
    if (_enabled) await _analyzer.close();
  }
}

// 6. Face placement overlay (UI)
class FacePlacementOverlay extends StatelessWidget {
  const FacePlacementOverlay({super.key, required this.snapshot});

  final FacePlacementSnapshot snapshot;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(painter: FacePlacementPainter(snapshot)),
  );
}

class FacePlacementPainter extends CustomPainter {
  FacePlacementPainter(this.snapshot) : super(repaint: DriverOverlay.notifier);

  final FacePlacementSnapshot snapshot;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final facePaint =
        Paint()
          ..color = const Color(0xFF9FD8B5)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
    final pointPaint = Paint();
    final pointRingPaint =
        Paint()
          ..color = const Color(0x4D9FD8B5)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
    for (final face in snapshot.faces) {
      final bounds = face.bounds;
      final owner = DriverOverlay.ownerOfFace(face);
      final rect = Rect.fromLTRB(
        bounds.left * size.width,
        bounds.top * size.height,
        bounds.right * size.width,
        bounds.bottom * size.height,
      );
      // Driver (or no tracking): green; passenger: purple; unsure: grey.
      canvas.drawRect(
        rect,
        facePaint
          ..color = switch (owner) {
            PredictionOwner.passenger => const Color(0xFFB79CFF),
            PredictionOwner.uncertain => const Color(0xFFB8C0BC),
            _ => const Color(0xFF9FD8B5),
          },
      );
      if (owner == PredictionOwner.passenger ||
          owner == PredictionOwner.driver) {
        _paintTag(
          canvas,
          size,
          rect,
          owner == PredictionOwner.driver ? 'Driver' : 'Passenger',
          owner == PredictionOwner.driver
              ? const Color(0xDD1E5C3A)
              : const Color(0xDD3B2A73),
        );
      }
      // Landmarks only on the driver's face (or when untracked).
      if (owner == PredictionOwner.passenger ||
          owner == PredictionOwner.uncertain) {
        continue;
      }
      for (final entry in face.landmarkPoints.entries) {
        final point = entry.value;
        final color = switch (entry.key) {
          FaceLandmarkKind.leftEye ||
          FaceLandmarkKind.rightEye => const Color(0x4D55E6CF),
          FaceLandmarkKind.noseBase => const Color(0x4DFFFFFF),
          FaceLandmarkKind.mouthLeft ||
          FaceLandmarkKind.mouthRight ||
          FaceLandmarkKind.mouthBottom => const Color(0x4DFFC66D),
        };
        canvas.drawCircle(
          Offset(point.dx * size.width, point.dy * size.height),
          7,
          pointRingPaint,
        );
        canvas.drawCircle(
          Offset(point.dx * size.width, point.dy * size.height),
          4,
          pointPaint
            ..color = color
            ..style = PaintingStyle.fill,
        );
      }
    }
    canvas.restore();
  }

  static void _paintTag(
    Canvas canvas,
    Size size,
    Rect face,
    String text,
    Color background,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width);
    final tag = Rect.fromLTWH(
      face.left,
      (face.bottom + 3).clamp(0, size.height - painter.height - 4),
      painter.width + 8,
      painter.height + 4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(tag, const Radius.circular(4)),
      Paint()..color = background,
    );
    painter.paint(canvas, tag.topLeft + const Offset(4, 2));
  }

  @override
  bool shouldRepaint(FacePlacementPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot;
}
