import 'package:driver_monitoring/features/calibration.dart';
import 'package:driver_monitoring/features/face_placement.dart';
import 'package:driver_monitoring/features/risk_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('demo calibration completes with the typical baseline', () async {
    final controller = LiveCalibrationController();
    addTearDown(controller.dispose);
    controller.startDemo(duration: const Duration(milliseconds: 300));
    expect(controller.isDemo, isTrue);
    expect(controller.state.isComplete, isFalse);

    await Future<void>.delayed(const Duration(milliseconds: 600));
    final state = controller.state;
    expect(state.isComplete, isTrue);
    expect(state.progress, 1);
    expect(
      state.result!.baseline,
      same(LiveCalibrationController.demoBaseline),
    );
    expect(state.result!.baseline.sampleCount, 0);
    expect(
      state.result!.thresholds.eyeClosureThreshold,
      closeTo(0.28 * controller.config.eyeClosureRatioMultiplier, 1e-9),
    );
    // 27 Nov 2026: drowsy eyes need a deeper closure (0.75) than a blink
    // (0.80), so loosening eye warnings does not change the blink count.
    expect(controller.config.eyeClosureRatioMultiplier, 0.75);
    expect(state.result!.thresholds.blinkThreshold, closeTo(0.28 * 0.80, 1e-9));
    expect(
      TemporalRiskRules.defaultMinimumEyeClosureDuration,
      const Duration(milliseconds: 1500),
    );
  });

  test('start() after a demo returns to real calibration', () {
    final controller = LiveCalibrationController();
    addTearDown(controller.dispose);
    controller.startDemo();
    controller.start();
    expect(controller.isDemo, isFalse);
    expect(controller.state.isRunning, isTrue);
    expect(controller.state.result, isNull);
  });

  test('live snapshots are ignored during the demo', () {
    final controller = LiveCalibrationController();
    addTearDown(controller.dispose);
    controller.startDemo();
    final before = controller.state;
    controller.accept(FacePlacementSnapshot(FacePlacementStatus.noFace));
    expect(controller.state, same(before));
  });
}
