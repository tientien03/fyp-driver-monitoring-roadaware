import 'dart:math' as math;

import '../models/analytics_records.dart';
import '../models/detection_event.dart';
import '../models/session_record.dart';
import 'alerts.dart' show WarningEscalation;
import 'detection.dart';
import 'driver_tracking.dart';
import 'risk_rules.dart';

// PART 1: Inputs & settings
class AnalyticsConfig {
  const AnalyticsConfig({
    this.minimumMinuteObservedMs = 30000,
    this.minimumRateObservedMs = 10 * 60000,
    this.minimumPeriodObservedMs = 30 * 60000,
    this.minimumBaselineSessions = 5,
    this.lowCoverage = 0.5,
    this.warningWindow = const Duration(minutes: 5),
    this.notableChange = 0.25,
  });
  final int minimumMinuteObservedMs;
  final int minimumRateObservedMs;
  final int minimumPeriodObservedMs;
  final int minimumBaselineSessions;
  final double lowCoverage;
  final Duration warningWindow;
  final double notableChange;
}

/// Everything stored for one session (one row of each table).
class SessionDataset {
  const SessionDataset({
    required this.session,
    this.events = const [],
    this.minutes = const [],
    this.alerts = const [],
    this.contexts = const [],
  });

  final SessionRecord session;
  final List<DetectionEvent> events;
  final List<MinuteScore> minutes;
  final List<AlertRecord> alerts;

  /// Passenger / driver-tracking context over time (v20); empty for older
  /// sessions and model-only sessions.
  final List<ContextSegment> contexts;

  int get monitoredMs => session.elapsedSeconds * 1000;

  /// False for sessions saved before per-minute data existed.
  bool get hasMinuteData => minutes.isNotEmpty;

  /// Valid observed time; null when unknown.
  int? get observedMs =>
      hasMinuteData ? minutes.fold<int>(0, (s, m) => s + m.observedMs) : null;

  /// observed / monitored, 0–1; null when unknown or not monitored.
  double? get coverage {
    final observed = observedMs;
    if (observed == null || monitoredMs <= 0) return null;
    return math.min(1, observed / monitoredMs);
  }

  DateTime minuteStart(int index) =>
      session.startedAt.add(Duration(minutes: index));

  int observedMsBetween(DateTime from, DateTime to) {
    var total = 0.0;
    for (final m in minutes) {
      final start = minuteStart(m.minuteIndex);
      final end = start.add(const Duration(minutes: 1));
      final a = start.isAfter(from) ? start : from;
      final b = end.isBefore(to) ? end : to;
      final overlap = b.difference(a).inMilliseconds;
      if (overlap > 0) total += m.observedMs * overlap / 60000;
    }
    return total.round();
  }
}

/// Entry point. The calculations live in the extensions of PARTS 4–7.
class BehaviourAnalytics {
  const BehaviourAnalytics({this.config = const AnalyticsConfig()});

  final AnalyticsConfig config;

  /// True when a minute has enough valid observation to be scored.
  bool _valid(MinuteScore m) => m.observedMs >= config.minimumMinuteObservedMs;
}

// PART 2: Date ranges (Today / 7 days / 30 days / All / Custom)
enum RangePreset {
  today('Today'),
  last7('7 days'),
  last30('30 days'),
  all('All time'),
  custom('Custom');

  const RangePreset(this.label);
  final String label;
}

class DateRange {
  const DateRange(this.start, this.end);

  /// Inclusive start, exclusive end; null means unbounded.
  final DateTime? start, end;

  static DateRange preset(RangePreset preset, DateTime now) {
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    return switch (preset) {
      RangePreset.today => DateRange(day(0), day(1)),
      RangePreset.last7 => DateRange(day(-6), day(1)),
      RangePreset.last30 => DateRange(day(-29), day(1)),
      RangePreset.all || RangePreset.custom => const DateRange(null, null),
    };
  }

  bool contains(DateTime t) =>
      (start == null || !t.isBefore(start!)) &&
      (end == null || t.isBefore(end!));

  /// The period of the same length just before; null when unbounded.
  DateRange? get previous {
    if (start == null || end == null) return null;
    return DateRange(start!.subtract(end!.difference(start!)), start);
  }

  List<SessionDataset> filter(List<SessionDataset> all) =>
      all.where((d) => contains(d.session.startedAt)).toList();
}

/// Relative change (0.25 = +25%); null without a usable previous value.
double? percentChange(double? current, double? previous) {
  if (current == null || previous == null || previous == 0) return null;
  return (current - previous) / previous;
}

// PART 3: Maths helpers
double? _mean(Iterable<num> values) {
  if (values.isEmpty) return null;
  return values.fold<double>(0, (s, v) => s + v) / values.length;
}

double? median(List<num> values) => quantile(values, 0.5);

/// Linear-interpolated quantile; null for an empty list.
double? quantile(List<num> values, double q) {
  if (values.isEmpty) return null;
  final s = values.map((v) => v.toDouble()).toList()..sort();
  final pos = (s.length - 1) * q;
  final lo = pos.floor(), hi = pos.ceil();
  return s[lo] + (s[hi] - s[lo]) * (pos - lo);
}

/// Total length of the union of [start, end) intervals (overlaps once).
int unionMs(List<(int, int)> intervals) {
  final sorted =
      intervals.where((i) => i.$2 > i.$1).toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
  var total = 0;
  int? s, e;
  for (final (a, b) in sorted) {
    if (s == null || a > e!) {
      if (s != null) total += e! - s;
      s = a;
      e = b;
    } else if (b > e) {
      e = b;
    }
  }
  if (s != null) total += e! - s;
  return total;
}

/// Events per observed hour; null below [minimumMs] of observation.
double? perHour(int count, int observedMs, int minimumMs) =>
    observedMs < minimumMs || observedMs <= 0
        ? null
        : count / (observedMs / 3600000);

DetectionEventCategory? _category(String type) => tryCategoryForEventType(type);

bool _isFatigue(String type) =>
    _category(type) == DetectionEventCategory.fatigue;

/// Driver-friendly name of an event type.
String behaviourLabel(String type) => switch (type) {
  'drowsy_eye' => 'Drowsy eyes',
  'yawn' => 'Yawning',
  'nodding' => 'Nodding',
  'turning' => 'Looking away',
  'texting_phone' => 'Texting',
  'talking_phone' => 'Phone call',
  'eating_drinking' => 'Eating or drinking',
  'hair_and_makeup' => 'Grooming',
  _ => type.replaceAll('_', ' '),
};

// PART 4: OVERVIEW tab
// Safety Score card ......... overview(), coverage(), fatiguePerHour(), distractionPerHour()
// Behaviours card ........... durations(),
// Time at each risk level ... riskDistribution()  → RiskDistribution
// Totals and rates for a set of sessions.
class OverviewStats {
  const OverviewStats({
    required this.sessions,
    required this.sessionsWithMinuteData,
    required this.monitoredMs,
    required this.observedMs,
    required this.observedSessionsMonitoredMs,
    required this.weightedScore,
    required this.fatigueEvents,
    required this.distractionEvents,
    required this.ratedFatigueEvents,
    required this.ratedDistractionEvents,
    required this.eventsByType,
    required this.minimumRateObservedMs,
  });

  final int sessions, sessionsWithMinuteData;
  // All monitored time, and valid observed time (minute-data sessions).
  final int monitoredMs, observedMs;
  // Monitored time of sessions with valid minute data (used for coverage and rates).
  final int observedSessionsMonitoredMs;
  // Time-weighted average of the session scores, null when no observed minutes.
  final double? weightedScore;
  // All events, including sessions without minute data (not used for rates).
  final int fatigueEvents, distractionEvents;
  // Events in sessions with minute data (used for rates).
  final int ratedFatigueEvents, ratedDistractionEvents;
  final Map<String, int> eventsByType;
  final int minimumRateObservedMs;
  int get totalEvents => fatigueEvents + distractionEvents;

  double? get coverage =>
      observedSessionsMonitoredMs <= 0
          ? null
          : math.min(1, observedMs / observedSessionsMonitoredMs);

  double? get fatiguePerHour =>
      perHour(ratedFatigueEvents, observedMs, minimumRateObservedMs);
  double? get distractionPerHour =>
      perHour(ratedDistractionEvents, observedMs, minimumRateObservedMs);
  double? ratePerHourOf(String type) =>
      perHour(eventsByType[type] ?? 0, observedMs, minimumRateObservedMs);
}

/// Duration statistics of one behaviour type.
class BehaviourDurationStat {
  const BehaviourDurationStat({
    required this.eventType,
    required this.count,
    required this.totalMs,
    required this.meanMs,
    required this.medianMs,
    required this.maxMs,
  });

  final String eventType;

  /// Events with a recorded duration.
  final int count;
  final int totalMs, maxMs;
  final double meanMs, medianMs;
}

class DurationSummary {
  const DurationSummary({
    required this.byType,
    required this.longestFatigueMs,
    required this.longestDistractionMs,
    required this.fatigueExposureMs,
    required this.distractionExposureMs,
    required this.combinedExposureMs,
    required this.observedMs,
  });

  /// Largest total first.
  final List<BehaviourDurationStat> byType;
  final int? longestFatigueMs, longestDistractionMs;

  /// Union of episode intervals, so overlaps are counted once.
  final int fatigueExposureMs, distractionExposureMs, combinedExposureMs;
  final int observedMs;

  double? share(int exposureMs) =>
      observedMs <= 0 ? null : math.min(1, exposureMs / observedMs);
}

enum RiskBand { low, medium, high }

/// Same 70 / 40 cut-offs as the session score.
RiskBand riskBandFor(int score) =>
    score >= SessionRiskScoreMapping.lowRiskMinimum
        ? RiskBand.low
        : score >= SessionRiskScoreMapping.mediumRiskMinimum
        ? RiskBand.medium
        : RiskBand.high;

class RiskDistribution {
  const RiskDistribution({
    required this.lowMs,
    required this.mediumMs,
    required this.highMs,
    required this.unobservedMs,
    required this.longestHighMinutes,
  });

  final int lowMs, mediumMs, highMs, unobservedMs;

  /// Longest run of consecutive high-risk minutes in one session.
  final int longestHighMinutes;

  int get totalMs => lowMs + mediumMs + highMs + unobservedMs;
}

extension OverviewAnalytics on BehaviourAnalytics {
  /// Safety Score card: time-weighted score, rates per observed hour,
  /// coverage and event totals.
  OverviewStats overview(List<SessionDataset> data) {
    var monitored = 0, observed = 0, observedMonitored = 0, withMinutes = 0;
    var fatigue = 0, distraction = 0, ratedF = 0, ratedD = 0;
    var scoreWeight = 0.0, scoreMs = 0;
    final byType = <String, int>{};
    for (final d in data) {
      monitored += d.monitoredMs;
      final obs = d.observedMs;
      for (final e in d.events) {
        if (_category(e.eventType) == null) continue;
        final isFatigue = _isFatigue(e.eventType);
        isFatigue ? fatigue++ : distraction++;
        if (obs == null) continue; // unknown observation: not in rates
        isFatigue ? ratedF++ : ratedD++;
        byType.update(e.eventType, (n) => n + 1, ifAbsent: () => 1);
      }
      if (obs == null) continue;
      withMinutes++;
      observed += obs;
      observedMonitored += d.monitoredMs;
      final score = d.session.riskScoreAtEnd;
      if (score != null && obs > 0) {
        scoreWeight += score * obs;
        scoreMs += obs;
      }
    }
    return OverviewStats(
      sessions: data.length,
      sessionsWithMinuteData: withMinutes,
      monitoredMs: monitored,
      observedMs: observed,
      observedSessionsMonitoredMs: observedMonitored,
      weightedScore: scoreMs == 0 ? null : scoreWeight / scoreMs,
      fatigueEvents: fatigue,
      distractionEvents: distraction,
      ratedFatigueEvents: ratedF,
      ratedDistractionEvents: ratedD,
      eventsByType: byType,
      minimumRateObservedMs: config.minimumRateObservedMs,
    );
  }

  /// Behaviours card (Duration): total / mean / median / max per type and
  /// exposure time with overlapping episodes counted once.
  DurationSummary durations(List<SessionDataset> data) {
    final byType = <String, List<int>>{};
    int? longestF, longestD;
    var fExposure = 0, dExposure = 0, combined = 0, observed = 0;
    for (final d in data) {
      observed += d.observedMs ?? 0;
      final f = <(int, int)>[], dis = <(int, int)>[];
      final t0 = d.session.startedAt.millisecondsSinceEpoch;
      for (final e in d.events) {
        final ms = e.durationMs;
        if (ms == null || _category(e.eventType) == null) continue;
        byType.putIfAbsent(e.eventType, () => []).add(ms);
        final start = e.detectedAt.millisecondsSinceEpoch - t0;
        if (_isFatigue(e.eventType)) {
          longestF = math.max(longestF ?? 0, ms);
          f.add((start, start + ms));
        } else {
          longestD = math.max(longestD ?? 0, ms);
          dis.add((start, start + ms));
        }
      }
      fExposure += unionMs(f);
      dExposure += unionMs(dis);
      combined += unionMs([...f, ...dis]);
    }
    final stats = [
      for (final MapEntry(:key, :value) in byType.entries)
        BehaviourDurationStat(
          eventType: key,
          count: value.length,
          totalMs: value.fold(0, (s, v) => s + v),
          meanMs: _mean(value)!,
          medianMs: median(value)!,
          maxMs: value.reduce(math.max),
        ),
    ]..sort((a, b) => b.totalMs.compareTo(a.totalMs));
    return DurationSummary(
      byType: stats,
      longestFatigueMs: longestF,
      longestDistractionMs: longestD,
      fatigueExposureMs: fExposure,
      distractionExposureMs: dExposure,
      combinedExposureMs: combined,
      observedMs: observed,
    );
  }

  /// Time at each risk level: observed minutes per band, unobserved time,
  /// and the longest run of consecutive high-risk minutes.
  RiskDistribution riskDistribution(List<SessionDataset> data) {
    var low = 0, medium = 0, high = 0, monitored = 0, longest = 0;
    for (final d in data) {
      monitored += d.monitoredMs;
      final sorted = [...d.minutes]
        ..sort((a, b) => a.minuteIndex.compareTo(b.minuteIndex));
      var run = 0;
      int? previousIndex;
      for (final m in sorted) {
        if (!_valid(m)) {
          run = 0;
          previousIndex = null;
          continue;
        }
        switch (riskBandFor(m.score)) {
          case RiskBand.low:
            low += m.observedMs;
            run = 0;
          case RiskBand.medium:
            medium += m.observedMs;
            run = 0;
          case RiskBand.high:
            high += m.observedMs;
            final continues = previousIndex == m.minuteIndex - 1 && run > 0;
            run = continues ? run + 1 : 1;
            longest = math.max(longest, run);
        }
        previousIndex = m.minuteIndex;
      }
    }
    return RiskDistribution(
      lowMs: low,
      mediumMs: medium,
      highMs: high,
      unobservedMs: math.max(0, monitored - low - medium - high),
      longestHighMinutes: longest,
    );
  }
}

// PART 5: PATTERNS tab
// When behaviours happen ........ heatmap()
// Higher-risk periods ........... higherRiskPeriods()
// What lowers your score ........ riskContribution()
// Latest session vs your usual .. baseline()
// (unusual sessions) ............ anomalies()
enum HeatmapMetric {
  fatigueRate('Fatigue / h'),
  distractionRate('Distraction / h'),
  safetyScore('Avg score');

  const HeatmapMetric(this.label);
  final String label;
}

/// One heatmap cell: a weekday × 4-hour block.
class HeatCell {
  HeatCell(this.weekday, this.block);

  /// DateTime.monday (1) … DateTime.sunday (7).
  final int weekday;

  /// 0–5: 00–04, 04–08, 08–12, 12–16, 16–20, 20–24.
  final int block;
  int observedMs = 0, fatigueEvents = 0, distractionEvents = 0;
  double _scoreWeight = 0;
  final Set<int> _sessions = {};

  int get sessions => _sessions.length;
  int get events => fatigueEvents + distractionEvents;

  static String blockLabel(int block) =>
      '${(block * 4).toString().padLeft(2, '0')}–'
      '${(block * 4 + 4).toString().padLeft(2, '0')}';

  bool sufficient(int minimumMs) => observedMs >= minimumMs;

  /// Null (grey cell) when there is not enough observation.
  double? value(HeatmapMetric metric, int minimumMs) {
    if (!sufficient(minimumMs)) return null;
    final hours = observedMs / 3600000;
    return switch (metric) {
      HeatmapMetric.fatigueRate => fatigueEvents / hours,
      HeatmapMetric.distractionRate => distractionEvents / hours,
      HeatmapMetric.safetyScore => _scoreWeight / observedMs,
    };
  }
}

/// One time-of-day or weekday period compared with the driver's average.
class PeriodFinding {
  const PeriodFinding({
    required this.dimension,
    required this.label,
    required this.observedMs,
    required this.sessions,
    required this.fatiguePerHour,
    required this.distractionPerHour,
    required this.averageScore,
    required this.fatigueChange,
    required this.distractionChange,
    required this.scoreDifference,
  });

  final String dimension, label;
  final int observedMs, sessions;
  final double? fatiguePerHour, distractionPerHour, averageScore;

  /// Relative to the driver's overall rate (0.35 = 35% higher).
  final double? fatigueChange, distractionChange;

  /// Points above (+) or below (−) the overall average score.
  final double? scoreDifference;
}

/// Average points lost per observed minute, by score component.
class RiskContribution {
  const RiskContribution({
    required this.observedMs,
    required this.fatigue,
    required this.distraction,
    required this.blink,
    required this.yawn,
    required this.behaviour,
    required this.clampedMinutes,
    this.drowsy = 0,
  });

  final int observedMs;

  /// Average points lost per observed minute, after clamping at 0.
  final double fatigue, distraction, blink, yawn, behaviour;

  /// "Classified as drowsy" (a fatigue warning in the minute).
  final double drowsy;

  /// Minutes whose penalties exceeded 100 (loss shared proportionally).
  final int clampedMinutes;

  double get total => fatigue + distraction + blink + yawn + behaviour + drowsy;
}

enum BaselineStatus { better, usual, worse, unusual, insufficient }

// one metric of a session compared with the earlier sessions.
class BaselineComparison {
  const BaselineComparison({
    required this.metric,
    required this.current,
    required this.median,
    required this.q1,
    required this.q3,
    required this.sessions,
    required this.status,
    required this.higherIsWorse,
  });

  final String metric;
  final double? current, median, q1, q3;
  final int sessions;
  final BaselineStatus status;
  final bool higherIsWorse;

  String get statusLabel => switch (status) {
    BaselineStatus.better => 'Better than usual',
    BaselineStatus.usual => 'Within usual range',
    BaselineStatus.worse =>
      higherIsWorse ? 'Higher than usual' : 'Lower than usual',
    BaselineStatus.unusual =>
      higherIsWorse ? 'Unusually elevated' : 'Unusually low',
    BaselineStatus.insufficient => 'Insufficient historical data',
  };
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
String _timeOfDay(DateTime t) => switch (t.hour) {
  >= 5 && < 12 => 'Morning (05–12)',
  >= 12 && < 17 => 'Afternoon (12–17)',
  >= 17 && < 21 => 'Evening (17–21)',
  _ => 'Night (21–05)',
};

/// Running totals for one period while [PatternAnalytics.periods] adds up.
class _PeriodTotals {
  int observedMs = 0, fatigue = 0, distraction = 0;
  double scoreWeight = 0;
  final Set<int> sessions = {};
}

/// Events per observed hour of one category in one session (baseline use).
double? _sessionRate(SessionDataset d, bool fatigue, int minimumMs) {
  final obs = d.observedMs;
  if (obs == null) return null;
  final n =
      d.events
          .where(
            (e) =>
                _category(e.eventType) != null &&
                _isFatigue(e.eventType) == fatigue,
          )
          .length;
  return perHour(n, obs, minimumMs);
}

extension PatternAnalytics on BehaviourAnalytics {
  /// When behaviours happen: 7 weekdays × 6 four-hour blocks.
  List<HeatCell> heatmap(List<SessionDataset> data) {
    final cells = {
      for (var day = 1; day <= 7; day++)
        for (var block = 0; block < 6; block++)
          (day, block): HeatCell(day, block),
    };
    HeatCell cellAt(DateTime t) => cells[(t.weekday, t.hour ~/ 4)]!;
    for (final d in data) {
      if (!d.hasMinuteData) continue;
      for (final m in d.minutes) {
        if (m.observedMs <= 0) continue;
        cellAt(d.minuteStart(m.minuteIndex))
          ..observedMs += m.observedMs
          .._scoreWeight += m.score * m.observedMs
          .._sessions.add(d.session.id ?? -1);
      }
      for (final e in d.events) {
        if (_category(e.eventType) == null) continue;
        final cell = cellAt(e.detectedAt);
        _isFatigue(e.eventType)
            ? cell.fatigueEvents++
            : cell.distractionEvents++;
      }
    }
    return cells.values.toList();
  }

  /// Every time-of-day and weekday period with enough observation, compared with the driver's overall rates. Highest fatigue change first.
  List<PeriodFinding> periods(List<SessionDataset> data) {
    final overall = overview(data);
    final totals = <(String, String), _PeriodTotals>{};
    // Each minute and event counts once by time of day and once by weekday.
    Iterable<_PeriodTotals> periodsOf(DateTime t) => [
      totals.putIfAbsent(('Time of day', _timeOfDay(t)), _PeriodTotals.new),
      totals.putIfAbsent((
        'Day of week',
        _weekdays[t.weekday - 1],
      ), _PeriodTotals.new),
    ];

    for (final d in data) {
      if (!d.hasMinuteData) continue;
      final id = d.session.id ?? -1;
      for (final m in d.minutes) {
        if (m.observedMs <= 0) continue;
        for (final p in periodsOf(d.minuteStart(m.minuteIndex))) {
          p
            ..observedMs += m.observedMs
            ..scoreWeight += m.score * m.observedMs.toDouble()
            ..sessions.add(id);
        }
      }
      for (final e in d.events) {
        if (_category(e.eventType) == null) continue;
        for (final p in periodsOf(e.detectedAt)) {
          _isFatigue(e.eventType) ? p.fatigue++ : p.distraction++;
          p.sessions.add(id);
        }
      }
    }

    final minimum = config.minimumPeriodObservedMs;
    return [
      for (final MapEntry(key: (dimension, label), value: t) in totals.entries)
        if (t.observedMs >= minimum)
          PeriodFinding(
            dimension: dimension,
            label: label,
            observedMs: t.observedMs,
            sessions: t.sessions.length,
            fatiguePerHour: perHour(t.fatigue, t.observedMs, minimum),
            distractionPerHour: perHour(t.distraction, t.observedMs, minimum),
            averageScore: t.scoreWeight / t.observedMs,
            fatigueChange: percentChange(
              perHour(t.fatigue, t.observedMs, minimum),
              overall.fatiguePerHour,
            ),
            distractionChange: percentChange(
              perHour(t.distraction, t.observedMs, minimum),
              overall.distractionPerHour,
            ),
            scoreDifference:
                overall.weightedScore == null
                    ? null
                    : t.scoreWeight / t.observedMs - overall.weightedScore!,
          ),
    ]..sort((a, b) => (b.fatigueChange ?? -9).compareTo(a.fatigueChange ?? -9));
  }

  /// Higher-risk periods: ≥ 2 sessions and fatigue or distraction ≥ 25% above average, or an average score ≥ 5 points lower.
  List<PeriodFinding> higherRiskPeriods(List<SessionDataset> data) => [
    for (final p in periods(data))
      if (p.sessions >= 2 &&
          ((p.fatigueChange ?? 0) >= config.notableChange ||
              (p.distractionChange ?? 0) >= config.notableChange ||
              (p.scoreDifference ?? 0) <= -5))
        p,
  ];

  /// What lowers your score: the real points lost per minute (after the 0 floor) shared out in proportion to each penalty.

  RiskContribution riskContribution(List<SessionDataset> data) {
    var ms = 0, clamped = 0;
    var f = 0.0, d = 0.0, bl = 0.0, y = 0.0, be = 0.0, dw = 0.0;
    for (final ds in data) {
      for (final m in ds.minutes) {
        if (m.observedMs <= 0) continue;
        final raw =
            m.fatiguePenalty +
            m.distractionPenalty +
            m.blinkPenalty +
            m.yawnPenalty +
            m.behaviorPenalty +
            m.drowsyPenalty;
        if (raw > 100) clamped++;
        final w = m.observedMs * (raw == 0 ? 0.0 : (100 - m.score) / raw);
        f += m.fatiguePenalty * w;
        d += m.distractionPenalty * w;
        bl += m.blinkPenalty * w;
        y += m.yawnPenalty * w;
        be += m.behaviorPenalty * w;
        dw += m.drowsyPenalty * w;
        ms += m.observedMs;
      }
    }
    double avg(double v) => ms == 0 ? 0 : v / ms;
    return RiskContribution(
      observedMs: ms,
      fatigue: avg(f),
      distraction: avg(d),
      blink: avg(bl),
      yawn: avg(y),
      behaviour: avg(be),
      drowsy: avg(dw),
      clampedMinutes: clamped,
    );
  }

  /// Latest session vs your usual: four metrics against the driver's
  /// earlier sessions only (median and middle 50%). Only sessions with the
  /// same face analysis setting are compared (model-only sessions count
  /// eye and head classes without a face check).
  List<BaselineComparison> baseline(
    SessionDataset current,
    List<SessionDataset> all,
  ) {
    final history = all.where(
      (d) =>
          d.session.startedAt.isBefore(current.session.startedAt) &&
          d.session.faceAnalysis == current.session.faceAnalysis,
    );
    const minimum = 5 * 60000; // one session needs 5 observed minutes
    final metrics = <(String, bool, double? Function(SessionDataset))>[
      (
        'Safety score',
        false,
        (d) =>
            d.observedMs == null ? null : d.session.riskScoreAtEnd?.toDouble(),
      ),
      ('Fatigue events / h', true, (d) => _sessionRate(d, true, minimum)),
      ('Distraction events / h', true, (d) => _sessionRate(d, false, minimum)),
      (
        'Average episode length (s)',
        true,
        (d) => _mean([
          for (final e in d.events)
            if (e.durationMs case final ms?) ms / 1000,
        ]),
      ),
    ];
    return [
      for (final (name, higherIsWorse, valueOf) in metrics)
        _compare(
          name,
          higherIsWorse,
          valueOf(current),
          history.map(valueOf).nonNulls.toList(),
        ),
    ];
  }

  /// Unusual sessions: metrics beyond the IQR fence (Q3 + 1.5 × IQR).
  List<BaselineComparison> anomalies(
    SessionDataset current,
    List<SessionDataset> all,
  ) => [
    for (final c in baseline(current, all))
      if (c.status == BaselineStatus.unusual) c,
  ];

  /// Usual = inside the middle 50% (Q1–Q3) of earlier sessions; worse or
  /// better = outside it; unusual = more than 1.5 × IQR on the worse side.
  BaselineComparison _compare(
    String metric,
    bool higherIsWorse,
    double? value,
    List<double> history,
  ) {
    final q1 = quantile(history, 0.25), q3 = quantile(history, 0.75);
    var status = BaselineStatus.insufficient;
    if (value != null &&
        q1 != null &&
        q3 != null &&
        history.length >= config.minimumBaselineSessions) {
      final worse = higherIsWorse ? value - q3 : q1 - value;
      final better = higherIsWorse ? q1 - value : value - q3;
      status =
          q3 > q1 && worse > 1.5 * (q3 - q1)
              ? BaselineStatus.unusual
              : worse > 0
              ? BaselineStatus.worse
              : better > 0
              ? BaselineStatus.better
              : BaselineStatus.usual;
    }
    return BaselineComparison(
      metric: metric,
      current: value,
      median: median(history),
      q1: q1,
      q3: q3,
      sessions: history.length,
      status: status,
      higherIsWorse: higherIsWorse,
    );
  }
}

// PART 6 · SESSION SUMMARY — "After a warning" card
class WarningResponse {
  const WarningResponse({
    required this.delivered,
    required this.notDelivered,
    required this.repeated,
    required this.recoveries,
    required this.meanRecoveryMs,
    required this.medianRecoveryMs,
    required this.persisted,
    required this.recurred,
    required this.compared,
    required this.beforePerHour,
    required this.afterPerHour,
  });

  // Warnings that played, and ones that could not play.
  final int delivered, notDelivered;
  // Same-category warning within the window of the previous one.
  final int repeated;
  // Warnings that were followed by the end of the episode.
  final int recoveries;
  // Mean and median time from warning to the end of the episode, null if unknown.
  final double? meanRecoveryMs, medianRecoveryMs;
  // Warnings whose episode was still going 10 s later.
  final int persisted;
  // Same-category episode within the window after the episode ended.
  final int recurred;
  // Warnings with enough observed time on both sides.
  final int compared;
  // Same-category events per observed hour before vs after (compared only).
  final double? beforePerHour, afterPerHour;
}

/// What followed one delivered warning (see [WarningAnalytics]).
typedef _AfterWarning =
    ({
      int? recoveryMs, // warning → end of its episode; null if unknown
      int after, // same-category events within 5 min after the episode
      int beforeN, // same-category events in the 5 min before the warning
      int beforeMs, // observed time in those two windows
      int afterMs,
    });

extension WarningAnalytics on BehaviourAnalytics {
  // What happened after each delivered warning: time to the end of the episode, repeats, recurrence, and the event rate before vs after.
  WarningResponse warningResponse(List<SessionDataset> data) {
    var delivered = 0, failed = 0, repeated = 0;
    final each = <_AfterWarning>[];
    for (final d in data) {
      final last = <String, DateTime>{};
      for (final a in [...d.alerts]
        ..sort((a, b) => a.alertedAt.compareTo(b.alertedAt))) {
        if (!a.delivered) {
          failed++;
          continue;
        }
        delivered++;
        final prev = last[a.category];
        if (prev != null &&
            a.alertedAt.difference(prev) <= config.warningWindow) {
          repeated++;
        }
        last[a.category] = a.alertedAt;
        each.add(_afterWarning(d, a));
      }
    }

    final recoveries = each.map((w) => w.recoveryMs).nonNulls.toList();
    // Before/after rates only where both windows had 2 observed minutes.
    final compared = [
      for (final w in each)
        if (w.beforeMs >= 120000 && w.afterMs >= 120000) w,
    ];
    int sum(int Function(_AfterWarning) f) =>
        compared.fold(0, (s, w) => s + f(w));
    return WarningResponse(
      delivered: delivered,
      notDelivered: failed,
      repeated: repeated,
      recoveries: recoveries.length,
      meanRecoveryMs: _mean(recoveries),
      medianRecoveryMs: median(recoveries),
      persisted: recoveries.where((ms) => ms > 10000).length,
      recurred: each.where((w) => w.after > 0).length,
      compared: compared.length,
      beforePerHour:
          compared.isEmpty
              ? null
              : perHour(sum((w) => w.beforeN), sum((w) => w.beforeMs), 1),
      afterPerHour:
          compared.isEmpty
              ? null
              : perHour(sum((w) => w.after), sum((w) => w.afterMs), 1),
    );
  }

  /// One warning: find the episode that triggered it, when that episode
  /// ended, and the same-category events around it.
  _AfterWarning _afterWarning(SessionDataset d, AlertRecord a) {
    final window = config.warningWindow;
    final cutoff = a.alertedAt.add(const Duration(seconds: 1));
    final episode =
        d.events
            .where(
              (e) =>
                  e.eventType == a.eventType && !e.detectedAt.isAfter(cutoff),
            )
            .lastOrNull;
    final ms = episode?.durationMs;
    final episodeEnd =
        ms == null ? null : episode!.detectedAt.add(Duration(milliseconds: ms));
    final ended = episodeEnd != null && !episodeEnd.isBefore(a.alertedAt);
    final end = ended ? episodeEnd : a.alertedAt;
    final start = a.alertedAt.subtract(window);

    int others(bool Function(DateTime t) inside) =>
        d.events
            .where(
              (e) =>
                  e != episode &&
                  _category(e.eventType)?.name == a.category &&
                  inside(e.detectedAt),
            )
            .length;
    return (
      recoveryMs:
          ended ? episodeEnd.difference(a.alertedAt).inMilliseconds : null,
      after: others((t) => t.isAfter(end) && !t.isAfter(end.add(window))),
      beforeN: others((t) => !t.isBefore(start) && t.isBefore(a.alertedAt)),
      beforeMs: d.observedMsBetween(start, a.alertedAt),
      afterMs: d.observedMsBetween(end, end.add(window)),
    );
  }
}

// PART 7 · INSIGHTS tab (prescriptive)
// This week ................. weekly()
// Recommendations ........... insights()
// Session Summary findings .. sessionInsights()
/// A recommendation with the calculated evidence behind it.
class AnalyticsInsight {
  const AnalyticsInsight({
    required this.kind,
    required this.title,
    required this.detail,
    required this.evidence,
    required this.priority,
  });

  // Type of tip, e.g. 'coverage', 'period'; one per kind is shown.
  final String kind;
  // What the driver should do.
  final String title, detail;
  // How the data supports the recommendation.
  final String evidence;
  // Lower = more important to show first.
  final int priority;
}

class WeeklyReport {
  const WeeklyReport({
    required this.range,
    required this.current,
    required this.previous,
    required this.topBehaviours,
    required this.changes,
    required this.periods,
    required this.warnings,
    required this.insights,
  });

  final DateRange range;
  final OverviewStats current, previous;
  final List<MapEntry<String, int>> topBehaviours;
  final List<String> changes;
  final List<PeriodFinding> periods;
  final WarningResponse warnings;
  final List<AnalyticsInsight> insights;
}

/// Tip shown for the most frequent distraction behaviour.
const _behaviourTips = {
  'texting_phone': (
    'Keep the phone out of reach',
    'Mount the phone and leave messages until you have stopped safely.',
  ),
  'talking_phone': (
    'Use hands-free for calls',
    'Set up calls while parked and keep them short.',
  ),
  'turning': (
    'Keep eyes on the road',
    'Keep mirror and passenger checks brief.',
  ),
  'eating_drinking': (
    'Eat and drink at stops',
    'Plan food and drink for your rest stops.',
  ),
  'hair_and_makeup': (
    'Get ready before the trip',
    'Finish grooming before you start driving.',
  ),
};

/// Most important first, one insight per kind, at most [limit].

List<AnalyticsInsight> _topInsights(List<AnalyticsInsight> all, int limit) {
  final kinds = <String>{};
  return [
    for (final i in all..sort((a, b) => a.priority.compareTo(b.priority)))
      if (kinds.add(i.kind)) i,
  ].take(limit).toList();
}

String _one(double v) => v.toStringAsFixed(1);

extension InsightAnalytics on BehaviourAnalytics {
  /// Recommendations card: evidence-backed tips for a set of sessions.
  List<AnalyticsInsight> insights(
    List<SessionDataset> data, {
    List<SessionDataset>? previous,
    int limit = 5,
  }) {
    final out = <AnalyticsInsight>[];
    void add(
      String kind,
      int priority,
      String title,
      String detail,
      String evidence,
    ) => out.add(
      AnalyticsInsight(
        kind: kind,
        title: title,
        detail: detail,
        evidence: evidence,
        priority: priority,
      ),
    );

    final o = overview(data);

    // 1. Low camera coverage.
    final coverage = o.coverage;
    if (coverage != null && coverage < config.lowCoverage && o.observedMs > 0) {
      add(
        'coverage',
        2,
        'Improve camera coverage',
        'Much of the monitoring time could not be analysed, so results are '
            'less complete. Check the phone mount and lighting.',
        '${(coverage * 100).round()}% of monitored time had a usable camera '
            'view.',
      );
    }

    // 2. A period with a notably higher fatigue rate.
    for (final p in higherRiskPeriods(data)) {
      final change = p.fatigueChange;
      if (change == null || change < config.notableChange) continue;
      add(
        'period',
        3,
        'Take extra care: ${p.label.split(' (').first.toLowerCase()}',
        'Your recorded fatigue event rate is higher in this period than your '
            'average. Plan rest before driving at this time.',
        '${p.dimension} ${p.label}: ${_one(p.fatiguePerHour!)} fatigue events '
            'per observed hour, ${(change * 100).round()}% above your average, '
            'over ${(p.observedMs / 60000).round()} observed minutes in '
            '${p.sessions} sessions.',
      );
      break;
    }

    // 3. Fatigue rate up against the previous period.
    if (previous != null) {
      final p = overview(previous);
      final change = percentChange(o.fatiguePerHour, p.fatiguePerHour);
      if (change != null && change >= config.notableChange) {
        add(
          'change',
          3,
          'Fatigue rate went up',
          'Fatigue indicators were recorded more often than in the previous '
              'period. Make sure you are well rested before trips.',
          '${_one(o.fatiguePerHour!)} vs ${_one(p.fatiguePerHour!)} fatigue '
              'events per observed hour (+${(change * 100).round()}%).',
        );
      }
    }

    // 4. The most frequent distraction behaviour (≥ 1 per hour).
    String? topType;
    var topRate = 0.0;
    for (final type in _behaviourTips.keys) {
      final rate = o.ratePerHourOf(type);
      if (rate != null && rate >= 1 && rate > topRate) {
        topRate = rate;
        topType = type;
      }
    }
    if (topType != null) {
      final (title, detail) = _behaviourTips[topType]!;
      add(
        'behaviour',
        4,
        title,
        detail,
        '${behaviourLabel(topType)} was your most frequent distraction: '
            '${_one(topRate)} per observed hour '
            '(${o.eventsByType[topType]} episodes).',
      );
    }

    // 5. Behaviour often continued after a warning.
    final w = warningResponse(data);
    if (w.recoveries >= 3 && (w.medianRecoveryMs ?? 0) > 30000) {
      add(
        'warning',
        2,
        'Act on warnings quickly',
        'After a warning, the behaviour often continued. When a fatigue '
            'warning sounds, pull over safely and rest.',
        'Median ${(w.medianRecoveryMs! / 1000).round()} s from warning to the '
            'end of the episode, over ${w.recoveries} warnings.',
      );
    }

    return _topInsights(out, limit);
  }

  /// Session Summary findings: rest advice first, then an unusual-session

  List<AnalyticsInsight> sessionInsights(
    SessionDataset current,
    List<SessionDataset> all,
  ) {
    final out = <AnalyticsInsight>[];
    final minutesMonitored = current.monitoredMs ~/ 60000;

    final end = current.session.startedAt.add(
      Duration(milliseconds: current.monitoredMs),
    );
    final from = end.subtract(WarningEscalation.restFatigueWindow);
    final recentFatigue =
        current.events
            .where(
              (e) =>
                  _isFatigue(e.eventType) &&
                  !e.detectedAt.isBefore(from) &&
                  !e.detectedAt.isAfter(end),
            )
            .length;
    final windowMinutes = math.min(
      WarningEscalation.restFatigueWindow.inMinutes,
      minutesMonitored,
    );
    final observed =
        current.hasMinuteData
            ? ' (${(current.observedMsBetween(from, end) / 60000).round()} '
                'min of it had a usable camera view)'
            : '';

    if (recentFatigue >= WarningEscalation.restFatigueEpisodes) {
      out.add(
        AnalyticsInsight(
          kind: 'rest',
          title: 'Pull over safely and rest',
          detail:
              'Fatigue indicators kept appearing near the end of this session. '
              'Stop in a safe place and rest before driving again.',
          evidence:
              '$recentFatigue fatigue episodes recorded in the last '
              '$windowMinutes minutes of monitoring$observed.',
          priority: 0,
        ),
      );
    } else if (minutesMonitored >= WarningEscalation.restAfter.inMinutes) {
      out.add(
        AnalyticsInsight(
          kind: 'rest',
          title: 'Take a proper break',
          detail:
              'This was a long monitoring session. Plan a rest stop before '
              'your next trip.',
          evidence: '$minutesMonitored minutes of monitoring.',
          priority: 1,
        ),
      );
    }

    // Unusual compared with earlier sessions (first anomaly only).
    final anomaly = anomalies(current, all).firstOrNull;
    if (anomaly != null) {
      out.add(
        AnalyticsInsight(
          kind: 'anomaly',
          title: 'Unusual session',
          detail:
              'This session stands out from your earlier ones. If you felt '
              'tired or distracted, plan more rest next time.',
          evidence:
              '${anomaly.metric}: ${_one(anomaly.current!)} vs your usual '
              '${_one(anomaly.median!)} (middle 50%: ${_one(anomaly.q1!)}–'
              '${_one(anomaly.q3!)}, ${anomaly.sessions} earlier sessions).',
          priority: 2,
        ),
      );
    }

    out.addAll(insights([current]));
    return _topInsights(out, 4);
  }

  /// This week card: last 7 days vs the 7 days before.
  WeeklyReport weekly(List<SessionDataset> all, DateTime now) {
    final range = DateRange.preset(RangePreset.last7, now);
    final current = range.filter(all);
    final previous = range.previous!.filter(all);
    final o = overview(current), p = overview(previous);

    final changes = <String>[];
    void compare(String name, double? a, double? b) {
      final c = percentChange(a, b);
      if (c == null || c.abs() < config.notableChange) return;
      changes.add(
        '$name ${c > 0 ? 'up' : 'down'} ${(c.abs() * 100).round()}% '
        '(${_one(a!)} vs ${_one(b!)} per hour)',
      );
    }

    compare('Fatigue events', o.fatiguePerHour, p.fatiguePerHour);
    compare('Distraction events', o.distractionPerHour, p.distractionPerHour);
    if (o.weightedScore != null && p.weightedScore != null) {
      final diff = o.weightedScore! - p.weightedScore!;
      if (diff.abs() >= 5) {
        changes.add(
          'Average score ${diff > 0 ? 'up' : 'down'} ${diff.abs().round()} '
          'points',
        );
      }
    }

    final top =
        o.eventsByType.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    return WeeklyReport(
      range: range,
      current: o,
      previous: p,
      topBehaviours: top.take(3).toList(),
      changes: changes,
      periods: higherRiskPeriods(current),
      warnings: warningResponse(current),
      insights: insights(current, previous: previous),
    );
  }
}

// PART 8 · PATTERNS tab — passenger context (24 Nov 2026)
/// Fatigue and distraction rates while visible passengers were present,
/// absent or unknown. Valid time is driver-identified, well-lit monitoring
/// from the context segments; unavailable time is excluded. Visible
/// passengers only, not vehicle occupancy. The safety score is never
/// changed by passenger presence.
class PassengerContextRate {
  const PassengerContextRate({
    required this.status,
    required this.validMs,
    required this.fatigueEvents,
    required this.distractionEvents,
    required this.minimumMs,
  });

  final PassengerStatus status;
  final int validMs;
  final int fatigueEvents, distractionEvents;

  /// Least valid time before a rate is shown.
  final int minimumMs;

  bool get enoughData => validMs >= minimumMs;
  double get validHours => validMs / 3600000;

  /// Confirmed events / valid monitored hours; null with too little data.
  double? get fatiguePerHour => enoughData ? fatigueEvents / validHours : null;
  double? get distractionPerHour =>
      enoughData ? distractionEvents / validHours : null;
}

extension PassengerContextAnalytics on BehaviourAnalytics {
  /// One row per passenger status, in the order none, present, unknown.
  /// Sessions without context segments (older or model-only) are skipped.
  List<PassengerContextRate> passengerContext(List<SessionDataset> data) {
    final validMs = {for (final s in PassengerStatus.values) s: 0};
    final fatigue = {for (final s in PassengerStatus.values) s: 0};
    final distraction = {for (final s in PassengerStatus.values) s: 0};
    for (final d in data) {
      if (d.contexts.isEmpty) continue;
      for (final c in d.contexts) {
        validMs[c.context.passengerStatus] =
            validMs[c.context.passengerStatus]! + c.validMs;
      }
      for (final e in d.events) {
        final status = PassengerStatus.tryParse(e.passengerContext);
        if (status == null) continue;
        switch (tryCategoryForEventType(e.eventType)) {
          case DetectionEventCategory.fatigue:
            fatigue[status] = fatigue[status]! + 1;
          case DetectionEventCategory.distraction:
            distraction[status] = distraction[status]! + 1;
          case null:
            break;
        }
      }
    }
    return [
      for (final s in PassengerStatus.values)
        PassengerContextRate(
          status: s,
          validMs: validMs[s]!,
          fatigueEvents: fatigue[s]!,
          distractionEvents: distraction[s]!,
          minimumMs: config.minimumRateObservedMs,
        ),
    ];
  }
}

// PART 9 · PATTERNS tab — working vs not working (24 Nov 2026)
/// Sessions grouped by the working status at their start. Sessions saved
/// before working status existed (working = null) are left out.
class WorkingComparison {
  const WorkingComparison({
    required this.working,
    required this.sessions,
    required this.observedMs,
    required this.fatigueEvents,
    required this.distractionEvents,
    required this.averageScore,
    required this.minimumMs,
  });

  final bool working;
  final int sessions;
  final int observedMs;
  final int fatigueEvents, distractionEvents;
  final double? averageScore;
  final int minimumMs;

  bool get enoughData => observedMs >= minimumMs;
  double? get fatiguePerHour =>
      enoughData ? fatigueEvents / (observedMs / 3600000) : null;
  double? get distractionPerHour =>
      enoughData ? distractionEvents / (observedMs / 3600000) : null;
}

extension WorkingAnalytics on BehaviourAnalytics {
  /// [working, not working]. Rates use valid observed time (minute rows).
  List<WorkingComparison> workingComparison(List<SessionDataset> data) => [
    for (final working in const [true, false])
      () {
        final group = data.where((d) => d.session.working == working);
        var observed = 0, fatigue = 0, distraction = 0;
        final scores = <int>[];
        for (final d in group) {
          observed += d.observedMs ?? 0;
          for (final e in d.events) {
            switch (tryCategoryForEventType(e.eventType)) {
              case DetectionEventCategory.fatigue:
                fatigue++;
              case DetectionEventCategory.distraction:
                distraction++;
              case null:
                break;
            }
          }
          if (d.session.riskScoreAtEnd case final s?) scores.add(s);
        }
        return WorkingComparison(
          working: working,
          sessions: group.length,
          observedMs: observed,
          fatigueEvents: fatigue,
          distractionEvents: distraction,
          averageScore:
              scores.isEmpty
                  ? null
                  : scores.reduce((a, b) => a + b) / scores.length,
          minimumMs: config.minimumRateObservedMs,
        );
      }(),
  ];
}
