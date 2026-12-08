import 'dart:ui';

import 'package:driver_monitoring/features/behaviour_analytics.dart';
import 'package:driver_monitoring/features/calibration.dart';
import 'package:driver_monitoring/features/detection.dart';
import 'package:driver_monitoring/features/driver_tracking.dart';
import 'package:driver_monitoring/features/face_placement.dart';
import 'package:driver_monitoring/features/risk_rules.dart';
import 'package:driver_monitoring/models/detection_event.dart';
import 'package:driver_monitoring/models/session_record.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic boxes and angles only; no camera frames or real faces.
FaceObservation face(
  Rect bounds, {
  int? id,
  double pitch = 0,
  double yaw = 0,
  double ear = 0.3,
}) => FaceObservation(
  bounds: bounds,
  trackingId: id,
  leftEyeOpenRatio: ear,
  rightEyeOpenRatio: ear,
  mouthOpenRatio: 0.05,
  headPitchDegrees: pitch,
  headYawDegrees: yaw,
  headRollDegrees: 0,
  imageBrightness: 120,
  faceCenterX: bounds.center.dx,
  faceCenterY: bounds.center.dy,
  faceScale: bounds.width,
);

const driverBox = Rect.fromLTWH(0.35, 0.25, 0.25, 0.2);
const passengerBox = Rect.fromLTWH(0.02, 0.3, 0.12, 0.1);
final t0 = DateTime(2026, 11, 24, 9);
DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

DriverTargetTracker trackedDriver({List<FaceObservation>? extra}) {
  final tracker = DriverTargetTracker();
  for (var i = 0; i < 4; i++) {
    tracker.update([face(driverBox, id: 1), ...?extra], at(i * 200));
  }
  return tracker;
}

void main() {
  group('Driver target selection and tracking', () {
    test('picks the largest face in the driver area after 4 stable frames', () {
      final tracker = DriverTargetTracker();
      // A bigger face outside the driver area loses to the driver.
      const outside = Rect.fromLTWH(0.0, 0.1, 0.09, 0.5);
      for (var i = 0; i < 3; i++) {
        final s = tracker.update([
          face(outside, id: 9),
          face(driverBox, id: 1),
        ], at(i * 200));
        expect(s.status, DriverTrackingStatus.confirming);
        expect(s.available, isFalse);
      }
      final s = tracker.update([
        face(outside, id: 9),
        face(driverBox, id: 1),
      ], at(600));
      expect(s.status, DriverTrackingStatus.tracked);
      expect(s.driver!.trackingId, 1);
      expect(s.passengers, hasLength(1));
    });

    test('never switches to a larger passenger face', () {
      final tracker = trackedDriver();
      const bigPassenger = Rect.fromLTWH(0.62, 0.1, 0.35, 0.35);
      final s = tracker.update([
        face(bigPassenger, id: 2),
        face(driverBox.shift(const Offset(0.01, 0)), id: 1),
      ], at(1000));
      expect(s.driver!.trackingId, 1);
      expect(s.passengers.single.trackingId, 2);
    });

    test('keeps the last box briefly, then becomes unavailable and lost', () {
      final tracker = trackedDriver();
      final passenger = face(passengerBox, id: 2);
      expect(tracker.update([passenger], at(1500)).available, isTrue);
      final reacquiring = tracker.update([passenger], at(2500));
      expect(reacquiring.status, DriverTrackingStatus.reacquiring);
      expect(reacquiring.available, isFalse);
      // The passenger is never selected automatically.
      final lost = tracker.update([passenger], at(11000));
      expect(lost.status, DriverTrackingStatus.lost);
      expect(lost.driver, isNull);
    });

    test('takes the driver back near the old place after stable frames', () {
      final tracker = trackedDriver();
      tracker.update(const [], at(3000));
      final moved = driverBox.shift(const Offset(0.03, 0.01));
      for (var i = 0; i < 3; i++) {
        expect(
          tracker.update([face(moved, id: 5)], at(3200 + i * 200)).available,
          isFalse,
        );
      }
      final back = tracker.update([face(moved, id: 5)], at(4000));
      expect(back.status, DriverTrackingStatus.tracked);
    });

    test('after a loss, a new face in the driver seat is taken back '
        '(it is not identity tracking)', () {
      final tracker = trackedDriver();
      // Driver gone for over 10 s: lost.
      tracker.update(const [], at(1000));
      expect(
        tracker.update(const [], at(12000)).status,
        DriverTrackingStatus.lost,
      );
      // Someone else (new id, slightly different box) sits in the same seat.
      final other = driverBox.shift(const Offset(0.02, 0.02));
      DriverTrackingSnapshot? s;
      for (var i = 0; i < 4; i++) {
        s = tracker.update([face(other, id: 42)], at(13000 + i * 200));
      }
      expect(s!.status, DriverTrackingStatus.tracked);
      expect(s.driver!.trackingId, 42);
    });

    test('lockTo starts from the calibration anchor', () {
      final tracker = DriverTargetTracker()..lockTo(driverBox);
      expect(tracker.update([face(passengerBox)], at(0)).available, isFalse);
      for (var i = 1; i < 4; i++) {
        tracker.update([face(passengerBox), face(driverBox)], at(i * 200));
      }
      final s = tracker.update([face(passengerBox), face(driverBox)], at(800));
      expect(s.status, DriverTrackingStatus.tracked);
      expect(s.driverBounds, driverBox);
    });
  });

  group('Prediction ownership', () {
    const ownership = PredictionOwnership();
    test('driver, passenger and uncertain boxes', () {
      // Phone below the driver's face (body region).
      const phone = Rect.fromLTWH(0.42, 0.55, 0.1, 0.12);
      expect(
        ownership.classify(
          'texting_phone',
          phone,
          driver: driverBox,
          passengers: [passengerBox],
        ),
        PredictionOwner.driver,
      );
      // Yawn on the passenger's face.
      expect(
        ownership.classify(
          'yawn',
          passengerBox,
          driver: driverBox,
          passengers: [passengerBox],
        ),
        PredictionOwner.passenger,
      );
      // Far from everyone.
      expect(
        ownership.classify(
          'eating_drinking',
          const Rect.fromLTWH(0.85, 0.0, 0.1, 0.08),
          driver: driverBox,
        ),
        PredictionOwner.uncertain,
      );
      // No identified driver: never attributed.
      expect(
        ownership.classify('yawn', driverBox, driver: null),
        PredictionOwner.uncertain,
      );
    });

    test('drops passenger detections, keeps model coordinates', () {
      final tracking = trackedDriver(
        extra: [face(passengerBox, id: 2)],
      ).update([face(driverBox, id: 1), face(passengerBox, id: 2)], at(900));
      final detections = [
        BehaviourDetection(
          className: 'yawn',
          confidence: 0.8,
          normalizedBox: mirrorBox(driverBox),
        ),
        BehaviourDetection(
          className: 'yawn',
          confidence: 0.7,
          normalizedBox: mirrorBox(passengerBox),
        ),
      ];
      final kept = ownership.driverDetections(detections, tracking);
      expect(kept.single.confidence, 0.8);
      expect(kept.single.normalizedBox, mirrorBox(driverBox));
    });
  });

  group('Adaptive model crop', () {
    const small = Rect.fromLTWH(0.45, 0.2, 0.1, 0.1); // area 0.01
    DriverTrackingSnapshot tracked(Rect box) => DriverTrackingSnapshot(
      status: DriverTrackingStatus.tracked,
      driver: face(box),
      driverBounds: box,
    );

    test('turns on after the hold, keeps the frame aspect, maps back', () {
      final roi = AdaptiveRoiController();
      expect(
        roi.update(tracked(small), at(0), yawDeviation: 0, pitchDeviation: 0),
        isNull,
      );
      final crop = roi.update(
        tracked(small),
        at(2100),
        yawDeviation: 0,
        pitchDeviation: 0,
      );
      expect(crop, isNotNull);
      // Square in normalised units = same aspect as the frame; at most 2x.
      expect(crop!.width, closeTo(crop.height, 1e-9));
      expect(crop.width, greaterThanOrEqualTo(0.5));
      expect(crop.left, greaterThanOrEqualTo(0));
      expect(crop.bottom, lessThanOrEqualTo(1));
      final full = AdaptiveRoiController.toFullFrame(
        const Rect.fromLTRB(0, 0, 1, 1),
        crop,
      );
      expect(full, crop);
      final mid = AdaptiveRoiController.toFullFrame(
        const Rect.fromLTRB(0.5, 0.5, 0.5, 0.5),
        crop,
      );
      expect(mid.left, closeTo(crop.center.dx, 1e-9));
    });

    test('a turned head does not change the size estimate', () {
      final roi = AdaptiveRoiController();
      const large = Rect.fromLTWH(0.3, 0.2, 0.3, 0.3); // area 0.09
      roi.update(tracked(large), at(0), yawDeviation: 0, pitchDeviation: 0);
      for (var i = 1; i <= 15; i++) {
        // Narrow box while turned: ignored, so no crop.
        roi.update(
          tracked(small),
          at(i * 200),
          yawDeviation: 40,
          pitchDeviation: 0,
        );
      }
      expect(roi.faceArea, closeTo(0.09, 1e-9));
      expect(roi.active, isFalse);
    });

    test('falls back to the full frame when the driver is unavailable', () {
      final roi = AdaptiveRoiController();
      roi.update(tracked(small), at(0), yawDeviation: 0, pitchDeviation: 0);
      roi.update(tracked(small), at(2100), yawDeviation: 0, pitchDeviation: 0);
      expect(
        roi.update(
          const DriverTrackingSnapshot(
            status: DriverTrackingStatus.reacquiring,
          ),
          at(2300),
        ),
        isNull,
      );
    });
  });

  group('Visible passenger count', () {
    DriverTrackingSnapshot withPassengers(int n) => DriverTrackingSnapshot(
      status: DriverTrackingStatus.tracked,
      driver: face(driverBox),
      driverBounds: driverBox,
      passengers: [for (var i = 0; i < n; i++) face(passengerBox)],
    );

    test('steady count, slow to change, unknown without a driver', () {
      final est = PassengerCountEstimator();
      expect(est.update(withPassengers(1), at(0)), isNull); // not enough yet
      for (var ms = 200; ms <= 1200; ms += 200) {
        est.update(withPassengers(1), at(ms));
      }
      expect(est.count, 1);
      // A one-frame occlusion does not change it.
      expect(est.update(withPassengers(0), at(1400)), 1);
      // A lasting change is accepted after the hold.
      int? last;
      for (var ms = 1600; ms <= 8000; ms += 200) {
        last = est.update(withPassengers(0), at(ms));
      }
      expect(last, 0);
      // Driver unavailable: unknown, not zero.
      expect(
        est.update(
          const DriverTrackingSnapshot(status: DriverTrackingStatus.lost),
          at(10500),
        ),
        isNull,
      );
      expect(PassengerStatus.fromCount(null), PassengerStatus.unknown);
      expect(PassengerStatus.fromCount(0), PassengerStatus.none);
    });
  });

  group('Context timeline', () {
    MonitoringContext ctx(int? n, {bool valid = true}) => MonitoringContext(
      passengerStatus: PassengerStatus.fromCount(n),
      visiblePassengers: n,
      driverTracked: valid,
      calibration: 'locked',
      valid: valid,
    );

    test('a change or a gap starts a new segment', () {
      final timeline = ContextTimeline(sessionId: 1);
      expect(timeline.update(ctx(0), at(0)).opened, isNotNull);
      expect(timeline.update(ctx(0), at(1000)).opened, isNull);
      final change = timeline.update(ctx(1), at(2000));
      expect(change.closed!.durationMs, 2000);
      expect(change.closed!.validMs, 2000);
      // 10 s without updates (camera paused) is not covered.
      final gap = timeline.update(ctx(1), at(12000));
      expect(gap.closed!.endedAt, at(2000));
      final unavailable = timeline.update(ctx(null, valid: false), at(13000));
      expect(unavailable.closed!.validMs, 1000);
      final last = timeline.close(at(14000))!;
      expect(last.validMs, 0);
      expect(
        ContextSegment.fromMap({
          ...last.toMap(),
          'id': 3,
        }).context.passengerStatus,
        PassengerStatus.unknown,
      );
    });
  });

  group('Head movement rules', () {
    final calibration = CalibrationResult(
      baseline: LiveCalibrationController.demoBaseline,
      thresholds: const AdaptiveThresholdService().calculate(
        LiveCalibrationController.demoBaseline,
        const CalibrationConfig(),
      ),
    );
    TemporalRiskSnapshot feed(
      TemporalRiskRules rules,
      List<(int, double, double)> samples,
    ) {
      late TemporalRiskSnapshot last;
      for (final (ms, pitch, yaw) in samples) {
        final f = face(driverBox, pitch: pitch, yaw: yaw);
        last = rules.update(
          FacePlacementSnapshot.detected([f]),
          timestamp: at(ms),
          driverSelected: true,
          driverFace: f,
        );
        if (last.nodCycle != null) return last;
      }
      return last;
    }

    test('a quick drop and recovery is a nod', () {
      final rules = TemporalRiskRules(calibration: calibration);
      final s = feed(rules, [
        (0, 0, 0),
        (200, 0, 0),
        (400, -8, 0),
        (600, -18, 0),
        (800, -16, 0),
        (1000, -3, 0),
      ]);
      expect(s.nodCycle, isNotNull);
      expect(s.nodCycle!.start, at(200));
      expect(s.nodCycle!.end, at(1000));
      expect(s.nodAngleRecent, isTrue);
    });

    test('a nod still counts if the face is lost while down', () {
      final rules = TemporalRiskRules(calibration: calibration);
      final s = feed(rules, [
        (0, 0, 0),
        (200, 0, 0),
        (400, -18, 0),
        // Face hidden for 1.6 s (chin down), back within 3 s of going down.
        (2000, -2, 0),
      ]);
      expect(s.nodCycle, isNotNull);
      expect(s.nodCycle!.end, at(2000));
    });

    test('back within 6 degrees of where the nod started counts', () {
      final rules = TemporalRiskRules(calibration: calibration);
      final s = feed(rules, [
        (0, -3, 0),
        (200, -3, 0),
        (400, -16, 0),
        (600, -16, 0),
        // 8.5 degrees below the calibrated pose, but within 6 of the start.
        (800, -8.5, 0),
      ]);
      expect(s.nodCycle, isNotNull);
    });

    test('a slow drift down or a held head-down is not a nod', () {
      final slow = TemporalRiskRules(calibration: calibration);
      final drift = feed(slow, [
        for (var i = 0; i <= 15; i++) (i * 200, -i * 1.0, 0),
        (3200, 0, 0),
      ]);
      expect(drift.nodCycle, isNull);

      final held = TemporalRiskRules(calibration: calibration);
      final s = feed(held, [
        (0, 0, 0),
        (200, -20, 0),
        for (var ms = 400; ms <= 6000; ms += 200) (ms, -20, 0),
      ]);
      expect(s.nodCycle, isNull);
      expect(s.headDown, isTrue);
      // A static downward head no longer supports a model "nodding".
      expect(s.nodAngleRecent, isFalse);
      expect(feed(held, [(6200, 0, 0)]).nodCycle, isNull);
    });

    test('without the model, closed eyes count only after 2.5 s', () {
      TemporalRiskSnapshot closeEyes(int untilMs) {
        final rules = TemporalRiskRules(calibration: calibration);
        late TemporalRiskSnapshot last;
        for (var ms = 0; ms <= untilMs; ms += 200) {
          final f = face(driverBox, ear: 0.1);
          last = rules.update(
            FacePlacementSnapshot.detected([f]),
            timestamp: at(ms),
            driverSelected: true,
            driverFace: f,
          );
        }
        return last;
      }

      // No model result was ever given: ML Kit alone (28 Nov 2026).
      final mid = closeEyes(2000);
      expect(mid.eyeClosureConfirmed, isTrue); // 1.5 s: enough with model
      expect(mid.drowsyEye, isFalse); // but not alone
      final long = closeEyes(2800);
      expect(long.drowsyEye, isTrue);
      expect(long.drowsyEyeConfidence, isNull);
    });

    test('looking down is not turning; a held turn is', () {
      final down = TemporalRiskRules(calibration: calibration);
      final s = feed(down, [
        for (var ms = 0; ms <= 2000; ms += 200) (ms, -45, 32),
      ]);
      expect(s.lookingAway, isFalse);

      final turn = TemporalRiskRules(calibration: calibration);
      final t = feed(turn, [
        for (var ms = 0; ms <= 2000; ms += 200) (ms, 0, 40),
      ]);
      expect(t.lookingAway, isTrue);
      expect(t.turnAngleRecent, isTrue);
    });
  });

  test('calibration with a passenger calibrates and anchors the driver', () {
    final controller = LiveCalibrationController(
      config: const CalibrationConfig(
        targetDuration: Duration(seconds: 2),
        minimumSamples: 5,
      ),
    )..start();
    for (var ms = 0; ms <= 3000; ms += 200) {
      controller.accept(
        FacePlacementSnapshot.detected([
          face(passengerBox, id: 2),
          face(driverBox, id: 1),
        ]),
        receivedAt: at(ms),
      );
    }
    final result = controller.state.result;
    expect(result, isNotNull);
    expect(result!.driverBounds, driverBox);
    expect(
      result.baseline.averageFaceCenterX,
      closeTo(driverBox.center.dx, 1e-9),
    );
    controller.dispose();
  });

  test('passenger context rates per valid hour', () {
    DetectionEvent event(String type, String context) => DetectionEvent(
      sessionId: 1,
      eventType: type,
      detectedAt: t0,
      confidence: 0.9,
      passengerContext: context,
    );
    ContextSegment segment(int? n, int minutes) => ContextSegment(
      sessionId: 1,
      startedAt: t0,
      endedAt: t0.add(Duration(minutes: minutes)),
      context: MonitoringContext(
        passengerStatus: PassengerStatus.fromCount(n),
        visiblePassengers: n,
        driverTracked: true,
        calibration: 'locked',
        valid: true,
      ),
    );
    final data = [
      SessionDataset(
        session: SessionRecord(
          id: 1,
          title: 'Monitoring session',
          startedAt: t0,
          durationMinutes: 90,
          coveragePercent: 100,
          summary: '',
        ),
        events: [
          event('yawn', 'present'),
          event('texting_phone', 'none'),
          event('turning', 'none'),
        ],
        contexts: [segment(0, 60), segment(1, 30)],
      ),
    ];
    final rates = const BehaviourAnalytics().passengerContext(data);
    final none = rates.firstWhere((r) => r.status == PassengerStatus.none);
    final present = rates.firstWhere(
      (r) => r.status == PassengerStatus.present,
    );
    expect(none.distractionPerHour, closeTo(2, 1e-9));
    expect(present.fatiguePerHour, closeTo(2, 1e-9));
    expect(
      rates.firstWhere((r) => r.status == PassengerStatus.unknown).enoughData,
      isFalse,
    );
  });

  group('DriverOverlay colours', () {
    tearDown(() => DriverOverlay.current = null);

    test('no tracking: every box is drawn plainly', () {
      DriverOverlay.current = null;
      expect(DriverOverlay.ownerOfFace(face(driverBox)), isNull);
      expect(DriverOverlay.ownerOfBox('phone', driverBox), isNull);
      DriverOverlay.current = DriverTrackingSnapshot.off;
      expect(DriverOverlay.ownerOfFace(face(driverBox)), isNull);
    });

    test('driver and passenger faces and boxes get their owner', () {
      final driver = face(driverBox, id: 1);
      final passenger = face(passengerBox, id: 2);
      DriverOverlay.current = DriverTrackingSnapshot(
        status: DriverTrackingStatus.tracked,
        driver: driver,
        driverBounds: driverBox,
        passengers: [passenger],
      );
      expect(
        DriverOverlay.ownerOfFace(face(driverBox, id: 1)),
        PredictionOwner.driver,
      );
      expect(DriverOverlay.ownerOfFace(passenger), PredictionOwner.passenger);
      expect(
        DriverOverlay.ownerOfBox('yawn', driverBox),
        PredictionOwner.driver,
      );
      expect(
        DriverOverlay.ownerOfBox('yawn', passengerBox),
        PredictionOwner.passenger,
      );
    });

    test('driver not identified: other faces are uncertain', () {
      DriverOverlay.current = DriverTrackingSnapshot.searching;
      expect(
        DriverOverlay.ownerOfFace(face(passengerBox)),
        PredictionOwner.uncertain,
      );
      expect(
        DriverOverlay.ownerOfBox('phone', passengerBox),
        PredictionOwner.uncertain,
      );
    });
  });
}
