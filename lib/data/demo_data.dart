// Demo data set 2 (20 Nov 2026) for the Demo version and the FYP report.
//
// Synthetic only: no camera frames, faces or real drives. Every session is
// simulated second by second and pushed through the app's own code:
// SessionScoreAccumulator (score + minutes) and AlertPolicy (which warnings
// fire, 5 s cooldown, fatigue first).
// Sessions are titled [demoSessionTitle] so they can be removed without
// touching real sessions. [demoDataCsv] exports the same data as CSV.
// 24 Nov 2026: sessions also carry a working status (ride-hailing work or
// not), passenger-context segments (none / visible passengers / unknown,
// with short stretches where the driver is not identified) and each event's
// passenger context, so the Patterns cards have data.

import 'dart:math' as math;

import '../features/alerts.dart';
import '../features/detection.dart';
import '../features/driver_tracking.dart';
import '../features/working_status.dart';
import '../features/risk_rules.dart';
import '../models/analytics_records.dart';
import '../models/detection_event.dart';
import '../models/session_record.dart';
import 'csv_export.dart';
import 'session_database.dart';

// ── 1. Profiles & plan ───────────────────────────────────────────────────────
const demoSessionTitle = 'Demo session';

/// A complete demo session, ready to be written to the database. Session ids
/// inside [events] and [alerts] are filled in on insert.
class DemoSession {
  const DemoSession({
    required this.label,
    required this.profile,
    required this.record,
    required this.events,
    required this.alerts,
    required this.score,
    required this.performance,
    this.contexts = const [],
  });

  final String label;
  final String profile;
  final SessionRecord record;
  final List<DetectionEvent> events;
  final List<AlertRecord> alerts;

  /// Passenger / driver-tracking segments (session id filled on insert).
  final List<ContextSegment> contexts;
  final SessionRiskScore score;
  final InferencePerformanceSummary performance;
}

/// Driving profile: background share of drowsy / distracted frames, how
/// much fatigue grows per hour of monitoring, episode rates per hour and the
/// share of seconds lost to poor lighting.
class _Profile {
  const _Profile({
    required this.label,
    required this.fatigueShare,
    required this.fatigueGrowth,
    required this.distractionShare,
    required this.rates,
    this.lightingLoss = 0.02,
  });

  final String label;
  final double fatigueShare, fatigueGrowth, distractionShare, lightingLoss;
  final Map<String, double> rates;
}

const _profiles = {
  'alert': _Profile(
    label: 'Alert driver',
    fatigueShare: 0.01,
    fatigueGrowth: 0.01,
    distractionShare: 0.02,
    rates: {'yawn': 1, 'turning': 2, 'eating_drinking': 0.5},
  ),
  'commute': _Profile(
    label: 'Daily commute',
    fatigueShare: 0.03,
    fatigueGrowth: 0.04,
    distractionShare: 0.06,
    rates: {
      'yawn': 3,
      'drowsy_eye': 1,
      'turning': 4,
      'texting_phone': 1,
      'talking_phone': 1,
    },
  ),
  'distracted': _Profile(
    label: 'Busy, distracted drive',
    fatigueShare: 0.03,
    fatigueGrowth: 0.03,
    distractionShare: 0.38,
    rates: {
      'texting_phone': 12,
      'talking_phone': 3,
      'turning': 10,
      'eating_drinking': 2,
      'hair_and_makeup': 2,
      'yawn': 2,
    },
  ),
  'tired': _Profile(
    label: 'Tired evening drive',
    fatigueShare: 0.2,
    fatigueGrowth: 0.2,
    distractionShare: 0.05,
    rates: {'yawn': 12, 'drowsy_eye': 6, 'nodding': 3, 'turning': 2},
  ),
  'night': _Profile(
    label: 'Late-night drive',
    fatigueShare: 0.3,
    fatigueGrowth: 0.35,
    distractionShare: 0.22,
    rates: {
      'yawn': 16,
      'drowsy_eye': 10,
      'nodding': 6,
      'turning': 3,
      'texting_phone': 1,
    },
    lightingLoss: 0.08,
  ),
  'drowsy': _Profile(
    label: 'Very drowsy night drive',
    fatigueShare: 0.5,
    fatigueGrowth: 0.2,
    distractionShare: 0.4,
    rates: {
      'yawn': 20,
      'drowsy_eye': 14,
      'nodding': 8,
      'texting_phone': 6,
      'turning': 8,
    },
    lightingLoss: 0.06,
  ),
  'long': _Profile(
    label: 'Long trip (fatigue builds up)',
    fatigueShare: 0.02,
    fatigueGrowth: 0.12,
    distractionShare: 0.05,
    rates: {
      'yawn': 4,
      'drowsy_eye': 1.5,
      'nodding': 0.5,
      'turning': 3,
      'eating_drinking': 1,
      'talking_phone': 1,
    },
  ),
};

/// (days ago, hour, minutes, profile). Spread over four weeks, all times of
/// day and weekdays, so the heatmap and periods have data.
const List<(int, int, int, String)> _plan = [
  (27, 8, 22, 'commute'),
  (27, 18, 25, 'commute'),
  (25, 9, 15, 'alert'),
  (24, 13, 120, 'long'),
  (23, 8, 20, 'commute'),
  (22, 17, 18, 'distracted'),
  (20, 23, 45, 'night'),
  (19, 8, 24, 'commute'),
  (18, 12, 10, 'alert'),
  (17, 14, 150, 'long'),
  (15, 8, 21, 'commute'),
  (15, 18, 16, 'distracted'),
  (13, 21, 35, 'tired'),
  (12, 10, 12, 'alert'),
  (11, 9, 95, 'long'),
  (10, 8, 23, 'commute'),
  (8, 22, 60, 'night'),
  (7, 12, 14, 'distracted'),
  (6, 8, 22, 'commute'),
  (5, 20, 40, 'tired'),
  (4, 15, 18, 'alert'),
  (3, 10, 130, 'long'),
  (2, 23, 50, 'drowsy'),
  (1, 8, 20, 'commute'),
  (1, 17, 15, 'distracted'),
];

const Map<String, ({int min, int max})> _durations = {
  'yawn': (min: 3, max: 6),
  'drowsy_eye': (min: 2, max: 5),
  'nodding': (min: 2, max: 3),
  'turning': (min: 2, max: 4),
  'texting_phone': (min: 6, max: 15),
  'talking_phone': (min: 30, max: 90),
  'eating_drinking': (min: 10, max: 25),
  'hair_and_makeup': (min: 8, max: 15),
};

/// Latency profile of each bundled model (ms), loosely based on device runs.
const Map<String, ({double mean, double encode})> _latency = {
  'yolo26n_w8a32_416': (mean: 38, encode: 6),
  'yolo26n_w8a32_512': (mean: 52, encode: 7),
  'yolo26n_w8a32_640': (mean: 78, encode: 9),
  'yolo26n_int8_512': (mean: 41, encode: 7),
  'yolo26n_fp32_640': (mean: 112, encode: 9),
};

typedef _Episode = ({String type, int at, int seconds});

// ── 2. Simulate sessions ─────────────────────────────────────────────────────
/// Builds the demo sessions, oldest first. [seed] makes the output
/// repeatable; [now] fixes the dates (defaults to the current time).
List<DemoSession> buildDemoSessions({DateTime? now, int seed = 2026}) {
  final random = math.Random(seed);
  final today = now ?? DateTime.now();
  final modelIds = _latency.keys.toList();
  final sessions = <DemoSession>[];

  for (var i = 0; i < _plan.length; i++) {
    final (daysAgo, hour, minutes, profileKey) = _plan[i];
    final p = _profiles[profileKey]!;
    final day = DateTime(today.year, today.month, today.day - daysAgo);
    var startedAt = day.add(Duration(hours: hour, minutes: random.nextInt(40)));
    // Never in the future (matters for "1 day ago" late sessions).
    if (startedAt.add(Duration(minutes: minutes)).isAfter(today)) {
      startedAt = today.subtract(Duration(minutes: minutes + 30));
    }
    final total = minutes * 60 + random.nextInt(50);
    // Commutes are personal driving; most other drives are ride-hailing work.
    final working = profileKey != 'commute' && random.nextDouble() < 0.8;
    final source =
        !working
            ? null
            : const [
              WorkingSource.startMonitoring,
              WorkingSource.appOpen,
              WorkingSource.manual,
            ][i % 3];
    final passengers = _passengerPlan(total, working, random);
    // Short stretches where the driver is not identified (unavailable).
    final unavailable = <(int, int)>[
      for (var k = 0; k < total ~/ 900; k++)
        if (random.nextDouble() < 0.5)
          () {
            final from = random.nextInt(math.max(1, total - 60));
            return (from, from + 5 + random.nextInt(25));
          }(),
    ];
    bool driverMissing(int s) => unavailable.any((u) => s >= u.$1 && s < u.$2);
    final episodes =
        _episodes(p, total, random).where((e) => !driverMissing(e.at)).toList();

    final scorer = SessionScoreAccumulator(startedAt: startedAt);
    // Poor-lighting stretch for some sessions (detection paused).
    final darkFrom =
        random.nextDouble() < p.lightingLoss * 4
            ? random.nextInt(math.max(1, total - 240))
            : -1;
    bool dark(int s) => darkFrom >= 0 && s >= darkFrom && s < darkFrom + 180;
    for (var s = 0; s < total; s++) {
      if (dark(s) || driverMissing(s)) continue;
      if (random.nextDouble() < p.lightingLoss) continue;
      final at = startedAt.add(Duration(seconds: s));
      final hours = s / 3600;
      bool inEpisode(DetectionEventCategory c) => episodes.any(
        (e) =>
            s >= e.at &&
            s < e.at + e.seconds &&
            tryCategoryForEventType(e.type) == c,
      );
      final fatigueP = math.min(0.6, p.fatigueShare + p.fatigueGrowth * hours);
      final fatigue =
          inEpisode(DetectionEventCategory.fatigue) ||
          random.nextDouble() < fatigueP;
      final distraction =
          inEpisode(DetectionEventCategory.distraction) ||
          random.nextDouble() < p.distractionShare;
      scorer.addInference(at, fatigue: fatigue, distraction: distraction);
      // About 15 blinks a minute, fewer while drowsy.
      if (!fatigue && random.nextDouble() < 0.25) scorer.addBlink(at);
    }

    final events = <DetectionEvent>[];
    final alerts = <AlertRecord>[];
    final policy = AlertPolicy();
    for (final e in episodes) {
      final at = startedAt.add(Duration(seconds: e.at));
      final durationMs = e.seconds * 1000 + random.nextInt(900);
      scorer
        ..addEpisode(e.type, at)
        ..addEpisodeDuration(e.type, at, durationMs);
      events.add(
        DetectionEvent(
          sessionId: 0,
          eventType: e.type,
          detectedAt: at,
          confidence: 0.6 + random.nextDouble() * 0.35,
          durationMs: durationMs,
          passengerContext:
              _passengerCountAt(passengers, e.at) == null
                  ? PassengerStatus.unknown.wireName
                  : PassengerStatus.fromCount(
                    _passengerCountAt(passengers, e.at),
                  ).wireName,
        ),
      );
      final category = tryCategoryForEventType(e.type)!;
      if (policy.shouldAlert(at, category)) {
        if (category == DetectionEventCategory.fatigue) {
          scorer.addDrowsyWarning(at);
        }
        // ~5% of warnings could not play (volume muted, vibration off).
        final failed = random.nextDouble() < 0.05;
        alerts.add(
          AlertRecord(
            sessionId: 0,
            alertedAt: at,
            category: category.name,
            eventType: e.type,
            urgent: AlertPolicy.isUrgent(category),
            soundPlayed: !failed,
            vibrationPlayed: !failed && random.nextDouble() < 0.9,
          ),
        );
      }
    }

    final score = scorer.result()!;
    final fatigueCount =
        events
            .where(
              (e) =>
                  tryCategoryForEventType(e.eventType) ==
                  DetectionEventCategory.fatigue,
            )
            .length;
    final coverage = (score.observedMs / (total * 1000) * 100).round().clamp(
      0,
      100,
    );
    final record = SessionRecord(
      title: demoSessionTitle,
      startedAt: startedAt,
      durationMinutes: total ~/ 60,
      durationSeconds: total,
      coveragePercent: coverage,
      summary:
          'Demo data (${p.label}): $fatigueCount fatigue and '
          '${events.length - fatigueCount} distraction episodes.',
      riskLevelAtEnd: SessionRiskScoreMapping.levelForSafetyScore(score.score),
      riskScoreAtEnd: score.score,
      working: working,
      workingSource: source?.wireName,
    );

    // Context segments: a new one whenever passengers, driver tracking or
    // validity change (same rule as a live session).
    final timeline = ContextTimeline(sessionId: 0);
    final contexts = <ContextSegment>[];
    for (var s = 0; s <= total; s++) {
      final missing = s < total && driverMissing(s);
      final count = missing ? null : _passengerCountAt(passengers, s);
      final change = timeline.update(
        MonitoringContext(
          passengerStatus: PassengerStatus.fromCount(count),
          visiblePassengers: count,
          driverTracked: !missing,
          calibration: 'locked',
          valid: !missing && !dark(s),
        ),
        startedAt.add(Duration(seconds: s)),
      );
      if (change.closed case final c?) contexts.add(c);
    }
    if (timeline.close(startedAt.add(Duration(seconds: total))) case final c?) {
      contexts.add(c);
    }

    final modelId = modelIds[i % modelIds.length];
    final lat = _latency[modelId]!;
    final mean = lat.mean * (0.9 + random.nextDouble() * 0.2);
    sessions.add(
      DemoSession(
        label: p.label,
        profile: profileKey,
        record: record,
        events: events..sort((a, b) => a.detectedAt.compareTo(b.detectedAt)),
        alerts: alerts,
        contexts: contexts,
        score: score,
        performance: InferencePerformanceSummary(
          modelId: modelId,
          inferenceCount: score.validInferences,
          meanMs: mean,
          p50Ms: mean * 0.96,
          p95Ms: mean * 1.45,
          minMs: mean * 0.7,
          maxMs: mean * 2.1,
          meanEncodeMs: lat.encode,
        ),
      ),
    );
  }
  return sessions;
}

/// Visible passengers over the session as (from second, count). Working
/// drives alternate trips with 1–2 passengers and empty stretches between
/// pick-ups; personal drives mostly have nobody visible.
List<(int, int)> _passengerPlan(int total, bool working, math.Random random) {
  final plan = <(int, int)>[];
  var s = 0;
  var withPassenger = working && random.nextBool();
  while (s < total) {
    final count =
        withPassenger
            ? (random.nextDouble() < 0.75 ? 1 : 2)
            : (!working && random.nextDouble() < 0.15 ? 1 : 0);
    plan.add((s, count));
    s += (withPassenger ? 8 : 4) * 60 + random.nextInt(10 * 60);
    if (working) withPassenger = !withPassenger;
  }
  return plan;
}

int? _passengerCountAt(List<(int, int)> plan, int second) {
  int? count;
  for (final (from, c) in plan) {
    if (from > second) break;
    count = c;
  }
  return count;
}

/// Episodes drawn per second at each type's rate. Fatigue types become more
/// frequent the longer the session runs. Same-type episodes never overlap.
List<_Episode> _episodes(_Profile p, int total, math.Random random) {
  final out = <_Episode>[];
  final busyUntil = <String, int>{};
  for (var s = 20; s < total - 20; s++) {
    final hours = s / 3600;
    for (final MapEntry(key: type, value: perHour) in p.rates.entries) {
      if (s < (busyUntil[type] ?? 0)) continue;
      final fatigueType =
          tryCategoryForEventType(type) == DetectionEventCategory.fatigue;
      final rate =
          perHour * (fatigueType ? 1 + 3 * p.fatigueGrowth * hours * 4 : 1);
      if (random.nextDouble() < rate / 3600) {
        final range = _durations[type]!;
        final seconds = range.min + random.nextInt(range.max - range.min + 1);
        out.add((type: type, at: s, seconds: seconds));
        busyUntil[type] = s + seconds + 10;
      }
    }
  }
  return out..sort((a, b) => a.at.compareTo(b.at));
}

// ── 3. Save to / remove from the database ────────────────────────────────────
/// Writes the demo sessions. Existing demo sessions are replaced first;
/// real sessions are left alone. Returns the number of sessions written.
Future<int> seedDemoData(SessionDatabase db, {DateTime? now}) async {
  await removeDemoData(db);
  final sessions = buildDemoSessions(now: now);
  for (final demo in sessions) {
    final id = await db.insertSession(demo.record);
    for (final e in demo.events) {
      await db.insertDetectionEvent(
        DetectionEvent(
          sessionId: id,
          eventType: e.eventType,
          detectedAt: e.detectedAt,
          confidence: e.confidence,
          durationMs: e.durationMs,
          passengerContext: e.passengerContext,
        ),
      );
    }
    for (final c in demo.contexts) {
      await db.insertContextSegment(
        ContextSegment(
          sessionId: id,
          startedAt: c.startedAt,
          endedAt: c.endedAt,
          context: c.context,
        ),
      );
    }
    for (final a in demo.alerts) {
      await db.insertAlert(
        AlertRecord(
          sessionId: id,
          alertedAt: a.alertedAt,
          category: a.category,
          eventType: a.eventType,
          urgent: a.urgent,
          soundPlayed: a.soundPlayed,
          vibrationPlayed: a.vibrationPlayed,
        ),
      );
    }
    await db.saveScoreBreakdown(id, demo.score);
    await db.saveModelPerformance(id, demo.performance);
  }
  return sessions.length;
}

/// Deletes demo sessions only. Their events, minutes, warnings and model
/// statistics go with them (ON DELETE CASCADE).
Future<int> removeDemoData(SessionDatabase db) async {
  var removed = 0;
  for (final session in await db.getSessions()) {
    if (session.title == demoSessionTitle && session.id != null) {
      removed += await db.deleteSession(session.id!);
    }
  }
  return removed;
}

// ── 4. CSV export (same columns as the SQLite tables; session_id = 1..n) ─────
/// One CSV per table, keyed by file name.
Map<String, String> demoDataCsv(List<DemoSession> sessions) => sessionsCsv([
  for (final (i, s) in sessions.indexed)
    ExportSession(
      id: i + 1,
      label: s.profile,
      record: s.record,
      events: s.events,
      alerts: s.alerts,
      contexts: s.contexts,
      score: s.score,
      performance: s.performance,
    ),
], labelColumn: 'profile');
