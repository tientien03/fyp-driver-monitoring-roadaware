import 'package:driver_monitoring/data/demo_data.dart';
import 'package:driver_monitoring/features/alerts.dart';
import 'package:driver_monitoring/features/behaviour_analytics.dart';
import 'package:driver_monitoring/features/driver_tracking.dart';
import 'package:driver_monitoring/features/detection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 20, 12);
  final sessions = buildDemoSessions(now: now);

  test('25 labelled sessions over four weeks, none in the future', () {
    expect(sessions, hasLength(25));
    for (final s in sessions) {
      expect(s.record.title, demoSessionTitle);
      expect(
        s.record.startedAt
            .add(Duration(seconds: s.record.elapsedSeconds))
            .isAfter(now),
        isFalse,
      );
      expect(now.difference(s.record.startedAt).inDays, lessThan(29));
    }
  });

  test('scores come from the real scorer and cover all risk levels', () {
    for (final s in sessions) {
      expect(s.record.riskScoreAtEnd, s.score.score);
      expect(s.score.minutes, isNotEmpty);
      expect(s.record.coveragePercent, inInclusiveRange(1, 100));
    }
    final levels = sessions.map((s) => s.record.riskLevelAtEnd).toSet();
    expect(levels, containsAll(['Low', 'Medium', 'High']));
  });

  test('warnings follow the alert policy cooldown', () {
    for (final s in sessions) {
      final byCategory = <String, DateTime>{};
      for (final a in s.alerts) {
        final last = byCategory[a.category];
        if (last != null) {
          expect(
            a.alertedAt.difference(last) >= AlertPolicy.defaultCooldown,
            isTrue,
          );
        }
        byCategory[a.category] = a.alertedAt;
      }
    }
    expect(sessions.expand((s) => s.alerts), isNotEmpty);
  });

  test('working status, passenger context and analytics have data', () {
    expect(sessions.where((s) => s.record.working == true), isNotEmpty);
    expect(sessions.where((s) => s.record.working == false), isNotEmpty);
    for (final s in sessions) {
      expect(s.contexts, isNotEmpty);
      // Segments cover the session without gaps or overlaps.
      for (var k = 1; k < s.contexts.length; k++) {
        expect(s.contexts[k].startedAt, s.contexts[k - 1].endedAt);
      }
      expect(s.events.every((e) => e.passengerContext != null), isTrue);
      if (s.record.working == true) expect(s.record.workingSource, isNotNull);
    }
    // Some time with the driver not identified, never counted as valid.
    final missing = sessions
        .expand((s) => s.contexts)
        .where((c) => !c.context.driverTracked);
    expect(missing, isNotEmpty);
    expect(missing.every((c) => c.validMs == 0), isTrue);
    final data = [
      for (final s in sessions)
        SessionDataset(
          session: s.record,
          events: s.events,
          minutes: s.score.minutes,
          contexts: s.contexts,
        ),
    ];
    const analytics = BehaviourAnalytics();
    final rates = analytics.passengerContext(data);
    for (final status in [PassengerStatus.none, PassengerStatus.present]) {
      expect(rates.firstWhere((r) => r.status == status).enoughData, isTrue);
    }
    final [working, notWorking] = analytics.workingComparison(data);
    expect(working.enoughData && notWorking.enoughData, isTrue);
  });

  test('repeatable and exportable as CSV', () {
    final again = buildDemoSessions(now: now);
    expect(again.map((s) => s.score.score), sessions.map((s) => s.score.score));
    final csv = demoDataCsv(sessions);
    expect(
      csv.keys,
      containsAll([
        'sessions.csv',
        'detection_events.csv',
        'score_minutes.csv',
        'alert_events.csv',
      ]),
    );
    expect(csv.keys, isNot(contains('forecast_records.csv')));
    expect(csv['sessions.csv']!.trim().split('\n'), hasLength(26));
    expect(tryCategoryForEventType('yawn'), DetectionEventCategory.fatigue);
  });
}
