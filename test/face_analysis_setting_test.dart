import 'dart:typed_data';

import 'package:driver_monitoring/data/csv_export.dart';
import 'package:driver_monitoring/features/face_placement.dart';
import 'package:driver_monitoring/models/session_record.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic grey frames only; no real faces.
class _CountingAnalyzer implements FaceAnalyzer {
  int initCalls = 0, detectCalls = 0, closeCalls = 0;

  @override
  Future<void> initialize() async => initCalls++;

  @override
  Future<List<FaceObservation>> detect(FaceAnalysisFrame frame) async {
    detectCalls++;
    return const [];
  }

  @override
  Future<void> close() async => closeCalls++;
}

FaceAnalysisFrame _frame(int luma) => FaceAnalysisFrame(
  bytes: Uint8List(64 * 48 * 3 ~/ 2)..fillRange(0, 64 * 48, luma),
  width: 64,
  height: 48,
  rotation: 270,
);

void main() {
  test('face analysis is on by default', () {
    expect(FaceAnalysisSetting.enabled, isTrue);
  });

  test('off: ML Kit is never called, brightness is still measured', () async {
    final analyzer = _CountingAnalyzer();
    final controller = FacePlacementController(analyzer, enabled: false);
    await controller.initialize();
    // Stays `checking` so the camera still starts its frame stream.
    expect(controller.value.status, FacePlacementStatus.checking);
    await controller.process(() => _frame(20));
    expect(controller.value.status, FacePlacementStatus.off);
    expect(controller.value.frameBrightness, 20);
    expect(controller.value.faces, isEmpty);
    expect(controller.value.placementResult, CameraPlacementResult.unavailable);
    await controller.close();
    expect(
      [analyzer.initCalls, analyzer.detectCalls, analyzer.closeCalls],
      [0, 0, 0],
    );
  });

  test('on: frames go to the face analyzer', () async {
    final analyzer = _CountingAnalyzer();
    final controller = FacePlacementController(analyzer, enabled: true);
    await controller.initialize();
    await controller.process(() => _frame(120));
    expect(controller.value.status, FacePlacementStatus.noFace);
    await controller.close();
    expect(
      [analyzer.initCalls, analyzer.detectCalls, analyzer.closeCalls],
      [1, 1, 1],
    );
  });

  group('session record (database v19)', () {
    Map<String, Object?> row(Object? value) => {
      'id': 1,
      'title': 't',
      'started_at': DateTime(2026, 11, 24).toIso8601String(),
      'duration_minutes': 1,
      'coverage_percent': 0,
      'summary': '',
      'face_analysis': value,
    };

    test('older sessions (null) read as face analysis on', () {
      expect(SessionRecord.fromMap(row(null)).faceAnalysis, isTrue);
      expect(SessionRecord.fromMap(row(1)).faceAnalysis, isTrue);
      expect(SessionRecord.fromMap(row(0)).faceAnalysis, isFalse);
    });

    test('model-only sessions are saved and exported as 0', () {
      final record = SessionRecord.fromMap(row(0));
      expect(record.toMap()['face_analysis'], 0);
      final csv = sessionsCsv([
        ExportSession(id: 1, label: 't', record: record),
      ])['sessions.csv']!.trim().split('\n');
      final column = csv.first.split(',').indexOf('face_analysis');
      expect(column, greaterThan(0));
      expect(csv[1].split(',')[column], '0');
    });
  });
}
