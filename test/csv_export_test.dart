import 'package:driver_monitoring/data/csv_export.dart';
import 'package:driver_monitoring/models/detection_event.dart';
import 'package:driver_monitoring/models/session_record.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic records only; no real driver data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final start = DateTime(2026, 11, 21, 9);
  final session = ExportSession(
    id: 7,
    label: 'Monitoring session, "test"',
    record: SessionRecord(
      id: 7,
      title: 'Monitoring session',
      startedAt: start,
      durationMinutes: 20,
      durationSeconds: 1200,
      coveragePercent: 100,
      summary: 'Synthetic',
    ),
    events: [
      DetectionEvent(
        sessionId: 7,
        eventType: 'eating_drinking',
        detectedAt: start.add(const Duration(minutes: 3)),
        confidence: 0.8,
        durationMs: 5000,
      ),
    ],
  );

  test('real sessions export with their own id and title', () {
    final csv = sessionsCsv([session]);
    expect(csv.keys, hasLength(7));
    final sessions = csv['sessions.csv']!.trim().split('\n');
    expect(sessions.first, startsWith('session_id,title,'));
    // Commas and quotes in a title are escaped.
    expect(sessions[1], startsWith('7,"Monitoring session, ""test""",'));
    expect(csv['detection_events.csv'], contains('7,eating_drinking'));
  });

  test('sessions without a score or model speed give header-only files', () {
    final csv = sessionsCsv([session]);
    expect(csv['score_breakdown.csv']!.trim().split('\n'), hasLength(1));
    expect(csv['score_minutes.csv']!.trim().split('\n'), hasLength(1));
    expect(csv['model_performance.csv']!.trim().split('\n'), hasLength(1));
  });

  test('saveZip sends the files to Android and reports a cancel', () async {
    const channel = MethodChannel('roadaware/export');
    Object? sent;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          sent = call.arguments;
          return false; // driver closed the Save-as screen
        });
    final saved = await DataExportService().saveZip('x.zip', {'a.csv': 'a\n'});
    expect(saved, isFalse);
    expect((sent as Map)['fileName'], 'x.zip');
  });
}
