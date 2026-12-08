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

// ── 1. Driver target tracker ─────────────────────────────────────────────────

enum DriverTrackingStatus {
  /// Face analysis off: no driver selection, model only.
  off,

  /// No driver chosen yet; looking for the nearest face in the driver area.
  searching,

  /// A candidate was found and must stay stable before it is used.
  confirming,

  /// The selected driver is visible.
  tracked,

  /// The driver was lost; only a face near their last place can take over.
  reacquiring,

  /// Lost for too long. Monitoring is unavailable until the driver re-selects
  /// (Re-select driver) or recalibrates. No other face is chosen by itself.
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

  /// Expected driver area for the phone placement (mirrored display
  /// coordinates). Faces inside it are preferred.
  final Rect driverRegion;

  /// Score multiplier for a face whose centre is outside [driverRegion].
  final double outsideRegionWeight;

  /// Faces smaller than this (area, 0–1) are ignored as unreliable.
  final double minimumFaceArea;

  /// Consecutive analysed frames (about 5 per second) a new candidate must
  /// stay in place before it becomes the driver.
  final int confirmFrames;

  /// How long the last driver box is still used after the face is lost
  /// (blink-length occlusion, a quick glance).
  final Duration lossGrace;

  /// After this long without the driver, status becomes [lost].
  final Duration reacquireTimeout;

  /// Maximum centre distance, in driver face heights, for a frame-to-frame
  /// match without a tracking id.
  final double matchDistance;

  /// Same, for taking the driver back after a loss.
  final double reacquireDistance;

  /// Largest allowed size ratio between consecutive driver boxes.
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

  /// The driver's face in this frame; null when not visible.
  final FaceObservation? driver;

  /// Driver box used for association: this frame's, or the last one during
  /// [DriverTrackingConfig.lossGrace]. Null when the driver is unavailable.
  final Rect? driverBounds;

  /// Valid faces other than the driver in this frame (only while the driver
  /// is identified; otherwise nobody can be called a passenger).
  final List<FaceObservation> passengers;

  /// Detections and face measurements can be attributed to the driver.
  bool get available => driverBounds != null;
}

/// Chooses the driver once and keeps them; never switches to a passenger
/// because their face is larger or closer.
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

  /// Last known driver box (kept while lost, for reacquisition).
  Rect? get lastKnownBounds => _bounds;

  /// Starts from a known driver position (the calibration anchor). The
  /// first face near it is taken back after [DriverTrackingConfig.confirmFrames].
  void lockTo(Rect bounds, {int? trackingId}) {
    _bounds = bounds;
    _trackingId = trackingId;
    _lastSeenAt = null;
    _lockedAt = null;
    _status = DriverTrackingStatus.reacquiring;
    _clearCandidate();
    _snapshot = DriverTrackingSnapshot(status: _status);
  }

  /// Forgets the driver and selects again (manual "Re-select driver").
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

  /// Centre distance in units of the reference face height.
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

// ── 2. Prediction ownership (driver / passenger / uncertain) ────────────────

enum PredictionOwner { driver, passenger, uncertain }

/// Model classes judged by the face area; the rest (phone, food, grooming)
/// by the upper-body area, where the hands are.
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

  /// Share of the detection box that must fall in the driver area when its
  /// centre does not.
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

  /// [box] is the model box mirrored to display coordinates. Centre
  /// containment and overlap are both used (not IoU alone); when the box
  /// fits both the driver and a passenger, the nearer face (in face sizes)
  /// wins, and a tie is uncertain.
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

  /// Keeps only driver-associated detections (boxes stay in model
  /// coordinates). Passenger and uncertain ones are dropped.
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

/// Latest driver tracking for the camera overlay: driver and passenger boxes
/// get different colours (25 Nov 2026). Display only; recording uses the
/// session's own tracking. Null outside a monitoring session with face
/// analysis, where every box keeps the plain colour.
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

  /// Owner of a model box in display (mirrored) coordinates; null = no
  /// tracking, draw plainly.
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

  /// Owner of a detected face; null = no tracking, draw plainly.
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

// ── 3. Adaptive model crop (driver ROI) ──────────────────────────────────────

/// The crop the behaviour model uses for its next frame: upright, NOT
/// mirrored, normalised to the full frame. Null = full frame. Set by the
/// monitoring session, read by [BehaviourDetectionController].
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

  /// Turn the crop on when the driver's face area (share of the frame) stays
  /// below this for [switchHold]; off when it stays above
  /// [deactivateAboveArea]. Two thresholds stop it flickering.
  final double activateBelowArea;
  final double deactivateAboveArea;
  final Duration switchHold;

  /// Face size is only learned while the head faces forward, so a turned
  /// head (narrower box) is not read as the camera moving away.
  final double frontalYawDegrees;
  final double frontalPitchDegrees;
  final double sizeSmoothing;
  final double positionSmoothing;

  /// Crop side (normalised, same aspect as the frame) in face heights, and
  /// how far below the face centre it is centred, so head, shoulders, upper
  /// body and hands stay in view.
  final double cropFaceHeights;
  final double centreBelowFaceHeights;

  /// Smallest crop side: at most 2× magnification, so hands and objects
  /// near the edge are kept.
  final double minimumCropSize;
}

/// Decides when to crop the frame around the driver before the model's own
/// resize/letterbox to its 416 px input, and maps boxes back.
class AdaptiveRoiController {
  AdaptiveRoiController({this.config = const AdaptiveRoiConfig()});

  final AdaptiveRoiConfig config;
  double? _faceArea; // smoothed, frontal frames only
  double? _faceHeight;
  bool _active = false;
  DateTime? _switchCandidateSince;
  Rect? _crop; // mirrored display coordinates

  bool get active => _active && _crop != null;

  /// Smoothed driver face area (share of the frame), for the details row.
  double? get faceArea => _faceArea;

  void reset() {
    _faceArea = _faceHeight = null;
    _active = false;
    _switchCandidateSince = null;
    _crop = null;
  }

  /// Returns the crop for the model (upright, not mirrored) or null for the
  /// full frame. [yawDeviation]/[pitchDeviation] are relative to the
  /// calibrated forward pose.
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

  /// Maps a box from the cropped image back to the full frame (both upright
  /// and not mirrored). The model's letterbox padding is already removed by
  /// the plugin, which returns boxes normalised to the image it was given.
  static Rect toFullFrame(Rect box, Rect crop) => Rect.fromLTRB(
    crop.left + box.left * crop.width,
    crop.top + box.top * crop.height,
    crop.left + box.right * crop.width,
    crop.top + box.bottom * crop.height,
  );
}

// ── 4. Visible passenger count ───────────────────────────────────────────────

/// Faces seen besides the driver, steadied over a few seconds. This is the
/// number of *visible* passengers, not the vehicle's occupancy. Null means
/// unknown (no driver identified or no recent frames), which is different
/// from zero.
class PassengerCountEstimator {
  PassengerCountEstimator({
    this.window = const Duration(seconds: 3),
    this.minimumCoverage = const Duration(seconds: 1),
    this.changeHold = const Duration(seconds: 2),
    this.unknownAfter = const Duration(seconds: 2),
  });

  final Duration window;
  final Duration minimumCoverage;

  /// A new count must be the most common value for this long before it is
  /// shown (a passenger hidden for a moment does not change it).
  final Duration changeHold;

  /// With no driver-identified frame for this long, the count is unknown.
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

// ── 5. Context timeline (saved as context_segments) ──────────────────────────

/// What was true during one stretch of a session.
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

  /// 'locked' (calibrated to the selected driver) or 'model_only'.
  final String calibration;

  /// Counts as valid monitored time: driver identified, camera running and
  /// lighting usable. Unavailable time is never valid.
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

/// Splits a session into segments whenever the context changes, so every
/// change is kept (not just the final passenger count).
class ContextTimeline {
  ContextTimeline({
    required this.sessionId,
    this.maximumGap = const Duration(seconds: 3),
  });

  final int sessionId;

  /// Longer gaps between updates (camera paused, app stopped) are not
  /// covered by any segment, so they never count as monitored time.
  final Duration maximumGap;
  ContextSegment? _open;

  ContextSegment? get open => _open;

  /// Returns the segment that just closed (if the context changed) and
  /// extends or opens the current one.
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

  /// Ends the session's last segment.
  ContextSegment? close(DateTime at) {
    final open = _open;
    _open = null;
    if (open != null && at.isAfter(open.endedAt)) open.endedAt = at;
    return open;
  }
}
