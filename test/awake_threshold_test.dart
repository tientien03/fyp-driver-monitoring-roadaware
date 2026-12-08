import 'dart:ui';

import 'package:driver_monitoring/features/detection.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic detections only; no camera frames or faces.
BehaviourDetection _d(String className, double confidence) =>
    BehaviourDetection(
      className: className,
      confidence: confidence,
      normalizedBox: const Rect.fromLTRB(0.2, 0.2, 0.6, 0.6),
    );

void main() {
  List<String> kept(List<BehaviourDetection> input) =>
      BehaviourModelService.applyClassThresholds(
        input,
      ).map((d) => '${d.className}:${d.confidence}').toList();

  test('awake is kept from 0.15, below that it is dropped', () {
    expect(kept([_d('awake', 0.15), _d('awake', 0.18)]), [
      'awake:0.15',
      'awake:0.18',
    ]);
    expect(kept([_d('awake', 0.14)]), isEmpty);
  });

  test('every other class still needs 0.25', () {
    expect(
      kept([
        _d('drowsy_eye', 0.2),
        _d('nodding', 0.24),
        _d('turning', 0.15),
        _d('yawn', 0.25),
        _d('texting_phone', 0.6),
      ]),
      ['yawn:0.25', 'texting_phone:0.6'],
    );
  });

  test('low-confidence awake never becomes a detection event', () {
    final tracker = DetectionEventTracker(sessionId: 1);
    final at = DateTime(2026, 11, 24, 9);
    final events = tracker.consume(
      BehaviourDetectionSnapshot(
        status: BehaviourDetectionStatus.detections,
        detections: BehaviourModelService.applyClassThresholds([
          _d('awake', 0.16),
        ]),
        updatedAt: at,
      ),
    );
    expect(events, isEmpty);
  });
}
