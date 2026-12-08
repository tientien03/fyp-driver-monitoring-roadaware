import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'detection.dart';
import 'driver_tracking.dart';
import 'face_placement.dart';

// Camera: permission, front camera feed and the preview controller.
// 1 Camera service types · 2 Device camera · 3 Preview controller

// ── 1. Camera service types & ownership ──────────────────────────────────────

enum CameraAccess { granted, denied, permanentlyDenied, restricted }

enum CameraFailure {
  denied,
  permanentlyDenied,
  restricted,
  unavailable,
  startup,
}

class CameraServiceException implements Exception {
  const CameraServiceException(this.failure);

  final CameraFailure failure;
}

class CameraOwnership {
  const CameraOwnership._();

  static Completer<void>? _held;

  static Future<void> get backgroundReleased =>
      _held?.future ?? Future<void>.value();

  /// Marks the camera as held in the background; call the result to release.
  static VoidCallback holdForBackground() {
    final held = Completer<void>();
    _held = held;
    return () {
      if (!held.isCompleted) held.complete();
      if (identical(_held, held)) _held = null;
    };
  }
}

/// A camera preview with transient local face analysis. No retained frames.
abstract interface class CameraFeed {
  ValueListenable<FacePlacementSnapshot> get placement;
  Widget buildPreview();
  void setErrorHandler(VoidCallback handler);
  Future<void> close();
}

/// Optional calibration-display capability exposed by the local camera feed.
abstract interface class FaceCalibrationFeed {
  void setCalibrationDisplayState(FaceCalibrationDisplayState state);
}

/// TESTING ONLY: swaps the in-app camera to the back lens. The switch is a
/// near-invisible icon on the camera preview, shown in debug builds only.
/// Not saved; every app start uses the front camera. Background monitoring
/// (BackgroundCameraChannel.kt) always uses the front camera.
class CameraLensOverride {
  const CameraLensOverride._();

  static bool useBackCamera = false;
}

abstract interface class CameraService {
  Future<CameraAccess> checkAccess();
  Future<CameraAccess> requestAccess();
  Future<bool> openSettings();
  Future<CameraFeed> openFrontCamera({
    bool enableBehaviourDetection = false,
    bool showFaceOverlay = true,
  });
}

// ── 2. Device camera (permission, feed, overlay painter) ─────────────────────

class DeviceCameraService implements CameraService {
  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _checkPlatform() {
    if (!_supported) {
      throw const CameraServiceException(CameraFailure.unavailable);
    }
  }

  CameraAccess _access(PermissionStatus status) {
    if (status.isGranted) return CameraAccess.granted;
    if (status.isPermanentlyDenied) return CameraAccess.permanentlyDenied;
    if (status.isRestricted) return CameraAccess.restricted;
    return CameraAccess.denied;
  }

  @override
  Future<CameraAccess> checkAccess() async {
    _checkPlatform();
    return _access(await Permission.camera.status);
  }

  @override
  Future<CameraAccess> requestAccess() async {
    _checkPlatform();
    return _access(await Permission.camera.request());
  }

  @override
  Future<bool> openSettings() => openAppSettings();

  @override
  Future<CameraFeed> openFrontCamera({
    bool enableBehaviourDetection = false,
    bool showFaceOverlay = true,
  }) async {
    _checkPlatform();
    CameraController? controller;
    try {
      final cameras = await availableCameras();
      final candidates = [
        if (CameraLensOverride.useBackCamera)
          ...cameras.where((c) => c.lensDirection == CameraLensDirection.back),
        ...cameras.where((c) => c.lensDirection == CameraLensDirection.front),
      ];
      if (candidates.isEmpty) {
        throw const CameraServiceException(CameraFailure.unavailable);
      }
      final lens = candidates.first;
      controller = CameraController(
        lens,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup:
            defaultTargetPlatform == TargetPlatform.android
                ? ImageFormatGroup.nv21
                : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      try {
        await controller.setExposureMode(ExposureMode.auto);
      } catch (_) {}
      final feed = _DeviceCameraFeed(
        controller,
        enableBehaviourDetection: enableBehaviourDetection,
        showFaceOverlay: showFaceOverlay,
      );
      await feed.startFaceAnalysis();
      return feed;
    } on CameraException catch (error) {
      await controller?.dispose();
      final failure = switch (error.code) {
        'CameraAccessDenied' => CameraFailure.denied,
        'CameraAccessDeniedWithoutPrompt' => CameraFailure.permanentlyDenied,
        'CameraAccessRestricted' => CameraFailure.restricted,
        _ => CameraFailure.startup,
      };
      throw CameraServiceException(failure);
    } catch (_) {
      await controller?.dispose();
      rethrow;
    }
  }
}

class _DeviceCameraFeed
    implements CameraFeed, FaceCalibrationFeed, BehaviourDetectionFeed {
  _DeviceCameraFeed(
    this._controller, {
    required bool enableBehaviourDetection,
    required bool showFaceOverlay,
  }) : _enableBehaviourDetection = enableBehaviourDetection,
       _showFaceOverlay = showFaceOverlay,
       _behaviour = BehaviourDetectionController(
         BehaviourModelService.instance,
         AndroidCameraFrameEncoder(),
       ) {
    if (enableBehaviourDetection &&
        (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
      _behaviour.markUnavailable();
    }
  }

  final CameraController _controller;
  final bool _enableBehaviourDetection;
  final bool _showFaceOverlay;
  final BehaviourDetectionController _behaviour;
  final FacePlacementController _placement = FacePlacementController(
    AndroidFaceAnalyzer(),
  );
  VoidCallback? _listener;
  VoidCallback? _orientationListener;
  int? _rotation;
  bool _closed = false;

  @override
  ValueListenable<FacePlacementSnapshot> get placement => _placement;

  @override
  ValueListenable<BehaviourDetectionSnapshot> get behaviourDetections =>
      _behaviour;

  @override
  void setCalibrationDisplayState(FaceCalibrationDisplayState state) {
    _placement.setCalibrationDisplayState(state);
  }

  int get _imageRotation =>
      _controller.description.lensDirection == CameraLensDirection.back
          ? backCameraImageRotation(
            _controller.description.sensorOrientation,
            _controller.value.deviceOrientation,
          )
          : frontCameraImageRotation(
            _controller.description.sensorOrientation,
            _controller.value.deviceOrientation,
          );

  Future<void> startFaceAnalysis() async {
    await _placement.initialize();
    if (_placement.value.status != FacePlacementStatus.checking) return;
    _rotation = _imageRotation;
    _orientationListener = () {
      final rotation = _imageRotation;
      if (_rotation != rotation) {
        _rotation = rotation;
        _placement.resetForRotation();
      }
    };
    _controller.addListener(_orientationListener!);
    try {
      await _controller.startImageStream((image) {
        if (_closed) return;
        final rotation = _imageRotation;
        FaceAnalysisFrame? frame;
        FaceAnalysisFrame getFrame() =>
            frame ??= cameraFrameForAnalysis(image, rotation);
        _placement.process(getFrame);
        if (_enableBehaviourDetection &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android) {
          _behaviour.process(getFrame);
        }
      });
    } catch (_) {
      _placement.fail();
    }
  }

  @override
  Widget buildPreview() => CameraPreview(
    _controller,
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (_showFaceOverlay)
          ValueListenableBuilder<FacePlacementSnapshot>(
            valueListenable: _placement,
            builder:
                (context, snapshot, _) =>
                    FacePlacementOverlay(snapshot: snapshot),
          ),
        if (_enableBehaviourDetection)
          ValueListenableBuilder<BehaviourDetectionSnapshot>(
            valueListenable: _behaviour,
            builder:
                (context, snapshot, _) => IgnorePointer(
                  child: CustomPaint(
                    painter: _BehaviourDetectionPainter(snapshot),
                  ),
                ),
          ),
      ],
    ),
  );

  @override
  void setErrorHandler(VoidCallback handler) {
    if (_listener != null) _controller.removeListener(_listener!);
    _listener = () {
      if (_controller.value.hasError) handler();
    };
    _controller.addListener(_listener!);
    if (_controller.value.hasError) handler();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_listener != null) _controller.removeListener(_listener!);
    if (_orientationListener != null) {
      _controller.removeListener(_orientationListener!);
    }
    try {
      if (_controller.value.isStreamingImages) {
        await _controller.stopImageStream();
      }
    } finally {
      // Release the camera immediately while an independent detector task drains.
      await Future.wait([
        _placement.close(),
        _behaviour.close(),
        _controller.dispose(),
      ]);
    }
  }
}

/// Model box colours: driver (or no tracking) amber, passenger purple,
/// uncertain grey. Only driver boxes are recorded; the others are shown so
/// the driver can see what was left out.
const driverBoxColor = Color(0xFFFFC66D);
const passengerBoxColor = Color(0xFFB79CFF);
const uncertainBoxColor = Color(0xFFB8C0BC);

class _BehaviourDetectionPainter extends CustomPainter {
  _BehaviourDetectionPainter(this.snapshot)
    : super(repaint: DriverOverlay.notifier);

  final BehaviourDetectionSnapshot snapshot;

  @override
  void paint(Canvas canvas, Size size) {
    final labelPaint = Paint()..color = const Color(0xDD1E2A24);
    for (final detection in snapshot.detections) {
      final box = detection.normalizedBox;
      final mirroredLeft = 1 - box.right;
      final mirroredRight = 1 - box.left;
      final owner = DriverOverlay.ownerOfBox(
        detection.className,
        Rect.fromLTRB(mirroredLeft, box.top, mirroredRight, box.bottom),
      );
      final color = switch (owner) {
        PredictionOwner.passenger => passengerBoxColor,
        PredictionOwner.uncertain => uncertainBoxColor,
        PredictionOwner.driver || null => driverBoxColor,
      };
      final boxPaint =
          Paint()
            ..color = color
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke;
      final rect = Rect.fromLTRB(
        mirroredLeft * size.width,
        box.top * size.height,
        mirroredRight * size.width,
        box.bottom * size.height,
      );
      canvas.drawRect(rect, boxPaint);
      final prefix = switch (owner) {
        PredictionOwner.passenger => 'Passenger · ',
        PredictionOwner.uncertain => 'Unsure · ',
        _ => '',
      };
      final text =
          '$prefix${detection.className} ${(detection.confidence * 100).round()}%';
      final textPainter = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      final labelRect = Rect.fromLTWH(
        rect.left,
        (rect.top - textPainter.height - 4).clamp(0, size.height),
        textPainter.width + 8,
        textPainter.height + 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(4)),
        labelPaint
          ..color =
              owner == PredictionOwner.passenger
                  ? const Color(0xDD3B2A73)
                  : const Color(0xDD1E2A24),
      );
      textPainter.paint(canvas, labelRect.topLeft + const Offset(4, 2));
    }
  }

  @override
  bool shouldRepaint(_BehaviourDetectionPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot;
}

// ── 3. Preview controller (start / stop / suspend / flip) ────────────────────

enum CameraPreviewStatus {
  idle,
  checking,
  starting,
  ready,
  denied,
  permanentlyDenied,
  restricted,
  unavailable,
  error,
  paused,
}

class CameraPreviewController extends ChangeNotifier {
  CameraPreviewController(
    this._service, {
    this.enableBehaviourDetection = false,
    this.showFaceOverlay = true,
  });

  final CameraService _service;
  final bool enableBehaviourDetection;
  final bool showFaceOverlay;
  CameraPreviewStatus _status = CameraPreviewStatus.idle;
  CameraFeed? _feed;
  Future<void> _operations = Future.value();
  int _generation = 0;
  bool _wanted = false;
  bool _disposed = false;
  bool _foreground = true;

  CameraPreviewStatus get status => _status;
  CameraFeed? get feed => _feed;
  bool get busy =>
      status == CameraPreviewStatus.checking ||
      status == CameraPreviewStatus.starting;

  bool _current(int generation) =>
      !_disposed && _foreground && _wanted && generation == _generation;

  void _setStatus(CameraPreviewStatus status) {
    _status = status;
    if (!_disposed) notifyListeners();
  }

  Future<void> _enqueue(Future<void> Function() action) {
    _operations = _operations.then((_) => action());
    return _operations;
  }

  Future<void> _release() async {
    final feed = _feed;
    _feed = null;
    try {
      await feed?.close();
    } catch (_) {
      // A failed platform disposal must not prevent a later retry.
    }
  }

  Future<void> start({bool requestPermission = true}) {
    if (_disposed || !_foreground) return Future.value();
    _wanted = true;
    final generation = ++_generation;
    _setStatus(CameraPreviewStatus.checking);
    return _enqueue(() async {
      await _release();
      if (!_current(generation)) return;
      try {
        var access = await _service.checkAccess();
        if (!_current(generation)) return;
        if (access == CameraAccess.denied && requestPermission) {
          access = await _service.requestAccess();
        }
        if (!_current(generation)) return;
        if (access != CameraAccess.granted) {
          _setStatus(switch (access) {
            CameraAccess.permanentlyDenied =>
              CameraPreviewStatus.permanentlyDenied,
            CameraAccess.restricted => CameraPreviewStatus.restricted,
            _ => CameraPreviewStatus.denied,
          });
          return;
        }
        _setStatus(CameraPreviewStatus.starting);
        // Wait for the background monitoring camera to let go first.
        await CameraOwnership.backgroundReleased;
        if (!_current(generation)) return;
        final feed = await _service.openFrontCamera(
          enableBehaviourDetection: enableBehaviourDetection,
          showFaceOverlay: showFaceOverlay,
        );
        if (!_current(generation)) {
          await feed.close();
          return;
        }
        _feed = feed;
        _setStatus(CameraPreviewStatus.ready);
        feed.setErrorHandler(() {
          if (!_current(generation)) return;
          ++_generation;
          _setStatus(CameraPreviewStatus.error);
          _enqueue(_release);
        });
      } catch (error) {
        if (!_current(generation)) return;
        final failure =
            error is CameraServiceException
                ? error.failure
                : CameraFailure.startup;
        _setStatus(switch (failure) {
          CameraFailure.denied => CameraPreviewStatus.denied,
          CameraFailure.permanentlyDenied =>
            CameraPreviewStatus.permanentlyDenied,
          CameraFailure.restricted => CameraPreviewStatus.restricted,
          CameraFailure.unavailable => CameraPreviewStatus.unavailable,
          CameraFailure.startup => CameraPreviewStatus.error,
        });
      }
    });
  }

  Future<void> stop() {
    _wanted = false;
    ++_generation;
    _setStatus(CameraPreviewStatus.idle);
    return _enqueue(_release);
  }

  Future<void> suspend() {
    _foreground = false;
    ++_generation;
    if (_wanted) _setStatus(CameraPreviewStatus.paused);
    return _enqueue(_release);
  }

  Future<void> resume() {
    _foreground = true;
    return _wanted ? start(requestPermission: false) : Future.value();
  }

  /// TESTING ONLY: switches between the front and back camera.
  Future<void> flipLens() {
    CameraLensOverride.useBackCamera = !CameraLensOverride.useBackCamera;
    return start(requestPermission: false);
  }

  Future<void> openSettings() async {
    try {
      if (!await _service.openSettings() && !_disposed) {
        _setStatus(CameraPreviewStatus.error);
      }
    } catch (_) {
      _setStatus(CameraPreviewStatus.error);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wanted = false;
    ++_generation;
    _enqueue(_release);
    super.dispose();
  }
}
