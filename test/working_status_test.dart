import 'package:driver_monitoring/data/csv_export.dart';
import 'package:driver_monitoring/features/behaviour_analytics.dart';
import 'package:driver_monitoring/features/risk_rules.dart';
import 'package:driver_monitoring/features/working_status.dart';
import 'package:driver_monitoring/models/detection_event.dart';
import 'package:driver_monitoring/models/session_record.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStore implements WorkingStatusStore {
  final periods = <WorkPeriod>[];
  DateTime? dismissed;

  @override
  Future<WorkPeriod?> openWorkPeriod() async =>
      periods.where((p) => p.open).lastOrNull;

  @override
  Future<int> insertWorkPeriod(WorkPeriod period) async {
    periods.add(period);
    return periods.length;
  }

  @override
  Future<void> endWorkPeriod(int id, DateTime endedAt) async {
    periods[id - 1].endedAt = endedAt;
  }

  @override
  Future<DateTime?> promptDismissedAt() async => dismissed;

  @override
  Future<void> setPromptDismissedAt(DateTime at) async => dismissed = at;
}

final t0 = DateTime(2026, 11, 24, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

void main() {
  group('When to ask "starting work?"', () {
    test(
      'RoadAware opening asks; Start Working records time and source',
      () async {
        final store = _FakeStore();
        final c = WorkingStatusController(store);
        expect(c.askOnAppOpen(at(0)), isTrue);
        expect(c.askOnAppOpen(at(0)), isFalse); // already open
        await c.startWorking(WorkingSource.appOpen, at(1));
        expect(c.isWorking, isTrue);
        expect(store.periods.single.startedAt, at(1));
        expect(store.periods.single.source, WorkingSource.appOpen);
        expect(c.askOnAppOpen(at(5)), isFalse); // working: never asked
      },
    );

    test('Not Now on opening: 30 min quiet, kept across a restart', () async {
      final store = _FakeStore();
      final c = WorkingStatusController(store);
      c.askOnAppOpen(at(0));
      await c.notNow(at(0));
      expect(c.isWorking, isFalse);
      expect(c.askOnAppOpen(at(10)), isFalse);
      expect(c.cooldownLeft(at(10)), const Duration(minutes: 20));
      final restarted = WorkingStatusController(store, clock: () => at(15));
      await restarted.restore();
      expect(restarted.askOnAppOpen(at(15)), isFalse);
      expect(restarted.askOnAppOpen(at(31)), isTrue);
    });

    test(
      'Start Monitoring always asks when not working, no cooldown',
      () async {
        final c = WorkingStatusController(_FakeStore());
        await c.notNow(at(0)); // quiet after an app-open Not Now
        expect(c.askAtStartMonitoring(), isTrue);
        expect(c.askAtStartMonitoring(), isFalse); // already open
        c.declineAtStartMonitoring();
        expect(c.cooldownLeft(at(1)), isNotNull); // unchanged
        expect(c.askAtStartMonitoring(), isTrue);
        await c.startWorking(WorkingSource.startMonitoring, at(2));
        expect(c.askAtStartMonitoring(), isFalse);
      },
    );

    test(
      'working survives a restart; ends at session end or by hand',
      () async {
        final store = _FakeStore();
        await WorkingStatusController(
          store,
        ).startWorking(WorkingSource.manual, at(0));
        final restarted = WorkingStatusController(store);
        await restarted.restore();
        expect(restarted.isWorking, isTrue);
        await restarted.endWorking(at(90));
        expect(restarted.isWorking, isFalse);
        expect(store.periods.single.endedAt, at(90));
      },
    );

    test('older sources still read back', () {
      expect(
        WorkingSource.tryParse('grab_detected'),
        WorkingSource.grabDetected,
      );
      expect(WorkingSource.tryParse('nonsense'), isNull);
    });
  });

  SessionRecord record(int id, bool? working) => SessionRecord(
    id: id,
    title: 'Monitoring session',
    startedAt: t0,
    durationMinutes: 60,
    coveragePercent: 100,
    summary: '',
    riskScoreAtEnd: working == true ? 70 : 90,
    working: working,
    workingSource: working == true ? 'start_monitoring' : null,
  );

  test('session record keeps working status; null stays unknown', () {
    final saved = SessionRecord.fromMap({...record(1, true).toMap(), 'id': 1});
    expect(saved.working, isTrue);
    expect(saved.workingSource, 'start_monitoring');
    final old = SessionRecord.fromMap({...record(2, null).toMap(), 'id': 2});
    expect(old.working, isNull);
  });

  test('working vs not working rates; unknown sessions left out', () {
    MinuteScore minute(int i) => MinuteScore.fromMap({
      'minute_index': i,
      'observed_ms': 60000,
      'valid_inferences': 60,
      'fatigue_inferences': 0,
      'distraction_inferences': 0,
      'blink_count': 0,
      'yawn_count': 0,
      'fatigue_events': 0,
      'distraction_events': 0,
      'behavior_episodes': 0,
      'fatigue_duration_ms': 0,
      'distraction_duration_ms': 0,
      'fatigue_penalty': 0,
      'distraction_penalty': 0,
      'blink_penalty': 0,
      'yawn_penalty': 0,
      'behavior_penalty': 0,
      'score': 100,
    });
    DetectionEvent event(int session, String type) => DetectionEvent(
      sessionId: session,
      eventType: type,
      detectedAt: t0,
      confidence: 0.9,
    );
    final data = [
      SessionDataset(
        session: record(1, true),
        events: [event(1, 'yawn'), event(1, 'yawn'), event(1, 'turning')],
        minutes: [for (var i = 0; i < 60; i++) minute(i)],
      ),
      SessionDataset(
        session: record(2, false),
        events: [event(2, 'texting_phone')],
        minutes: [for (var i = 0; i < 60; i++) minute(i)],
      ),
      SessionDataset(session: record(3, null), events: [event(3, 'yawn')]),
    ];
    final [working, notWorking] = const BehaviourAnalytics().workingComparison(
      data,
    );
    expect(working.sessions, 1);
    expect(working.fatiguePerHour, closeTo(2, 1e-9));
    expect(working.distractionPerHour, closeTo(1, 1e-9));
    expect(working.averageScore, 70);
    expect(notWorking.distractionPerHour, closeTo(1, 1e-9));
  });

  test('export adds working columns and work_periods.csv', () {
    final csv = sessionsCsv(
      [
        ExportSession(
          id: 1,
          label: 'Monitoring session',
          record: record(1, true),
        ),
      ],
      workPeriods: [
        WorkPeriod(
          startedAt: at(0),
          endedAt: at(60),
          source: WorkingSource.startMonitoring,
        ),
      ],
    );
    expect(csv['sessions.csv'], contains('working,working_source'));
    expect(csv['sessions.csv'], contains(',1,start_monitoring,'));
    expect(csv['work_periods.csv'], contains('start_monitoring'));
  });
}
