import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'calibration.dart';
import 'detection.dart';
import 'face_placement.dart';

//  1. Safety Score (ScoringConfig, minutes, session)

/// One penalty step: a value strictly above [above] costs [points].
class ScoreTier {
  const ScoreTier(this.above, this.points);

  final double above;
  final int points;
}

class ScoringConfig {
  const ScoringConfig({
    this.window = const Duration(minutes: 1),
    this.nominalInferenceInterval = const Duration(seconds: 1),
    this.maximumInferenceCoverage = const Duration(seconds: 2),
    this.fatigueRatioTiers = const [
      ScoreTier(0.40, 35),
      ScoreTier(0.25, 25),
      ScoreTier(0.15, 15),
    ],
    this.distractionRatioTiers = const [
      ScoreTier(0.35, 25),
      ScoreTier(0.20, 15),
    ],
    this.yawnCountTiers = const [ScoreTier(10, 10), ScoreTier(5, 5)],
    this.blinkRateTiers = const [ScoreTier(25, 10), ScoreTier(15, 5)],
    this.drowsyWarningPenalty = 20,
    this.behaviorWeights = const {
      'texting_phone': 15,
      'turning': 15,
      'talking_phone': 8,
    },
  });

  final Duration window;
  final Duration nominalInferenceInterval;
  final Duration maximumInferenceCoverage;
  final List<ScoreTier> fatigueRatioTiers;
  final List<ScoreTier> distractionRatioTiers;
  final List<ScoreTier> yawnCountTiers;
  final List<ScoreTier> blinkRateTiers;
  final int drowsyWarningPenalty;
  final Map<String, int> behaviorWeights;

  static int penaltyFor(List<ScoreTier> tiers, double value) {
    for (final tier in tiers) {
      if (value > tier.above) return tier.points;
    }
    return 0;
  }
}

/// Measurements and penalties for one scoring window (one minute).
class MinuteScore {
  const MinuteScore({
    required this.minuteIndex,
    required this.observedMs,
    required this.validInferences,
    required this.fatigueInferences,
    required this.distractionInferences,
    required this.blinkCount,
    required this.yawnCount,
    required this.fatigueEvents,
    required this.distractionEvents,
    required this.behaviorEpisodes,
    required this.fatigueDurationMs,
    required this.distractionDurationMs,
    required this.fatiguePenalty,
    required this.distractionPenalty,
    required this.blinkPenalty,
    required this.yawnPenalty,
    required this.behaviorPenalty,
    required this.score,
    this.drowsyWarnings = 0,
    this.drowsyPenalty = 0,
  });

  /// 0 for the first minute of the session.
  final int minuteIndex;

  /// Valid observed time in this window; the weight of [score].
  final int observedMs;
  final int validInferences;
  final int fatigueInferences;
  final int distractionInferences;
  final int blinkCount;
  final int yawnCount;

  /// Confirmed episodes that started in this window, by category.
  final int fatigueEvents;
  final int distractionEvents;

  /// Episodes with a behaviour weight (texting, turning, talking).
  final int behaviorEpisodes;

  /// Episode time inside this window, by category (estimates).
  final int fatigueDurationMs;
  final int distractionDurationMs;
  final int fatiguePenalty;
  final int distractionPenalty;
  final int blinkPenalty;
  final int yawnPenalty;
  final int behaviorPenalty;

  /// Fatigue warnings raised in this window, and the "classified as
  /// drowsy" penalty they caused (charged once per window).
  final int drowsyWarnings;
  final int drowsyPenalty;

  /// 0–100 for this window.
  final int score;

  double get fatigueRatio =>
      validInferences == 0 ? 0 : fatigueInferences / validInferences;
  double get distractionRatio =>
      validInferences == 0 ? 0 : distractionInferences / validInferences;

  /// Blinks per observed minute.
  double get blinkRate =>
      observedMs <= 0 ? 0 : blinkCount / (observedMs / 60000);

  Map<String, Object?> toMap(int sessionId) => {
    'session_id': sessionId,
    'minute_index': minuteIndex,
    'observed_ms': observedMs,
    'valid_inferences': validInferences,
    'fatigue_inferences': fatigueInferences,
    'distraction_inferences': distractionInferences,
    'blink_count': blinkCount,
    'yawn_count': yawnCount,
    'fatigue_events': fatigueEvents,
    'distraction_events': distractionEvents,
    'behavior_episodes': behaviorEpisodes,
    'fatigue_duration_ms': fatigueDurationMs,
    'distraction_duration_ms': distractionDurationMs,
    'fatigue_penalty': fatiguePenalty,
    'distraction_penalty': distractionPenalty,
    'blink_penalty': blinkPenalty,
    'yawn_penalty': yawnPenalty,
    'behavior_penalty': behaviorPenalty,
    'drowsy_warnings': drowsyWarnings,
    'drowsy_penalty': drowsyPenalty,
    'score': score,
  };

  factory MinuteScore.fromMap(Map<String, Object?> m) => MinuteScore(
    minuteIndex: m['minute_index'] as int,
    observedMs: m['observed_ms'] as int,
    validInferences: m['valid_inferences'] as int,
    fatigueInferences: m['fatigue_inferences'] as int,
    distractionInferences: m['distraction_inferences'] as int,
    blinkCount: m['blink_count'] as int,
    yawnCount: m['yawn_count'] as int,
    fatigueEvents: m['fatigue_events'] as int,
    distractionEvents: m['distraction_events'] as int,
    behaviorEpisodes: m['behavior_episodes'] as int,
    fatigueDurationMs: m['fatigue_duration_ms'] as int,
    distractionDurationMs: m['distraction_duration_ms'] as int,
    fatiguePenalty: m['fatigue_penalty'] as int,
    distractionPenalty: m['distraction_penalty'] as int,
    blinkPenalty: m['blink_penalty'] as int,
    yawnPenalty: m['yawn_penalty'] as int,
    behaviorPenalty: m['behavior_penalty'] as int,
    score: m['score'] as int,
    // Minutes saved before database v22 had no drowsy penalty.
    drowsyWarnings: m['drowsy_warnings'] as int? ?? 0,
    drowsyPenalty: m['drowsy_penalty'] as int? ?? 0,
  );
}

/// Whole-session result: the time-weighted average of the minute scores,
/// plus session totals for display.
class SessionRiskScore {
  const SessionRiskScore({
    required this.score,
    required this.observedMs,
    required this.validInferences,
    required this.fatigueRatio,
    required this.distractionRatio,
    required this.blinkCount,
    required this.yawnCount,
    required this.textingEpisodes,
    required this.turningEpisodes,
    required this.talkingEpisodes,
    required this.fatigueDurationMs,
    required this.distractionDurationMs,
    required this.fatiguePenalty,
    required this.distractionPenalty,
    required this.blinkPenalty,
    required this.yawnPenalty,
    required this.behaviorPenalty,
    this.drowsyPenalty = 0,
    this.drowsyMinutes = 0,
    this.minutes = const [],
  });

  /// Safety Score 0–100; higher means lower risk.
  final int score;

  /// Valid observed time across all scored minutes.
  final int observedMs;
  final int validInferences;

  /// Session-wide shares of valid inferences (for display; the score uses
  /// the per-minute ratios).
  final double fatigueRatio;
  final double distractionRatio;
  final int blinkCount;
  final int yawnCount;
  final int textingEpisodes;
  final int turningEpisodes;
  final int talkingEpisodes;
  final int fatigueDurationMs;
  final int distractionDurationMs;

  /// Time-weighted average penalty of each component across the minutes.
  final double fatiguePenalty;
  final double distractionPenalty;
  final double blinkPenalty;
  final double yawnPenalty;
  final double behaviorPenalty;
  final double drowsyPenalty;

  /// Minutes in which a fatigue warning was raised (charged as drowsy).
  final int drowsyMinutes;

  /// Per-minute detail, oldest first. Empty when read without minutes.
  final List<MinuteScore> minutes;

  double get observedMinutes => observedMs / 60000;

  /// Blinks per observed minute.
  double get blinkRate =>
      observedMs <= 0 ? 0 : blinkCount / (observedMs / 60000);

  double get averagePenaltyTotal =>
      fatiguePenalty +
      distractionPenalty +
      blinkPenalty +
      yawnPenalty +
      behaviorPenalty +
      drowsyPenalty;

  /// Row for the local `score_breakdown` table.
  Map<String, Object?> toMap(int sessionId) => {
    'session_id': sessionId,
    'score': score,
    'observed_ms': observedMs,
    'valid_inferences': validInferences,
    'fatigue_ratio': fatigueRatio,
    'distraction_ratio': distractionRatio,
    'blink_count': blinkCount,
    'yawn_count': yawnCount,
    'texting_episodes': textingEpisodes,
    'turning_episodes': turningEpisodes,
    'talking_episodes': talkingEpisodes,
    'fatigue_duration_ms': fatigueDurationMs,
    'distraction_duration_ms': distractionDurationMs,
    'fatigue_penalty': fatiguePenalty,
    'distraction_penalty': distractionPenalty,
    'blink_penalty': blinkPenalty,
    'yawn_penalty': yawnPenalty,
    'behavior_penalty': behaviorPenalty,
    'drowsy_penalty': drowsyPenalty,
    'drowsy_minutes': drowsyMinutes,
  };

  factory SessionRiskScore.fromMap(
    Map<String, Object?> m, {
    List<MinuteScore> minutes = const [],
  }) => SessionRiskScore(
    score: m['score'] as int,
    observedMs: m['observed_ms'] as int,
    validInferences: m['valid_inferences'] as int,
    fatigueRatio: (m['fatigue_ratio'] as num).toDouble(),
    distractionRatio: (m['distraction_ratio'] as num).toDouble(),
    blinkCount: m['blink_count'] as int,
    yawnCount: m['yawn_count'] as int,
    textingEpisodes: m['texting_episodes'] as int,
    turningEpisodes: m['turning_episodes'] as int,
    talkingEpisodes: m['talking_episodes'] as int,
    fatigueDurationMs: m['fatigue_duration_ms'] as int,
    distractionDurationMs: m['distraction_duration_ms'] as int,
    fatiguePenalty: (m['fatigue_penalty'] as num).toDouble(),
    distractionPenalty: (m['distraction_penalty'] as num).toDouble(),
    blinkPenalty: (m['blink_penalty'] as num).toDouble(),
    yawnPenalty: (m['yawn_penalty'] as num).toDouble(),
    behaviorPenalty: (m['behavior_penalty'] as num).toDouble(),
    drowsyPenalty: (m['drowsy_penalty'] as num?)?.toDouble() ?? 0,
    drowsyMinutes: m['drowsy_minutes'] as int? ?? 0,
    minutes: minutes,
  );
}

class _MinuteAccumulator {
  int observedMs = 0;
  int valid = 0;
  int fatigue = 0;
  int distraction = 0;
  int blinks = 0;
  int yawns = 0;
  int fatigueEvents = 0;
  int distractionEvents = 0;
  int behaviorEpisodes = 0;
  int behaviorPenalty = 0;
  int fatigueDurationMs = 0;
  int distractionDurationMs = 0;
  int drowsyWarnings = 0;
}

class SessionScoreAccumulator {
  SessionScoreAccumulator({
    required this.startedAt,
    this.config = const ScoringConfig(),
  });

  final DateTime startedAt;
  final ScoringConfig config;
  final Map<int, _MinuteAccumulator> _minutes = {};
  DateTime? _lastInferenceAt;

  int _indexOf(DateTime at) =>
      SessionRiskScorer.minuteIndexOf(startedAt, at, config.window);

  _MinuteAccumulator _at(DateTime at) =>
      _minutes.putIfAbsent(_indexOf(at), _MinuteAccumulator.new);

  void addInference(
    DateTime at, {
    required bool fatigue,
    required bool distraction,
  }) {
    final last = _lastInferenceAt;
    var covered =
        last == null ? config.nominalInferenceInterval : at.difference(last);
    if (covered.isNegative) covered = Duration.zero;
    if (covered > config.maximumInferenceCoverage) {
      covered = config.nominalInferenceInterval;
    }
    _lastInferenceAt = at;
    final m =
        _at(at)
          ..observedMs += covered.inMilliseconds
          ..valid += 1;
    if (fatigue) m.fatigue++;
    if (distraction) m.distraction++;
  }

  void addBlink(DateTime at) => _at(at).blinks++;

  void addDrowsyWarning(DateTime at) => _at(at).drowsyWarnings++;

  /// A confirmed, de-duplicated episode, at its start time.
  void addEpisode(String eventType, DateTime at) {
    final m = _at(at);
    switch (tryCategoryForEventType(eventType)) {
      case DetectionEventCategory.fatigue:
        m.fatigueEvents++;
      case DetectionEventCategory.distraction:
        m.distractionEvents++;
      case null:
        break;
    }
    if (eventType == 'yawn') m.yawns++;
    final weight = config.behaviorWeights[eventType];
    if (weight != null) {
      m.behaviorEpisodes++;
      m.behaviorPenalty += weight;
      _behaviorCounts[eventType] = (_behaviorCounts[eventType] ?? 0) + 1;
    }
  }

  final Map<String, int> _behaviorCounts = {};

  /// Spreads an ended episode's duration over the minutes it covered.
  void addEpisodeDuration(String eventType, DateTime at, int durationMs) {
    final category = tryCategoryForEventType(eventType);
    if (category == null || durationMs <= 0) return;
    var start = at;
    final end = at.add(Duration(milliseconds: durationMs));
    while (start.isBefore(end)) {
      final index = _indexOf(start);
      final windowEnd = startedAt.add(config.window * (index + 1));
      final sliceEnd = windowEnd.isBefore(end) ? windowEnd : end;
      final slice = sliceEnd.difference(start).inMilliseconds;
      if (slice <= 0) break;
      final m = _minutes.putIfAbsent(index, _MinuteAccumulator.new);
      if (category == DetectionEventCategory.fatigue) {
        m.fatigueDurationMs += slice;
      } else {
        m.distractionDurationMs += slice;
      }
      start = sliceEnd;
    }
  }

  /// Null until at least one minute has valid observed time.
  SessionRiskScore? result() {
    final minutes = <MinuteScore>[];
    for (final index in _minutes.keys.toList()..sort()) {
      final a = _minutes[index]!;
      final fatigueRatio = a.valid == 0 ? 0.0 : a.fatigue / a.valid;
      final distractionRatio = a.valid == 0 ? 0.0 : a.distraction / a.valid;
      final blinkRate =
          a.observedMs <= 0 ? 0.0 : a.blinks / (a.observedMs / 60000);
      final pf = ScoringConfig.penaltyFor(
        config.fatigueRatioTiers,
        fatigueRatio,
      );
      final pd = ScoringConfig.penaltyFor(
        config.distractionRatioTiers,
        distractionRatio,
      );
      final pb = ScoringConfig.penaltyFor(config.blinkRateTiers, blinkRate);
      final py = ScoringConfig.penaltyFor(
        config.yawnCountTiers,
        a.yawns.toDouble(),
      );
      final pw = a.drowsyWarnings > 0 ? config.drowsyWarningPenalty : 0;
      final score = (100 - pf - pd - pb - py - pw - a.behaviorPenalty).clamp(
        0,
        100,
      );
      minutes.add(
        MinuteScore(
          minuteIndex: index,
          observedMs: a.observedMs,
          validInferences: a.valid,
          fatigueInferences: a.fatigue,
          distractionInferences: a.distraction,
          blinkCount: a.blinks,
          yawnCount: a.yawns,
          fatigueEvents: a.fatigueEvents,
          distractionEvents: a.distractionEvents,
          behaviorEpisodes: a.behaviorEpisodes,
          fatigueDurationMs: a.fatigueDurationMs,
          distractionDurationMs: a.distractionDurationMs,
          fatiguePenalty: pf,
          distractionPenalty: pd,
          blinkPenalty: pb,
          yawnPenalty: py,
          behaviorPenalty: a.behaviorPenalty,
          score: score,
          drowsyWarnings: a.drowsyWarnings,
          drowsyPenalty: pw,
        ),
      );
    }
    return SessionRiskScorer.combine(
      minutes,
      textingEpisodes: _behaviorCounts['texting_phone'] ?? 0,
      turningEpisodes: _behaviorCounts['turning'] ?? 0,
      talkingEpisodes: _behaviorCounts['talking_phone'] ?? 0,
    );
  }
}

class SessionRiskScorer {
  const SessionRiskScorer._();

  /// Scoring window of [at]: 0 for the first minute after [startedAt].
  static int minuteIndexOf(DateTime startedAt, DateTime at, Duration window) {
    final ms = at.difference(startedAt).inMilliseconds;
    return ms <= 0 ? 0 : ms ~/ window.inMilliseconds;
  }

  /// Saved episodes grouped by the minute they started in (the minute that
  /// was charged for them), then by event type. Used to explain each
  /// minute's deductions; the stored minute penalties stay authoritative.
  static Map<int, Map<String, int>> episodesByMinute(
    DateTime startedAt,
    Iterable<(String eventType, DateTime at)> episodes, {
    ScoringConfig config = const ScoringConfig(),
  }) {
    final result = <int, Map<String, int>>{};
    for (final (type, at) in episodes) {
      final byType = result.putIfAbsent(
        minuteIndexOf(startedAt, at, config.window),
        () => <String, int>{},
      );
      byType[type] = (byType[type] ?? 0) + 1;
    }
    return result;
  }

  static SessionRiskScore? combine(
    List<MinuteScore> minutes, {
    int textingEpisodes = 0,
    int turningEpisodes = 0,
    int talkingEpisodes = 0,
  }) {
    final scored = minutes.where((m) => m.observedMs > 0).toList();
    final weight = scored.fold<int>(0, (sum, m) => sum + m.observedMs);
    if (weight <= 0) return null;
    double avg(int Function(MinuteScore) f) =>
        scored.fold<double>(0, (sum, m) => sum + f(m) * m.observedMs) / weight;
    int total(int Function(MinuteScore) f) =>
        minutes.fold<int>(0, (sum, m) => sum + f(m));
    final valid = total((m) => m.validInferences);
    return SessionRiskScore(
      score: avg((m) => m.score).round().clamp(0, 100),
      observedMs: weight,
      validInferences: valid,
      fatigueRatio: valid == 0 ? 0 : total((m) => m.fatigueInferences) / valid,
      distractionRatio:
          valid == 0 ? 0 : total((m) => m.distractionInferences) / valid,
      blinkCount: total((m) => m.blinkCount),
      yawnCount: total((m) => m.yawnCount),
      textingEpisodes: textingEpisodes,
      turningEpisodes: turningEpisodes,
      talkingEpisodes: talkingEpisodes,
      fatigueDurationMs: total((m) => m.fatigueDurationMs),
      distractionDurationMs: total((m) => m.distractionDurationMs),
      fatiguePenalty: avg((m) => m.fatiguePenalty),
      distractionPenalty: avg((m) => m.distractionPenalty),
      blinkPenalty: avg((m) => m.blinkPenalty),
      yawnPenalty: avg((m) => m.yawnPenalty),
      behaviorPenalty: avg((m) => m.behaviorPenalty),
      drowsyPenalty: avg((m) => m.drowsyPenalty),
      drowsyMinutes: scored.where((m) => m.drowsyPenalty > 0).length,
      minutes: List.unmodifiable(minutes),
    );
  }
}

class SessionRiskScoreMapping {
  const SessionRiskScoreMapping._();

  static const lowRiskMinimum = 70;
  static const mediumRiskMinimum = 40;

  static String labelForLevel(DriverRiskLevel level) => switch (level) {
    DriverRiskLevel.unknown => 'Unknown',
    DriverRiskLevel.low => 'Low',
    DriverRiskLevel.medium => 'Medium',
    DriverRiskLevel.high => 'High',
  };

  /// Safety score (higher = safer) to risk level.
  static String levelForSafetyScore(int? score) {
    if (score == null) return 'Unknown';
    if (score < 0 || score > 100) {
      throw RangeError.range(score, 0, 100, 'score');
    }
    if (score >= lowRiskMinimum) return 'Low';
    if (score >= mediumRiskMinimum) return 'Medium';
    return 'High';
  }
}

//  2. Lighting monitor

enum LightingIssue {
  tooDark('Too dark'),
  tooBright('Too bright');

  const LightingIssue(this.label);

  final String label;
}

class LightingMonitor {
  LightingMonitor({
    this.minimumBrightness = 35,
    this.maximumBrightness = 220,
    this.hold = defaultHold,
  });

  static const defaultHold = Duration(seconds: 2);
  final double minimumBrightness, maximumBrightness;
  final Duration hold;
  LightingIssue? _issue; // current state (null = usable light)
  LightingIssue? _seen; // state of the latest unbroken streak of frames
  DateTime? _since; // when that streak began
  LightingIssue? get issue => _issue;
  bool get paused => _issue != null;

  LightingIssue? update(double? brightness, DateTime at) {
    if (brightness == null || !brightness.isFinite) return _issue;
    final now =
        brightness < minimumBrightness
            ? LightingIssue.tooDark
            : brightness > maximumBrightness
            ? LightingIssue.tooBright
            : null;
    if (_since == null || now != _seen) {
      _seen = now;
      _since = at;
    }
    if (now != _issue && at.difference(_since!) >= hold) _issue = now;
    return _issue;
  }

  void reset() {
    _issue = _seen = null;
    _since = null;
  }
}

// 3. Temporal risk rules (eyes, nod, turn, blinks)

enum DriverRiskLevel { unknown, low, medium, high }

class TemporalRiskSnapshot {
  const TemporalRiskSnapshot({
    required this.inputUsable,
    required this.riskLevel,
    required this.consecutiveFrames,
    required this.eyeClosureDuration,
    required this.eyeClosureConfirmed,
    required this.eyeAspectRatio,
    required this.leftEyeAspectRatio,
    required this.rightEyeAspectRatio,
    required this.eyeClosureThreshold,
    required this.eyeClosurePercent,
    required this.eyeWindowCoverage,
    required this.headDeviationDuration,
    required this.drowsyEye,
    required this.lookingAway,
    required this.possibleNod,
    required this.nodThresholdExceeded,
    this.headYawDegrees,
    this.headPitchDegrees,
    required this.blinkCount,
    required this.sessionBlinkCount,
    required this.blinkFrequencyPerMinute,
    required this.blinkWindowCoverage,
    this.turnAngleRecent = false,
    this.nodAngleRecent = false,
    this.drowsyEyeConfidence,
    this.nodCycle,
    this.headDown = false,
    this.yawDeviation,
    this.pitchDeviation,
  });

  /// [turnAngleRecent] and [nodAngleRecent] survive a lost face, because a
  /// big head turn can push the face out of ML Kit's view.
  const TemporalRiskSnapshot.unavailable({
    this.turnAngleRecent = false,
    this.nodAngleRecent = false,
  }) : inputUsable = false,
       drowsyEyeConfidence = null,
       nodCycle = null,
       headDown = false,
       yawDeviation = null,
       pitchDeviation = null,
       riskLevel = DriverRiskLevel.unknown,
       consecutiveFrames = 0,
       eyeClosureDuration = Duration.zero,
       eyeClosureConfirmed = false,
       eyeAspectRatio = null,
       leftEyeAspectRatio = null,
       rightEyeAspectRatio = null,
       eyeClosureThreshold = null,
       eyeClosurePercent = null,
       eyeWindowCoverage = Duration.zero,
       headDeviationDuration = Duration.zero,
       drowsyEye = false,
       lookingAway = false,
       possibleNod = false,
       nodThresholdExceeded = false,
       headYawDegrees = null,
       headPitchDegrees = null,
       blinkCount = 0,
       sessionBlinkCount = 0,
       blinkFrequencyPerMinute = null,
       blinkWindowCoverage = Duration.zero;

  final bool inputUsable;
  final DriverRiskLevel riskLevel;
  final int consecutiveFrames;
  final Duration eyeClosureDuration;
  final bool eyeClosureConfirmed;
  final double? eyeAspectRatio;
  final double? leftEyeAspectRatio;
  final double? rightEyeAspectRatio;
  final double? eyeClosureThreshold;

  final double? eyeClosurePercent;
  final Duration eyeWindowCoverage;
  final Duration headDeviationDuration;
  final bool drowsyEye;

  final double? drowsyEyeConfidence;
  final bool lookingAway;
  final bool possibleNod;
  final bool nodThresholdExceeded;
  final double? headYawDegrees;
  final double? headPitchDegrees;
  final int blinkCount;
  final int sessionBlinkCount;
  final double? blinkFrequencyPerMinute;
  final Duration blinkWindowCoverage;

  final bool turnAngleRecent;
  final bool nodAngleRecent;
  final ({DateTime start, DateTime end})? nodCycle;
  final bool headDown;
  final double? yawDeviation;
  final double? pitchDeviation;
}

enum _NodPhase { unknown, neutral, descending, down, posture }

/// Applies the driver's supplied 20-consecutive-frame policy to live face
/// features. The trained behavior detector remains a separate model output.
class TemporalRiskRules {
  TemporalRiskRules({
    required this.calibration,
    FaceFeatureService faceFeatureService = const FaceFeatureService(),
    this.window = const Duration(seconds: 60),
    this.maximumSampleGap = defaultMaximumSampleGap,
    this.maximumModelAge = const Duration(milliseconds: 2500),
    this.requiredConsecutiveFrames = 20,
    this.maximumNaturalBlinkDuration = defaultMaximumNaturalBlinkDuration,
    this.yawDeviationThresholdDegrees = defaultYawThresholdDegrees,
    this.earlyNodThresholdDegrees = 15,
    this.nodThresholdDegrees = defaultNodThresholdDegrees,
    this.headDeviationPersistence = defaultHeadDeviationPersistence,
    this.nodPersistence = defaultNodPersistence,
    this.headPoseSmoothingAlpha = 0.35,
    this.headPoseConfirmWindow = defaultHeadPoseConfirmWindow,
    this.minimumEyeClosureDuration = defaultMinimumEyeClosureDuration,
    this.earOnlyEyeClosureDuration = defaultEarOnlyEyeClosureDuration,
    this.nodDownDegrees = defaultNodDownDegrees,
    this.nodNeutralDegrees = defaultNodNeutralDegrees,
    this.nodMaxDescent = defaultNodMaxDescent,
    this.nodMaxDown = defaultNodMaxDown,
    this.nodMaxGap = const Duration(seconds: 1),
  }) : _faceFeatureService = faceFeatureService;

  // Defaults shared with the Help & Safety Guide so its text matches.
  static const defaultMaximumSampleGap = Duration(milliseconds: 500);
  static const defaultMaximumNaturalBlinkDuration = Duration(
    milliseconds: 1200,
  );
  static const defaultYawThresholdDegrees = 29.0;
  static const defaultNodThresholdDegrees = 20.0;
  static const defaultHeadDeviationPersistence = Duration(milliseconds: 900);
  static const defaultNodPersistence = Duration(seconds: 1);
  static const defaultHeadPoseConfirmWindow = Duration(milliseconds: 2500);
  // 27 Nov 2026: 1 s -> 1.5 s, fewer false eye-closure warnings.
  static const defaultMinimumEyeClosureDuration = Duration(milliseconds: 1500);
  // 28 Nov 2026: ML Kit alone (no model drowsy_eye) needs a longer closure.
  static const defaultEarOnlyEyeClosureDuration = Duration(milliseconds: 2500);

  // Nod movement (24 Nov 2026): drop of at least 12 degrees below the
  // calibrated pitch within 1.2 s of leaving the forward pose, then back
  // within 6 degrees inside 3 s. Slower drops or longer holds are a
  // head-down posture, not a nod.
  static const defaultNodDownDegrees = 12.0;
  static const defaultNodNeutralDegrees = 6.0;
  static const defaultNodMaxDescent = Duration(milliseconds: 1200);
  static const defaultNodMaxDown = Duration(seconds: 3);

  final CalibrationResult calibration;
  final FaceFeatureService _faceFeatureService;
  final Duration window;
  final Duration maximumSampleGap;
  final Duration maximumModelAge;
  final int requiredConsecutiveFrames;
  final Duration maximumNaturalBlinkDuration;
  final double yawDeviationThresholdDegrees;
  final double earlyNodThresholdDegrees;
  final double nodThresholdDegrees;

  /// How long the head must stay turned before "looking away" counts.
  final Duration headDeviationPersistence;

  final Duration nodPersistence;
  final double headPoseSmoothingAlpha;

  /// How recently the head angle must have crossed its threshold for a model
  /// `nodding` / `turning` result to count (driver decision, 18 Nov 2026).
  final Duration headPoseConfirmWindow;
  final Duration minimumEyeClosureDuration;
  final Duration earOnlyEyeClosureDuration;

  /// Nod movement thresholds (see [defaultNodDownDegrees]).
  final double nodDownDegrees;
  final double nodNeutralDegrees;
  final Duration nodMaxDescent;
  final Duration nodMaxDown;

  /// A longer gap in face readings inside a nod cancels it.
  final Duration nodMaxGap;
  _NodPhase _nodPhase = _NodPhase.unknown;
  DateTime? _nodLeftNeutralAt;
  DateTime? _nodDownAt;
  // Downward pitch at the last forward reading before the nod (28 Nov 2026).
  double _nodStartDown = 0;
  DateTime? _nodLastSampleAt;
  DateTime? _lastNodCycleAt;
  DateTime? _lastTurnAngleAt;
  DateTime? _lastNodAngleAt;
  final List<_EyeInterval> _eyeIntervals = [];
  final List<_ObservedInterval> _observedIntervals = [];
  final List<DateTime> _completedBlinks = [];
  int _sessionBlinkCount = 0;

  DateTime? _lastAt;
  double? _smoothedYaw;
  double? _smoothedPitch;
  BehaviourDetectionSnapshot? _lastCompletedModelResult;
  String? _lastConditionKey;
  int _consecutiveFrames = 0;
  Duration _eyeClosureDuration = Duration.zero;
  Duration _headDeviationDuration = Duration.zero;
  Duration _turnDuration = Duration.zero;
  Duration _nodDuration = Duration.zero;
  bool _wasTurned = false;
  bool _wasNodding = false;
  bool? _eyesClosed;
  DateTime? _blinkStartedAt;
  TemporalRiskSnapshot _snapshot = const TemporalRiskSnapshot.unavailable();

  TemporalRiskSnapshot get snapshot => _snapshot;
  int get sessionBlinkCount => _sessionBlinkCount;

  TemporalRiskSnapshot update(
    FacePlacementSnapshot placement, {
    BehaviourDetectionSnapshot behaviour = BehaviourDetectionSnapshot.waiting,
    DateTime? timestamp,
    bool driverSelected = false,
    FaceObservation? driverFace,
  }) {
    final at = timestamp ?? DateTime.now();
    // With driver selection (24 Nov 2026) only the selected driver's face is
    // measured, so passengers in view never change the readings.
    final face =
        driverSelected
            ? driverFace
            : placement.status == FacePlacementStatus.visible &&
                placement.faces.length == 1
            ? placement.faces.single
            : null;
    final features = _faceFeatureService.extract(face);
    final ear = features.averageEar;
    final mar = features.mouthOpenRatio;
    final yaw = features.yaw;
    final pitch = features.pitch;

    if (!features.faceDetected ||
        ear == null ||
        mar == null ||
        yaw == null ||
        pitch == null) {
      _breakContinuity();
      _snapshot = TemporalRiskSnapshot.unavailable(
        turnAngleRecent: _recent(_lastTurnAngleAt, at),
        nodAngleRecent: _recent(_lastNodAngleAt, at),
      );
      return _snapshot;
    }

    final lastObservedAt = _lastAt;
    final sampleGap =
        lastObservedAt == null ? null : at.difference(lastObservedAt);
    final continuousSample =
        sampleGap != null &&
        !sampleGap.isNegative &&
        sampleGap > Duration.zero &&
        sampleGap <= maximumSampleGap;
    if (!continuousSample) {
      _smoothedYaw = null;
      _smoothedPitch = null;
    }
    final smoothedYaw = _smoothAngle(_smoothedYaw, yaw);
    final smoothedPitch = _smoothAngle(_smoothedPitch, pitch);
    _smoothedYaw = smoothedYaw;
    _smoothedPitch = smoothedPitch;
    final signedYawDeviation = smoothedYaw - calibration.baseline.averageYaw;
    final yawDeviation = signedYawDeviation.abs();
    // ML Kit Euler X is positive when the face looks upward, so a downward
    // nod is a decrease relative to the driver's calibrated forward pose.
    final downwardPitchDeviation =
        calibration.baseline.averagePitch - smoothedPitch;
    // Turning needs the yaw to be the main movement, so looking down (which
    // also moves Euler Y a little) is not read as turning (24 Nov 2026).
    final lookingAwayCandidate =
        yawDeviation > yawDeviationThresholdDegrees &&
        yawDeviation >= downwardPitchDeviation.abs();
    final earlyNodCandidate = downwardPitchDeviation > earlyNodThresholdDegrees;
    final headDeviationCandidate = lookingAwayCandidate || earlyNodCandidate;
    if (lookingAwayCandidate) _lastTurnAngleAt = at;
    // Raw pitch for the nod movement: smoothing would flatten a quick nod.
    final nodCycle = _updateNod(
      at,
      calibration.baseline.averagePitch - pitch,
      (yaw - calibration.baseline.averageYaw).abs(),
    );

    if (_isCompletedModelResult(behaviour)) {
      _lastCompletedModelResult = behaviour;
    }
    final currentModel = _freshModelResult(at);
    final fatigueModelCue = _hasFatigueDetection(currentModel);
    final modelStateKnown = currentModel != null;
    final personalEyeClosureThreshold =
        calibration.thresholds.eyeClosureThreshold;
    final previousAt = _lastAt;
    final elapsedSincePrevious =
        previousAt == null ? Duration.zero : at.difference(previousAt);
    final continuousEyeSample =
        previousAt != null &&
        !elapsedSincePrevious.isNegative &&
        elapsedSincePrevious > Duration.zero &&
        elapsedSincePrevious <= maximumSampleGap;

    final nextEyeClosureDuration =
        ear <= personalEyeClosureThreshold &&
                continuousEyeSample &&
                _eyesClosed == true
            ? _eyeClosureDuration + elapsedSincePrevious
            : Duration.zero;

    final eyeClosureConfirmed =
        ear <= personalEyeClosureThreshold &&
        nextEyeClosureDuration >= minimumEyeClosureDuration;
    final earOnlyClosure =
        ear <= personalEyeClosureThreshold &&
        nextEyeClosureDuration >= earOnlyEyeClosureDuration;
    final drowsyEye =
        (_hasDrowsyEyeDetection(currentModel) && eyeClosureConfirmed) ||
        earOnlyClosure;
    final severe = (ear < 0.12 && drowsyEye) || mar > 0.50;
    final indicators = <String>[];
    if (drowsyEye) indicators.add('eyes');
    if (mar >= 0.35 && mar <= 0.50) indicators.add('mouth');
    if (fatigueModelCue) indicators.add('modelFatigue');

    final isNormal =
        ear > personalEyeClosureThreshold &&
        mar < 0.20 &&
        !_hasDrowsyEyeDetection(currentModel) &&
        !headDeviationCandidate;
    final conditionKey =
        severe
            ? 'severe'
            : indicators.isNotEmpty
            ? indicators.join('+')
            : isNormal
            ? 'clear'
            : 'unclassified';
    _updateBlinkState(
      ear: ear,
      threshold: calibration.thresholds.blinkThreshold,
      at: at,
      previousAt: previousAt,
    );
    if (previousAt != null) {
      final elapsed = at.difference(previousAt);
      if (!elapsed.isNegative &&
          elapsed > Duration.zero &&
          elapsed <= maximumSampleGap) {
        _observedIntervals.add(_ObservedInterval(previousAt, at));
      }
    }
    if (previousAt != null) {
      final elapsed = at.difference(previousAt);
      if (!elapsed.isNegative && elapsed <= maximumSampleGap) {
        _consecutiveFrames =
            conditionKey == _lastConditionKey ? _consecutiveFrames + 1 : 1;
        _eyeClosureDuration = nextEyeClosureDuration;
        _headDeviationDuration =
            headDeviationCandidate
                ? _headDeviationDuration + elapsed
                : Duration.zero;
        // Each timer starts at the first reading past its angle.
        _turnDuration =
            lookingAwayCandidate && _wasTurned
                ? _turnDuration + elapsed
                : Duration.zero;
        _nodDuration =
            earlyNodCandidate && _wasNodding
                ? _nodDuration + elapsed
                : Duration.zero;
        _addEyeInterval(previousAt, at, ear <= personalEyeClosureThreshold);
      } else {
        _eyeIntervals.clear();
        _eyeClosureDuration = Duration.zero;
        _headDeviationDuration = Duration.zero;
        _turnDuration = Duration.zero;
        _nodDuration = Duration.zero;
        _consecutiveFrames = 1;
      }
    } else {
      _consecutiveFrames = 1;
    }

    _wasTurned = lookingAwayCandidate;
    _wasNodding = earlyNodCandidate;
    final lookingAway =
        lookingAwayCandidate && _turnDuration >= headDeviationPersistence;
    // possibleNod: the head is in the down part of a nod movement.
    // nodThresholdExceeded: a nod was completed in the last 1.5 s (Head tile).
    final possibleNod = _nodPhase == _NodPhase.down;
    final lastCycle = _lastNodCycleAt;
    final nodThresholdExceeded =
        lastCycle != null &&
        at.difference(lastCycle) <= const Duration(milliseconds: 1500);
    if (lookingAway) indicators.add('lookingAway');
    if (possibleNod) indicators.add('possibleNod');

    _lastAt = at;
    _lastConditionKey = conditionKey;
    _pruneEyeIntervals(at);
    _pruneObservedIntervals(at);
    _pruneBlinks(at);
    final eyeWindow = _eyeClosureMetrics(at);
    final blinkCoverage = _observedCoverage(at);
    final blinkCount = _completedBlinks.length;
    final blinkFrequencyPerMinute =
        blinkCoverage > Duration.zero
            ? blinkCount *
                Duration.secondsPerMinute /
                (blinkCoverage.inMicroseconds / Duration.microsecondsPerSecond)
            : null;
    final level = _riskLevel(
      severe: severe,
      indicatorCount: indicators.length,
      isNormal: isNormal,
      modelStateKnown: modelStateKnown,
    );
    _snapshot = TemporalRiskSnapshot(
      inputUsable: true,
      riskLevel: level,
      consecutiveFrames: _consecutiveFrames,
      eyeClosureDuration: _eyeClosureDuration,
      eyeClosureConfirmed: eyeClosureConfirmed,
      eyeAspectRatio: ear,
      leftEyeAspectRatio: features.leftEar,
      rightEyeAspectRatio: features.rightEar,
      eyeClosureThreshold: personalEyeClosureThreshold,
      eyeClosurePercent: eyeWindow.fraction,
      eyeWindowCoverage: eyeWindow.coverage,
      headDeviationDuration: _headDeviationDuration,
      drowsyEye: drowsyEye,
      drowsyEyeConfidence:
          drowsyEye ? _drowsyEyeConfidence(currentModel) : null,
      lookingAway: lookingAway,
      possibleNod: possibleNod,
      nodThresholdExceeded: nodThresholdExceeded,
      headYawDegrees: features.yaw,
      headPitchDegrees: features.pitch,
      blinkCount: blinkCount,
      sessionBlinkCount: _sessionBlinkCount,
      blinkFrequencyPerMinute: blinkFrequencyPerMinute,
      blinkWindowCoverage: blinkCoverage,
      turnAngleRecent: _recent(_lastTurnAngleAt, at),
      nodAngleRecent: _recent(_lastNodAngleAt, at),
      nodCycle: nodCycle,
      headDown:
          _nodPhase == _NodPhase.posture &&
          calibration.baseline.averagePitch - pitch >= nodDownDegrees,
      yawDeviation: signedYawDeviation,
      pitchDeviation: downwardPitchDeviation,
    );
    return _snapshot;
  }

  /// Nod movement state machine on the raw downward pitch deviation [down]
  /// (degrees below the calibrated forward pose). Returns the nod when the
  /// head comes back up.
  ({DateTime start, DateTime end})? _updateNod(
    DateTime at,
    double down,
    double yawDeviation,
  ) {
    final last = _nodLastSampleAt;
    _nodLastSampleAt = at;
    // 28 Nov 2026: a deep nod can hide the face from ML Kit for a moment.
    // While the head is down, a gap does not cancel the nod as long as the
    // head is back within [nodMaxDown] (3 s) of going down.
    final downGapAllowed =
        _nodPhase == _NodPhase.down && at.difference(_nodDownAt!) <= nodMaxDown;
    if (last != null && at.difference(last) > nodMaxGap && !downGapAllowed) {
      _nodDebug('cancelled: gap ${at.difference(last).inMilliseconds} ms');
      _nodPhase = _NodPhase.unknown;
    }
    // A clearly turned head is a turn, not a nod.
    if (yawDeviation > yawDeviationThresholdDegrees) {
      if (_nodPhase == _NodPhase.down) {
        _nodDebug('cancelled: yaw ${yawDeviation.toStringAsFixed(1)}');
      }
      _nodPhase = _NodPhase.unknown;
      return null;
    }
    switch (_nodPhase) {
      case _NodPhase.unknown:
      case _NodPhase.posture:
        if (down < nodNeutralDegrees) {
          _nodPhase = _NodPhase.neutral;
          _nodStartDown = down;
        }
        _nodLeftNeutralAt = at;
        return null;
      case _NodPhase.neutral:
        if (down < nodNeutralDegrees) {
          _nodLeftNeutralAt = at;
          _nodStartDown = down;
          return null;
        }
        // _nodLeftNeutralAt is the last forward reading.
        _nodPhase = _NodPhase.descending;
        if (down >= nodDownDegrees) _enterDown(at);
        return null;
      case _NodPhase.descending:
        if (down < nodNeutralDegrees) {
          _nodPhase = _NodPhase.neutral;
          _nodLeftNeutralAt = at;
          _nodStartDown = down;
        } else if (at.difference(_nodLeftNeutralAt!) > nodMaxDescent) {
          _nodDebug('not a nod: slow drop');
          _nodPhase = _NodPhase.posture; // slow drift down: not a nod
        } else if (down >= nodDownDegrees) {
          _enterDown(at);
        }
        return null;
      case _NodPhase.down:
        // Back up: within 6 degrees of the calibrated pose, or of where the
        // nod started (28 Nov 2026; ML Kit pitch is a few degrees noisy).
        final backUp =
            down < nodNeutralDegrees ||
            down <= _nodStartDown + nodNeutralDegrees;
        if (backUp) {
          _nodDebug('nod: back up at ${down.toStringAsFixed(1)} deg');
          _nodPhase = _NodPhase.neutral;
          _nodStartDown = down;
          final start = _nodLeftNeutralAt!;
          _nodLeftNeutralAt = at;
          _lastNodCycleAt = at;
          _lastNodAngleAt = at;
          return (start: start, end: at);
        }
        if (at.difference(_nodDownAt!) > nodMaxDown) {
          _nodDebug('not a nod: down > 3 s (now ${down.toStringAsFixed(1)})');
          _nodPhase = _NodPhase.posture; // stayed down: posture, not a nod
        } else {
          _lastNodAngleAt = at;
        }
        return null;
    }
  }

  // Debug builds only: why a nod was or was not counted (28 Nov 2026).
  void _nodDebug(String message) {
    if (kDebugMode) debugPrint('[Nod] $message');
  }

  void _enterDown(DateTime at) {
    _nodDebug('head down');
    _nodPhase = _NodPhase.down;
    _nodDownAt = at;
    _lastNodAngleAt = at;
  }

  bool _recent(DateTime? seenAt, DateTime now) {
    if (seenAt == null) return false;
    final age = now.difference(seenAt);
    return !age.isNegative && age <= headPoseConfirmWindow;
  }

  double _smoothAngle(double? previous, double current) =>
      previous == null
          ? current
          : previous + headPoseSmoothingAlpha * (current - previous);

  DriverRiskLevel _riskLevel({
    required bool severe,
    required int indicatorCount,
    required bool isNormal,
    required bool modelStateKnown,
  }) {
    if (severe) return DriverRiskLevel.high;
    if (_consecutiveFrames < requiredConsecutiveFrames) {
      return DriverRiskLevel.unknown;
    }
    if (indicatorCount >= 2) return DriverRiskLevel.high;
    if (indicatorCount == 1) return DriverRiskLevel.medium;
    return isNormal && modelStateKnown
        ? DriverRiskLevel.low
        : DriverRiskLevel.unknown;
  }

  bool _isCompletedModelResult(BehaviourDetectionSnapshot snapshot) =>
      (snapshot.status == BehaviourDetectionStatus.noDetections ||
          snapshot.status == BehaviourDetectionStatus.detections) &&
      snapshot.updatedAt != null;

  BehaviourDetectionSnapshot? _freshModelResult(DateTime now) {
    final result = _lastCompletedModelResult;
    final updatedAt = result?.updatedAt;
    if (result == null || updatedAt == null) return null;
    final age = now.difference(updatedAt);
    if (age.isNegative || age > maximumModelAge) return null;
    return result;
  }

  bool _hasFatigueDetection(BehaviourDetectionSnapshot? snapshot) {
    if (snapshot == null ||
        snapshot.status != BehaviourDetectionStatus.detections) {
      return false;
    }
    const fatigueClasses = {'yawn', 'nodding'};
    return snapshot.detections.any(
      (detection) => fatigueClasses.contains(
        detection.className.toLowerCase().replaceAll(RegExp(r'[^a-z]'), ''),
      ),
    );
  }

  double? _drowsyEyeConfidence(BehaviourDetectionSnapshot? snapshot) {
    double? best;
    for (final d in snapshot?.detections ?? const <BehaviourDetection>[]) {
      if (d.className.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '') ==
              'drowsyeye' &&
          (best == null || d.confidence > best)) {
        best = d.confidence;
      }
    }
    return best;
  }

  bool _hasDrowsyEyeDetection(BehaviourDetectionSnapshot? snapshot) {
    if (snapshot == null ||
        snapshot.status != BehaviourDetectionStatus.detections) {
      return false;
    }
    return snapshot.detections.any(
      (detection) =>
          detection.className.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '') ==
          'drowsyeye',
    );
  }

  void reset() {
    _eyeIntervals.clear();
    _observedIntervals.clear();
    _completedBlinks.clear();
    _sessionBlinkCount = 0;
    _lastCompletedModelResult = null;
    _lastTurnAngleAt = null;
    _lastNodAngleAt = null;
    _lastNodCycleAt = null;
    _breakContinuity();
    _snapshot = const TemporalRiskSnapshot.unavailable();
  }

  void _updateBlinkState({
    required double ear,
    required double threshold,
    required DateTime at,
    required DateTime? previousAt,
  }) {
    final elapsed = previousAt == null ? null : at.difference(previousAt);
    final continuous =
        elapsed != null &&
        !elapsed.isNegative &&
        elapsed > Duration.zero &&
        elapsed <= maximumSampleGap;
    final eyesClosed = ear <= threshold;

    // A new or interrupted observation cannot establish when a closure began.
    if (!continuous) {
      _eyesClosed = eyesClosed;
      _blinkStartedAt = null;
      return;
    }

    if (_eyesClosed == false && eyesClosed) {
      _blinkStartedAt = at;
    } else if (_eyesClosed == true && !eyesClosed) {
      final startedAt = _blinkStartedAt;
      if (startedAt != null) {
        final duration = at.difference(startedAt);
        if (!duration.isNegative &&
            duration > Duration.zero &&
            duration <= maximumNaturalBlinkDuration) {
          _completedBlinks.add(at);
          _sessionBlinkCount++;
        }
      }
      _blinkStartedAt = null;
    }
    _eyesClosed = eyesClosed;
  }

  void _pruneBlinks(DateTime now) {
    final cutoff = now.subtract(window);
    _completedBlinks.removeWhere((at) => !at.isAfter(cutoff));
  }

  void _pruneObservedIntervals(DateTime now) {
    final cutoff = now.subtract(window);
    _observedIntervals.removeWhere((interval) => !interval.end.isAfter(cutoff));
  }

  Duration _observedCoverage(DateTime now) {
    final cutoff = now.subtract(window);
    var microseconds = 0;
    for (final interval in _observedIntervals) {
      final start = interval.start.isBefore(cutoff) ? cutoff : interval.start;
      final end = interval.end.isAfter(now) ? now : interval.end;
      final duration = end.difference(start).inMicroseconds;
      if (duration > 0) microseconds += duration;
    }
    return Duration(microseconds: microseconds);
  }

  void _addEyeInterval(DateTime start, DateTime end, bool closed) {
    if (end.isAfter(start)) {
      _eyeIntervals.add(_EyeInterval(start, end, closed));
    }
  }

  void _pruneEyeIntervals(DateTime now) {
    final cutoff = now.subtract(window);
    _eyeIntervals.removeWhere((interval) => !interval.end.isAfter(cutoff));
  }

  _EyeWindowMetrics _eyeClosureMetrics(DateTime now) {
    final cutoff = now.subtract(window);
    var validMicroseconds = 0;
    var closedMicroseconds = 0;
    for (final interval in _eyeIntervals) {
      final start = interval.start.isBefore(cutoff) ? cutoff : interval.start;
      final end = interval.end.isAfter(now) ? now : interval.end;
      final duration = end.difference(start).inMicroseconds;
      if (duration <= 0) continue;
      validMicroseconds += duration;
      if (interval.closed) closedMicroseconds += duration;
    }
    final coverage = Duration(microseconds: validMicroseconds);
    if (coverage < window) return _EyeWindowMetrics(null, coverage);
    return _EyeWindowMetrics(
      math
          .max(0, math.min(1, closedMicroseconds / validMicroseconds))
          .toDouble(),
      coverage,
    );
  }

  void _breakContinuity() {
    _lastAt = null;
    _smoothedYaw = null;
    _smoothedPitch = null;
    _lastConditionKey = null;
    _eyesClosed = null;
    _blinkStartedAt = null;
    _consecutiveFrames = 0;
    _eyeClosureDuration = Duration.zero;
    _headDeviationDuration = Duration.zero;
    _turnDuration = Duration.zero;
    _nodDuration = Duration.zero;
    _wasTurned = false;
    _wasNodding = false;
    _nodPhase = _NodPhase.unknown;
    _nodLastSampleAt = null;
  }
}

class _EyeInterval {
  const _EyeInterval(this.start, this.end, this.closed);

  final DateTime start;
  final DateTime end;
  final bool closed;
}

class _ObservedInterval {
  const _ObservedInterval(this.start, this.end);

  final DateTime start;
  final DateTime end;
}

class _EyeWindowMetrics {
  const _EyeWindowMetrics(this.fraction, this.coverage);

  final double? fraction;
  final Duration coverage;
}
