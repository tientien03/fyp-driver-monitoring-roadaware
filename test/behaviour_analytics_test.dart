import 'package:driver_monitoring/features/analytics.dart';
import 'package:driver_monitoring/features/behaviour_analytics.dart';
import 'package:driver_monitoring/features/risk_rules.dart';
import 'package:driver_monitoring/models/analytics_records.dart';
import 'package:driver_monitoring/models/detection_event.dart';
import 'package:driver_monitoring/models/session_record.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic fixtures only; no real driver data.

int _nextId = 1;

MinuteScore minute(
  int index, {
  int score = 100,
  int observedMs = 60000,
  int fatigueEvents = 0,
  int fatigueInferences = 0,
  int fatiguePenalty = 0,
  int distractionPenalty = 0,
  int behaviorPenalty = 0,
}) => MinuteScore(
  minuteIndex: index,
  observedMs: observedMs,
  validInferences: 60,
  fatigueInferences: fatigueInferences,
  distractionInferences: 0,
  blinkCount: 15,
  yawnCount: 0,
  fatigueEvents: fatigueEvents,
  distractionEvents: 0,
  behaviorEpisodes: 0,
  fatigueDurationMs: 0,
  distractionDurationMs: 0,
  fatiguePenalty: fatiguePenalty,
  distractionPenalty: distractionPenalty,
  blinkPenalty: 0,
  yawnPenalty: 0,
  behaviorPenalty: behaviorPenalty,
  score: score,
);

SessionDataset session({
  required DateTime start,
  int seconds = 600,
  int? score,
  List<MinuteScore>? minutes,
  List<(String, int, int?)> events = const [], // type, second, durationMs
  List<AlertRecord> alerts = const [],
  bool faceAnalysis = true,
}) {
  final id = _nextId++;
  return SessionDataset(
    session: SessionRecord(
      id: id,
      title: 'Monitoring session',
      startedAt: start,
      durationMinutes: seconds ~/ 60,
      durationSeconds: seconds,
      coveragePercent: 0,
      summary: '',
      riskScoreAtEnd: score,
      faceAnalysis: faceAnalysis,
    ),
    minutes: minutes ?? [for (var i = 0; i < seconds ~/ 60; i++) minute(i)],
    events: [
      for (final (type, at, ms) in events)
        DetectionEvent(
          sessionId: id,
          eventType: type,
          detectedAt: start.add(Duration(seconds: at)),
          confidence: 0.8,
          durationMs: ms,
        ),
    ],
    alerts: alerts,
  );
}

void main() {
  const analytics = BehaviourAnalytics();
  final t0 = DateTime(2026, 11, 16, 9); // a Monday morning

  group('coverage and missing data', () {
    test('coverage is observed time over monitored time', () {
      final d = session(
        start: t0,
        seconds: 120,
        minutes: [minute(0, observedMs: 30000), minute(1, observedMs: 30000)],
      );
      expect(d.coverage, 0.5);
    });

    test('sessions without minute data are unknown, not safe', () {
      final old = SessionDataset(
        session: SessionRecord(
          id: 99,
          title: 'old',
          startedAt: t0,
          durationMinutes: 30,
          durationSeconds: 1800,
          coveragePercent: 100,
          summary: '',
          riskScoreAtEnd: 100,
        ),
        events: [
          DetectionEvent(
            sessionId: 99,
            eventType: 'yawn',
            detectedAt: t0,
            confidence: 0.9,
          ),
        ],
      );
      expect(old.observedMs, isNull);
      final o = analytics.overview([old]);
      expect(o.weightedScore, isNull);
      expect(o.fatiguePerHour, isNull);
      expect(o.fatigueEvents, 1); // still counted as an event
      expect(o.coverage, isNull);
      // Its time is unobserved in the risk distribution.
      expect(analytics.riskDistribution([old]).unobservedMs, 1800000);
    });
  });

  test('historical score is weighted by observed time', () {
    final a = session(start: t0, seconds: 600, score: 100);
    final b = session(
      start: t0.add(const Duration(days: 1)),
      seconds: 1800,
      score: 40,
    );
    // (100 × 10 + 40 × 30) / 40 = 55, not the plain mean of 70.
    expect(analytics.overview([a, b]).weightedScore, closeTo(55, 1e-9));
  });

  test('event rate uses observed hours', () {
    final d = session(
      start: t0,
      seconds: 1800,
      events: [
        ('yawn', 60, 3000),
        ('yawn', 600, 3000),
        ('texting_phone', 900, 8000),
      ],
    );
    final o = analytics.overview([d]);
    expect(o.fatiguePerHour, closeTo(4, 1e-9)); // 2 in 0.5 h
    expect(o.distractionPerHour, closeTo(2, 1e-9));
    expect(o.ratePerHourOf('texting_phone'), closeTo(2, 1e-9));
  });

  group('durations', () {
    test('overlapping intervals count once', () {
      expect(unionMs([(0, 10), (5, 15), (20, 25)]), 20);
      expect(unionMs(const []), 0);
    });

    test('per-type mean, median, max and exposure', () {
      final d = session(
        start: t0,
        events: [
          ('yawn', 10, 2000),
          ('yawn', 100, 4000),
          ('yawn', 200, 9000),
          ('drowsy_eye', 11, 3000), // overlaps the first yawn
          ('turning', 300, 1000),
        ],
      );
      final s = analytics.durations([d]);
      final yawn = s.byType.firstWhere((b) => b.eventType == 'yawn');
      expect(yawn.count, 3);
      expect(yawn.meanMs, 5000);
      expect(yawn.medianMs, 4000);
      expect(yawn.maxMs, 9000);
      expect(s.longestFatigueMs, 9000);
      expect(s.longestDistractionMs, 1000);
      // Fatigue union (yawn + overlapping drowsy eyes):
      // [10,14] + [100,104] + [200,209] s = 4 + 4 + 9 = 17 s.
      expect(s.fatigueExposureMs, 17000);
      expect(s.combinedExposureMs, 18000);
    });
  });

  test('date ranges and previous equivalent period', () {
    final now = DateTime(2026, 11, 20, 12);
    final range = DateRange.preset(RangePreset.last7, now);
    expect(range.start, DateTime(2026, 11, 14));
    expect(range.end, DateTime(2026, 11, 21));
    expect(range.previous!.start, DateTime(2026, 11, 7));
    final inside = session(start: DateTime(2026, 11, 15, 8));
    final outside = session(start: DateTime(2026, 11, 10, 8));
    expect(range.filter([inside, outside]), [inside]);
    expect(range.previous!.filter([inside, outside]), [outside]);
    expect(DateRange.preset(RangePreset.all, now).previous, isNull);
  });

  test('risk distribution and longest high-risk run', () {
    final d = session(
      start: t0,
      seconds: 360,
      minutes: [
        minute(0, score: 90),
        minute(1, score: 30),
        minute(2, score: 20),
        minute(3, score: 50),
        minute(4, score: 10),
        minute(5, score: 90, observedMs: 1000), // too little: unobserved
      ],
    );
    final r = analytics.riskDistribution([d]);
    expect(r.lowMs, 60000);
    expect(r.mediumMs, 60000);
    expect(r.highMs, 180000);
    expect(r.unobservedMs, 60000);
    expect(r.longestHighMinutes, 2);
  });

  group('statistics', () {
    test('quantiles', () {
      expect(median([1, 2, 3, 4]), 2.5);
      expect(quantile([1, 2, 3, 4, 5], 0.25), 2);
      expect(median(const []), isNull);
    });
  });

  test('risk contribution shares the clamped loss', () {
    final d = session(
      start: t0,
      seconds: 120,
      minutes: [
        minute(0, score: 70, fatiguePenalty: 15, distractionPenalty: 15),
        // 150 points of penalty but the minute can only lose 100.
        minute(1, score: 0, fatiguePenalty: 35, behaviorPenalty: 115),
      ],
    );
    final c = analytics.riskContribution([d]);
    expect(c.clampedMinutes, 1);
    // Minute 0: 15 + 15. Minute 1: 35 and 115 scaled by 100/150.
    expect(c.fatigue, closeTo((15 + 35 * 100 / 150) / 2, 1e-9));
    expect(c.behaviour, closeTo((115 * 100 / 150) / 2, 1e-9));
    expect(c.total, closeTo((30 + 100) / 2, 1e-9));
  });

  group('personal baseline and anomalies', () {
    List<SessionDataset> history(int n) => [
      for (var i = 0; i < n; i++)
        session(
          start: t0.add(Duration(days: i)),
          seconds: 1800,
          score: 80 + i,
          events: [('yawn', 100, 2000)],
        ),
    ];

    test('the current session is excluded and compared with IQR', () {
      final past = history(6);
      final current = session(
        start: t0.add(const Duration(days: 10)),
        seconds: 1800,
        score: 30,
        events: [for (var i = 0; i < 10; i++) ('yawn', 60 + i * 120, 2000)],
      );
      final all = [...past, current];
      final b = analytics.baseline(current, all);
      final score = b.firstWhere((c) => c.metric == 'Safety score');
      expect(score.sessions, 6);
      expect(score.status, BaselineStatus.unusual);
      expect(score.statusLabel, 'Unusually low');
      final fatigue = b.firstWhere((c) => c.metric == 'Fatigue events / h');
      expect(fatigue.status, BaselineStatus.worse); // zero spread, higher
      expect(analytics.anomalies(current, all), isNotEmpty);
    });

    test('too few earlier sessions is insufficient', () {
      final past = history(3);
      final current = session(
        start: t0.add(const Duration(days: 9)),
        score: 80,
      );
      final b = analytics.baseline(current, [...past, current]);
      expect(b.every((c) => c.status == BaselineStatus.insufficient), true);
    });

    test('model-only sessions are not compared with face-analysis ones', () {
      final past = [
        for (var i = 0; i < 6; i++)
          session(
            start: t0.add(Duration(days: i)),
            seconds: 1800,
            score: 90,
            faceAnalysis: false,
          ),
      ];
      final current = session(
        start: t0.add(const Duration(days: 10)),
        seconds: 1800,
        score: 30,
      );
      final b = analytics.baseline(current, [...past, current]);
      expect(b.every((c) => c.status == BaselineStatus.insufficient), true);
    });
  });

  test('warning response: delivered only, recovery and before/after', () {
    final start = t0;
    final d = session(
      start: start,
      seconds: 1200,
      events: [
        ('yawn', 150, 5000), // inside the 5 min before the warning
        ('yawn', 400, 20000), // warned at 401 s, ends at 420 s
        ('yawn', 500, 3000), // recurrence within 5 min of 420 s
      ],
      alerts: [
        AlertRecord(
          sessionId: 0,
          alertedAt: start.add(const Duration(seconds: 401)),
          category: 'fatigue',
          eventType: 'yawn',
          urgent: true,
          soundPlayed: true,
          vibrationPlayed: false,
        ),
        AlertRecord(
          sessionId: 0,
          alertedAt: start.add(const Duration(seconds: 700)),
          category: 'fatigue',
          eventType: 'yawn',
          urgent: true,
          soundPlayed: false,
          vibrationPlayed: false,
        ),
      ],
    );
    final w = analytics.warningResponse([d]);
    expect(w.delivered, 1);
    expect(w.notDelivered, 1);
    expect(w.recoveries, 1);
    expect(w.medianRecoveryMs, 19000);
    expect(w.persisted, 1);
    expect(w.recurred, 1);
    expect(w.compared, 1);
    expect(w.beforePerHour, closeTo(12, 1e-9)); // 1 event in 5 observed min
    expect(w.afterPerHour, closeTo(12, 1e-9));
  });

  group('recommendations', () {
    test('5 fatigue episodes in the last 15 min give rest advice first', () {
      // 20-minute session; the last 15 minutes start at second 300.
      final d = session(
        start: t0,
        seconds: 1200,
        score: 50,
        events: [
          ('yawn', 100, 1000), // before the window: not counted
          for (var s = 400; s <= 1000; s += 150) ('drowsy_eye', s, 1500),
        ],
      );
      final insights = analytics.sessionInsights(d, [d]);
      expect(insights.first.title, 'Pull over safely and rest');
      expect(
        insights.first.evidence,
        contains('5 fatigue episodes recorded in the last 15 minutes'),
      );
    });

    test('4 recent fatigue episodes are not enough for rest advice', () {
      final d = session(
        start: t0,
        seconds: 1200,
        events: [for (var s = 400; s <= 850; s += 150) ('yawn', s, 1000)],
      );
      expect(
        analytics.sessionInsights(d, [d]).where((i) => i.kind == 'rest'),
        isEmpty,
      );
    });

    test('120 minutes of monitoring gives a break reminder', () {
      final d = session(start: t0, seconds: 7200);
      final rest = analytics.sessionInsights(d, [d]).first;
      expect(rest.title, 'Take a proper break');
    });

    test('a behaviour tip needs a supported rate', () {
      final d = session(
        start: t0,
        seconds: 1800,
        events: [('texting_phone', 60, 6000), ('texting_phone', 900, 6000)],
      );
      final insights = analytics.insights([d]);
      final phone = insights.firstWhere((i) => i.kind == 'behaviour');
      expect(phone.evidence, contains('4.0 per observed hour'));
      expect(analytics.insights(const []), isEmpty);
    });

    test('rule-based tips put verified findings first', () {
      final tips = ruleBasedRecommendations(
        const RecommendationRequest(
          durationSeconds: 1200,
          safetyScore: 50,
          fatigueCount: 4,
          distractionCount: 0,
          eventsByType: {'yawn': 4},
          fatigueFirstHalf: 0,
          fatigueSecondHalf: 4,
          findings: [
            (
              title: 'Pull over safely and rest',
              detail: 'Stop in a safe place.',
              evidence: '4 fatigue episodes in the last 15 observed minutes.',
            ),
          ],
        ),
      );
      expect(tips.first.title, 'Pull over safely and rest');
      expect(tips.first.detail, contains('4 fatigue episodes'));
      final prompt = OnDeviceRecommendationService.describe(
        const RecommendationRequest(
          durationSeconds: 60,
          safetyScore: 90,
          fatigueCount: 0,
          distractionCount: 0,
          eventsByType: {},
          fatigueFirstHalf: 0,
          fatigueSecondHalf: 0,
          findings: [(title: 'T', detail: 'D', evidence: 'E 1.0')],
        ),
      );
      expect(prompt, contains('Verified findings'));
      expect(prompt, contains('E 1.0'));
    });
  });
}
