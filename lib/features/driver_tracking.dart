import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'detection.dart';
import 'face_placement.dart';

// Driver target, passengers and the model crop (docs/05, 24 Nov 2026).
// 1 Driver target tracker · 2 Prediction ownership · 3 Adaptive model crop
// · 4 Visible passenger count · 5 Context timeline
//
// All face boxes here are in the mirrored, upright display coordinates of
// FacePlacementSnapshot (0–1). Model boxes are upright and not mirrored, so
// they are mirrored with [mirrorBox] before they are compared with faces.
// Nothing here is stored: tracking ids are ML Kit's short-lived ids, never a
// biometric identity.

Rect mirrorBox(Rect box) =>
    Rect.fromLTRB(1 - box.right, box.top, 1 - box.left, box.bottom);

double _area(Rect r) => math.max(0, r.width) * math.max(0, r.height);

double _overlapFraction(Rect box, Rect region) {
  final area = _area(box);
  if (area <= 0) return 0;
  return _area(box.intersect(region)) / area;
}

// 1. Driver target tracker

enum DriverTrackingStatus {
  off,

  searching,

  confirming,

  tracked,

  reacquiring,

  lost,
}

class DriverTrackingConfig {
  const DriverTrackingConfig({
    this.driverRegion = const Rect.fromLTRB(0.1, 0.0, 0.9, 1.0),
    this.outsideRegionWeight = 0.25,
    this.minimumFaceArea = 0.004,
    this.confirmFrames = 4,
    this.lossGrace = const Duration(milliseconds: 1500),
    this.reacquireTimeout = const Duration(seconds: 10),
    this.matchDistance = 0.9,
    this.reacquireDistance = 1.4,
    this.maximumSizeChange = 1.8,
  });

  final Rect driverRegion;

  final double outsideRegionWeight;

  final double minimumFaceArea;

  final int confirmFrames;

  final Duration lossGrace;

  final Duration reacquireTimeout;

  final double matchDistance;

  final double reacquireDistance;

  final double maximumSizeChange;
}

class DriverTrackingSnapshot {
  const DriverTrackingSnapshot({
    required this.status,
    this.driver,
    this.driverBounds,
    this.passengers = const [],
  });

  static const off = DriverTrackingSnapshot(status: DriverTrackingStatus.off);
  static const searching = DriverTrackingSnapshot(
    status: DriverTrackingStatus.searching,
  );

  final DriverTrackingStatus status;

  final FaceObservation? driver;

  final Rect? driverBounds;

  final List<FaceObservation> passengers;

  bool get available => driverBounds != null;
}

class DriverTargetTracker {
  DriverTargetTracker({this.config = const DriverTrackingConfig()});

  final DriverTrackingConfig config;

  DriverTrackingStatus _status = DriverTrackingStatus.searching;
  Rect? _bounds; // last confirmed driver box
  int? _trackingId;
  DateTime? _lastSeenAt;
  Rect? _candidate;
  int? _candidateId;
  int _candidateFrames = 0;
  DriverTrackingSnapshot _snapshot = DriverTrackingSnapshot.searching;

  DriverTrackingSnapshot get snapshot => _snapshot;
  DriverTrackingStatus get status => _status;

  Rect? get lastKnownBounds => _bounds;

  void lockTo(Rect bounds, {int? trackingId}) {
    _bounds = bounds;
    _trackingId = trackingId;
    _lastSeenAt = null;
    _lockedAt = null;
    _status = DriverTrackingStatus.reacquiring;
    _clearCandidate();
    _snapshot = DriverTrackingSnapshot(status: _status);
  }

  void reset() {
    _bounds = null;
    _trackingId = null;
    _lastSeenAt = null;
    _lockedAt = null;
    _status = DriverTrackingStatus.searching;
    _clearCandidate();
    _snapshot = DriverTrackingSnapshot.searching;
  }

  DriverTrackingSnapshot update(List<FaceObservation> faces, DateTime at) {
    final valid = faces
        .where((f) => _area(f.bounds) >= config.minimumFaceArea)
        .toList(growable: false);
    switch (_status) {
      case DriverTrackingStatus.off:
        return _snapshot = DriverTrackingSnapshot.off;
      case DriverTrackingStatus.searching:
      case DriverTrackingStatus.confirming:
        return _snapshot = _select(valid, at);
      case DriverTrackingStatus.tracked:
      case DriverTrackingStatus.reacquiring:
      case DriverTrackingStatus.lost:
        return _snapshot = _follow(valid, at);
    }
  }

  // Initial selection: the nearest-looking (largest) face, preferring the
  // expected driver area, stable for [confirmFrames].
  DriverTrackingSnapshot _select(List<FaceObservation> faces, DateTime at) {
    FaceObservation? best;
    var bestScore = 0.0;
    for (final face in faces) {
      final inRegion = config.driverRegion.contains(face.bounds.center);
      final score =
          _area(face.bounds) * (inRegion ? 1 : config.outsideRegionWeight);
      if (score > bestScore) {
        bestScore = score;
        best = face;
      }
    }
    if (best == null) {
      _clearCandidate();
      _status = DriverTrackingStatus.searching;
      return const DriverTrackingSnapshot(
        status: DriverTrackingStatus.searching,
      );
    }
    final candidate = _candidate;
    final same =
        candidate != null &&
        ((best.trackingId != null && best.trackingId == _candidateId) ||
            _matches(candidate, best.bounds, config.matchDistance));
    _candidateFrames = same ? _candidateFrames + 1 : 1;
    _candidate = best.bounds;
    _candidateId = best.trackingId;
    if (_candidateFrames < config.confirmFrames) {
      _status = DriverTrackingStatus.confirming;
      return const DriverTrackingSnapshot(
        status: DriverTrackingStatus.confirming,
      );
    }
    _status = DriverTrackingStatus.tracked;
    _bounds = best.bounds;
    _trackingId = best.trackingId;
    _lastSeenAt = at;
    _clearCandidate();
    return _trackedSnapshot(best, faces);
  }

  DriverTrackingSnapshot _follow(List<FaceObservation> faces, DateTime at) {
    final last = _bounds!;
    final reacquiring = _status != DriverTrackingStatus.tracked;
    FaceObservation? match;
    // 1. Same ML Kit tracking id and a plausible position.
    if (_trackingId != null) {
      for (final face in faces) {
        if (face.trackingId == _trackingId &&
            _matches(last, face.bounds, config.reacquireDistance)) {
          match = face;
          break;
        }
      }
    }
    // 2. Spatial continuity: the closest face near the last driver box.
    if (match == null) {
      final limit =
          reacquiring ? config.reacquireDistance : config.matchDistance;
      var bestDistance = double.infinity;
      for (final face in faces) {
        if (!_matches(last, face.bounds, limit)) continue;
        final d = _distance(last, face.bounds);
        if (d < bestDistance) {
          bestDistance = d;
          match = face;
        }
      }
    }

    if (match != null && reacquiring) {
      // Take the driver back only after a few stable frames near the old
      // place, so a passenger leaning in does not take over.
      final candidate = _candidate;
      final same =
          candidate != null &&
          _matches(candidate, match.bounds, config.matchDistance);
      _candidateFrames = same ? _candidateFrames + 1 : 1;
      _candidate = match.bounds;
      if (_candidateFrames < config.confirmFrames) {
        return _unavailableSnapshot(at);
      }
      _clearCandidate();
    }

    if (match != null) {
      _status = DriverTrackingStatus.tracked;
      _bounds = match.bounds;
      _trackingId = match.trackingId ?? _trackingId;
      _lastSeenAt = at;
      return _trackedSnapshot(match, faces);
    }
    if (!reacquiring) _clearCandidate();
    return _unavailableSnapshot(at);
  }

  DriverTrackingSnapshot _unavailableSnapshot(DateTime at) {
    final seen = _lastSeenAt;
    final missing = seen == null ? null : at.difference(seen);
    if (_status == DriverTrackingStatus.tracked &&
        missing != null &&
        missing <= config.lossGrace) {
      // Short loss: keep using the last box; the driver is still "tracked".
      return DriverTrackingSnapshot(
        status: DriverTrackingStatus.tracked,
        driverBounds: _bounds,
      );
    }
    _lockedAt ??= at;
    final lostSince = seen ?? _lockedAt!;
    _status =
        at.difference(lostSince) >= config.reacquireTimeout
            ? DriverTrackingStatus.lost
            : DriverTrackingStatus.reacquiring;
    return DriverTrackingSnapshot(status: _status);
  }

  DateTime? _lockedAt;

  DriverTrackingSnapshot _trackedSnapshot(
    FaceObservation driver,
    List<FaceObservation> faces,
  ) {
    _lockedAt = null;
    return DriverTrackingSnapshot(
      status: DriverTrackingStatus.tracked,
      driver: driver,
      driverBounds: driver.bounds,
      passengers: List.unmodifiable(faces.where((f) => !identical(f, driver))),
    );
  }

  void _clearCandidate() {
    _candidate = null;
    _candidateId = null;
    _candidateFrames = 0;
  }

  static double _distance(Rect reference, Rect other) {
    final scale = math.max(reference.height, 1e-6);
    return (reference.center - other.center).distance / scale;
  }

  bool _matches(Rect reference, Rect other, double maxDistance) {
    if (_distance(reference, other) > maxDistance) return false;
    final a = math.max(reference.height, 1e-6);
    final b = math.max(other.height, 1e-6);
    final ratio = a > b ? a / b : b / a;
    return ratio <= config.maximumSizeChange;
  }
}

// 2. Prediction ownership (driver / passenger / uncertain)

enum PredictionOwner { driver, passenger, uncertain }

const faceRegionClasses = {'awake', 'drowsy_eye', 'yawn', 'nodding', 'turning'};

String canonicalModelClass(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '_');

class PredictionOwnership {
  const PredictionOwnership({
    this.faceSideMargin = 0.6,
    this.faceTopMargin = 0.5,
    this.faceBottomMargin = 0.9,
    this.bodySideMargin = 2.0,
    this.bodyTopMargin = 0.5,
    this.bodyBottomMargin = 4.5,
    this.minimumOverlap = 0.5,
  });

  // Region sizes in units of the face width (sides) or height (top/bottom).
  final double faceSideMargin, faceTopMargin, faceBottomMargin;
  final double bodySideMargin, bodyTopMargin, bodyBottomMargin;

  final double minimumOverlap;

  Rect faceRegion(Rect face) => Rect.fromLTRB(
    face.left - face.width * faceSideMargin,
    face.top - face.height * faceTopMargin,
    face.right + face.width * faceSideMargin,
    face.bottom + face.height * faceBottomMargin,
  );

  Rect bodyRegion(Rect face) => Rect.fromLTRB(
    face.left - face.width * bodySideMargin,
    face.top - face.height * bodyTopMargin,
    face.right + face.width * bodySideMargin,
    face.bottom + face.height * bodyBottomMargin,
  );

  Rect regionFor(String canonicalClass, Rect face) =>
      faceRegionClasses.contains(canonicalClass)
          ? faceRegion(face)
          : bodyRegion(face);

  PredictionOwner classify(
    String className,
    Rect box, {
    required Rect? driver,
    List<Rect> passengers = const [],
  }) {
    if (driver == null) return PredictionOwner.uncertain;
    final key = canonicalModelClass(className);
    final centre = box.center;
    final driverRegion = regionFor(key, driver);
    final inDriver =
        driverRegion.contains(centre) ||
        _overlapFraction(box, driverRegion) >= minimumOverlap;
    double norm(Rect face) =>
        (centre - face.center).distance / math.max(face.height, 1e-6);
    final driverDistance = norm(driver);
    var passengerHit = false;
    var nearestPassenger = double.infinity;
    for (final p in passengers) {
      final region = regionFor(key, p);
      if (region.contains(centre) ||
          _overlapFraction(box, region) >= minimumOverlap) {
        passengerHit = true;
        nearestPassenger = math.min(nearestPassenger, norm(p));
      }
    }
    if (inDriver && !passengerHit) return PredictionOwner.driver;
    if (!inDriver && passengerHit) return PredictionOwner.passenger;
    if (!inDriver) return PredictionOwner.uncertain;
    // In both areas: the clearly nearer face owns it.
    if (driverDistance * 1.25 < nearestPassenger) return PredictionOwner.driver;
    if (nearestPassenger * 1.25 < driverDistance) {
      return PredictionOwner.passenger;
    }
    return PredictionOwner.uncertain;
  }

  List<BehaviourDetection> driverDetections(
    List<BehaviourDetection> detections,
    DriverTrackingSnapshot tracking,
  ) {
    final driver = tracking.driverBounds;
    final passengers = [for (final p in tracking.passengers) p.bounds];
    return List.unmodifiable(
      detections.where(
        (d) =>
            classify(
              d.className,
              mirrorBox(d.normalizedBox),
              driver: driver,
              passengers: passengers,
            ) ==
            PredictionOwner.driver,
      ),
    );
  }
}

class DriverOverlay {
  DriverOverlay._();

  static final ValueNotifier<DriverTrackingSnapshot?> notifier = ValueNotifier(
    null,
  );
  static DriverTrackingSnapshot? get current => notifier.value;
  static set current(DriverTrackingSnapshot? value) => notifier.value = value;

  static const _ownership = PredictionOwnership();

  static bool get _active {
    final tracking = current;
    return tracking != null && tracking.status != DriverTrackingStatus.off;
  }

  static PredictionOwner? ownerOfBox(String className, Rect displayBox) {
    final tracking = current;
    if (!_active || tracking == null) return null;
    return _ownership.classify(
      className,
      displayBox,
      driver: tracking.driverBounds,
      passengers: [for (final p in tracking.passengers) p.bounds],
    );
  }

  static PredictionOwner? ownerOfFace(FaceObservation face) {
    final tracking = current;
    if (!_active || tracking == null) return null;
    final driver = tracking.driver;
    if (driver != null &&
        (identical(face, driver) ||
            face.bounds == driver.bounds ||
            (face.trackingId != null &&
                face.trackingId == driver.trackingId))) {
      return PredictionOwner.driver;
    }
    return tracking.available
        ? PredictionOwner.passenger
        : PredictionOwner.uncertain;
  }
}

// 3. Adaptive model crop (driver ROI)

class ModelCropRegion {
  ModelCropRegion._();

  static final ValueNotifier<Rect?> notifier = ValueNotifier(null);
  static Rect? get current => notifier.value;
  static set current(Rect? value) => notifier.value = value;
}

class AdaptiveRoiConfig {
  const AdaptiveRoiConfig({
    this.activateBelowArea = 0.035,
    this.deactivateAboveArea = 0.05,
    this.switchHold = const Duration(seconds: 2),
    this.frontalYawDegrees = 20,
    this.frontalPitchDegrees = 15,
    this.sizeSmoothing = 0.2,
    this.positionSmoothing = 0.25,
    this.cropFaceHeights = 5.5,
    this.centreBelowFaceHeights = 1.3,
    this.minimumCropSize = 0.5,
  });

  final double activateBelowArea;
  final double deactivateAboveArea;
  final Duration switchHold;

  final double frontalYawDegrees;
  final double frontalPitchDegrees;
  final double sizeSmoothing;
  final double positionSmoothing;

  final double cropFaceHeights;
  final double centreBelowFaceHeights;

  final double minimumCropSize;
}

class AdaptiveRoiController {
  AdaptiveRoiController({this.config = const AdaptiveRoiConfig()});

  final AdaptiveRoiConfig config;
  double? _faceArea; // smoothed, frontal frames only
  double? _faceHeight;
  bool _active = false;
  DateTime? _switchCandidateSince;
  Rect? _crop; // mirrored display coordinates

  bool get active => _active && _crop != null;

  double? get faceArea => _faceArea;

  void reset() {
    _faceArea = _faceHeight = null;
    _active = false;
    _switchCandidateSince = null;
    _crop = null;
  }

  Rect? update(
    DriverTrackingSnapshot tracking,
    DateTime at, {
    double? yawDeviation,
    double? pitchDeviation,
  }) {
    final driver = tracking.driver;
    if (tracking.status != DriverTrackingStatus.tracked ||
        tracking.driverBounds == null) {
      // Unreliable driver position: full frame straight away.
      _active = false;
      _switchCandidateSince = null;
      _crop = null;
      return null;
    }
    final frontal =
        yawDeviation != null &&
        pitchDeviation != null &&
        yawDeviation.abs() <= config.frontalYawDegrees &&
        pitchDeviation.abs() <= config.frontalPitchDegrees;
    if (driver != null && frontal) {
      final area = _area(driver.bounds);
      final height = driver.bounds.height;
      final a = config.sizeSmoothing;
      _faceArea =
          _faceArea == null ? area : _faceArea! + a * (area - _faceArea!);
      _faceHeight =
          _faceHeight == null
              ? height
              : _faceHeight! + a * (height - _faceHeight!);
    }
    final area = _faceArea;
    if (area == null) return _output();
    final wantsChange =
        _active
            ? area > config.deactivateAboveArea
            : area < config.activateBelowArea;
    if (!wantsChange) {
      _switchCandidateSince = null;
    } else {
      final since = _switchCandidateSince ??= at;
      if (at.difference(since) >= config.switchHold) {
        _active = !_active;
        _switchCandidateSince = null;
        if (!_active) _crop = null;
      }
    }
    if (_active) _crop = _nextCrop(tracking.driverBounds!);
    return _output();
  }

  Rect? _output() {
    final crop = _active ? _crop : null;
    return crop == null ? null : mirrorBox(crop);
  }

  Rect? _nextCrop(Rect face) {
    final faceHeight = _faceHeight ?? face.height;
    final size = (faceHeight * config.cropFaceHeights).clamp(
      config.minimumCropSize,
      1.0,
    );
    if (size >= 0.98) return null;
    var cx = face.center.dx;
    var cy = face.center.dy + faceHeight * config.centreBelowFaceHeights;
    final previous = _crop;
    var s = size;
    if (previous != null) {
      final a = config.positionSmoothing;
      cx = previous.center.dx + a * (cx - previous.center.dx);
      cy = previous.center.dy + a * (cy - previous.center.dy);
      s = previous.width + a * (size - previous.width);
    }
    final half = s / 2;
    final left = (cx - half).clamp(0.0, 1.0 - s);
    final top = (cy - half).clamp(0.0, 1.0 - s);
    return Rect.fromLTWH(left, top, s, s);
  }

  static Rect toFullFrame(Rect box, Rect crop) => Rect.fromLTRB(
    crop.left + box.left * crop.width,
    crop.top + box.top * crop.height,
    crop.left + box.right * crop.width,
    crop.top + box.bottom * crop.height,
  );
}

// 4. Visible passenger count

class PassengerCountEstimator {
  PassengerCountEstimator({
    this.window = const Duration(seconds: 3),
    this.minimumCoverage = const Duration(seconds: 1),
    this.changeHold = const Duration(seconds: 2),
    this.unknownAfter = const Duration(seconds: 2),
  });

  final Duration window;
  final Duration minimumCoverage;

  final Duration changeHold;

  final Duration unknownAfter;

  final List<(DateTime, int)> _samples = [];
  int? _stable;
  int? _pending;
  DateTime? _pendingSince;
  DateTime? _lastKnownAt;

  int? get count => _stable;

  void reset() {
    _samples.clear();
    _stable = _pending = null;
    _pendingSince = _lastKnownAt = null;
  }

  int? update(DriverTrackingSnapshot tracking, DateTime at) {
    if (tracking.status == DriverTrackingStatus.tracked &&
        tracking.driver != null) {
      _samples.add((at, tracking.passengers.length));
      _lastKnownAt = at;
    }
    _samples.removeWhere((s) => at.difference(s.$1) > window);
    final last = _lastKnownAt;
    if (last == null || at.difference(last) > unknownAfter) {
      _samples.clear();
      _stable = _pending = null;
      _pendingSince = null;
      return null;
    }
    if (_samples.isEmpty ||
        at.difference(_samples.first.$1) < minimumCoverage) {
      return _stable;
    }
    final counts = <int, int>{};
    for (final s in _samples) {
      counts[s.$2] = (counts[s.$2] ?? 0) + 1;
    }
    final mode =
        counts.entries
            .reduce(
              (a, b) =>
                  b.value > a.value || (b.value == a.value && b.key > a.key)
                      ? b
                      : a,
            )
            .key;
    if (_stable == null) {
      _stable = mode;
    } else if (mode == _stable) {
      _pending = null;
      _pendingSince = null;
    } else if (mode != _pending) {
      _pending = mode;
      _pendingSince = at;
    } else if (at.difference(_pendingSince!) >= changeHold) {
      _stable = mode;
      _pending = null;
      _pendingSince = null;
    }
    return _stable;
  }
}

enum PassengerStatus {
  none('none', 'No visible passengers'),
  present('present', 'Visible passengers'),
  unknown('unknown', 'Unknown');

  const PassengerStatus(this.wireName, this.label);

  final String wireName;
  final String label;

  static PassengerStatus fromCount(int? count) =>
      count == null
          ? PassengerStatus.unknown
          : count > 0
          ? PassengerStatus.present
          : PassengerStatus.none;

  static PassengerStatus? tryParse(String? value) {
    for (final s in values) {
      if (s.wireName == value) return s;
    }
    return null;
  }
}

// 5. Context timeline (saved as context_segments)

@immutable
class MonitoringContext {
  const MonitoringContext({
    required this.passengerStatus,
    required this.visiblePassengers,
    required this.driverTracked,
    required this.calibration,
    required this.valid,
  });

  final PassengerStatus passengerStatus;
  final int? visiblePassengers;
  final bool driverTracked;

  final String calibration;

  final bool valid;

  @override
  bool operator ==(Object other) =>
      other is MonitoringContext &&
      other.passengerStatus == passengerStatus &&
      other.visiblePassengers == visiblePassengers &&
      other.driverTracked == driverTracked &&
      other.calibration == calibration &&
      other.valid == valid;

  @override
  int get hashCode => Object.hash(
    passengerStatus,
    visiblePassengers,
    driverTracked,
    calibration,
    valid,
  );
}

class ContextSegment {
  ContextSegment({
    this.id,
    required this.sessionId,
    required this.startedAt,
    required this.endedAt,
    required this.context,
  });

  int? id;
  final int sessionId;
  final DateTime startedAt;
  DateTime endedAt;
  final MonitoringContext context;

  int get durationMs =>
      math.max(0, endedAt.difference(startedAt).inMilliseconds);
  int get validMs => context.valid ? durationMs : 0;

  Map<String, Object?> toMap() => {
    'session_id': sessionId,
    'started_at': startedAt.toIso8601String(),
    'ended_at': endedAt.toIso8601String(),
    'passenger_status': context.passengerStatus.wireName,
    'visible_passengers': context.visiblePassengers,
    'driver_tracking': context.driverTracked ? 'tracked' : 'unavailable',
    'calibration_status': context.calibration,
    'valid_ms': validMs,
  };

  factory ContextSegment.fromMap(Map<String, Object?> map) {
    final validMs = map['valid_ms'] as int? ?? 0;
    return ContextSegment(
      id: map['id'] as int?,
      sessionId: map['session_id'] as int,
      startedAt: DateTime.parse(map['started_at'] as String),
      endedAt: DateTime.parse(map['ended_at'] as String),
      context: MonitoringContext(
        passengerStatus:
            PassengerStatus.tryParse(map['passenger_status'] as String?) ??
            PassengerStatus.unknown,
        visiblePassengers: map['visible_passengers'] as int?,
        driverTracked: map['driver_tracking'] == 'tracked',
        calibration: map['calibration_status'] as String? ?? 'locked',
        valid: validMs > 0,
      ),
    );
  }
}

class ContextTimeline {
  ContextTimeline({
    required this.sessionId,
    this.maximumGap = const Duration(seconds: 3),
  });

  final int sessionId;

  final Duration maximumGap;
  ContextSegment? _open;

  ContextSegment? get open => _open;

  ({ContextSegment? closed, ContextSegment? opened}) update(
    MonitoringContext context,
    DateTime at,
  ) {
    final open = _open;
    final gap = open != null && at.difference(open.endedAt) > maximumGap;
    if (open != null && open.context == context && !gap) {
      if (at.isAfter(open.endedAt)) open.endedAt = at;
      return (closed: null, opened: null);
    }
    if (open != null && !gap && at.isAfter(open.endedAt)) open.endedAt = at;
    final next = ContextSegment(
      sessionId: sessionId,
      startedAt: at,
      endedAt: at,
      context: context,
    );
    _open = next;
    return (closed: open, opened: next);
  }

  ContextSegment? close(DateTime at) {
    final open = _open;
    _open = null;
    if (open != null && at.isAfter(open.endedAt)) open.endedAt = at;
    return open;
  }
}
