// CSV export of saved sessions (real or demo): one CSV per table, columns
// match the SQLite tables. Real data leaves the app only when the driver
// picks a save location in Android's "Save as" screen (docs/09).
// 1 Export types · 2 Build the CSV files · 3 Save as a .zip (Android)

import 'package:flutter/services.dart';

import '../features/detection.dart';
import '../features/driver_tracking.dart';
import '../features/working_status.dart';
import '../features/risk_rules.dart';
import '../models/analytics_records.dart';
import '../models/detection_event.dart';
import '../models/session_record.dart';

// ── 1. Export types ──────────────────────────────────────────────────────────

/// One session with everything saved for it. Score and model speed are
/// null for sessions saved before they were recorded.
class ExportSession {
  const ExportSession({
    required this.id,
    required this.label,
    required this.record,
    this.events = const [],
    this.alerts = const [],
    this.contexts = const [],
    this.score,
    this.performance,
  });

  final int id;

  /// Session title (real data) or driving profile (demo data).
  final String label;
  final SessionRecord record;
  final List<DetectionEvent> events;
  final List<AlertRecord> alerts;
  final List<ContextSegment> contexts;
  final SessionRiskScore? score;
  final InferencePerformanceSummary? performance;
}

// ── 2. Build the CSV files ───────────────────────────────────────────────────

String _csv(List<String> header, Iterable<List<Object?>> rows) {
  String cell(Object? v) {
    if (v == null) return '';
    final s = v is double ? v.toStringAsFixed(4) : '$v';
    return s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  return '${[header.join(','), for (final r in rows) r.map(cell).join(',')].join('\n')}\n';
}

int _count(ExportSession s, DetectionEventCategory c) =>
    s.events.where((e) => tryCategoryForEventType(e.eventType) == c).length;

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// One CSV per table, keyed by file name. [labelColumn] names the
/// [ExportSession.label] column ("title" for real data, "profile" for demo).
Map<String, String> sessionsCsv(
  List<ExportSession> sessions, {
  String labelColumn = 'title',
  List<WorkPeriod>? workPeriods,
}) => {
  'sessions.csv': _csv(
    [
      'session_id',
      labelColumn,
      'started_at',
      'weekday',
      'duration_seconds',
      'coverage_percent',
      'risk_score_at_end',
      'risk_level_at_end',
      'face_analysis',
      'working',
      'working_source',
      'fatigue_events',
      'distraction_events',
      'alerts',
      'summary',
    ],
    [
      for (final s in sessions)
        [
          s.id,
          s.label,
          s.record.startedAt.toIso8601String(),
          _weekdays[s.record.startedAt.weekday - 1],
          s.record.durationSeconds,
          s.record.coveragePercent,
          s.record.riskScoreAtEnd,
          s.record.riskLevelAtEnd,
          s.record.faceAnalysis ? 1 : 0,
          switch (s.record.working) {
            null => null,
            final w => w ? 1 : 0,
          },
          s.record.workingSource,
          _count(s, DetectionEventCategory.fatigue),
          _count(s, DetectionEventCategory.distraction),
          s.alerts.length,
          s.record.summary,
        ],
    ],
  ),
  'detection_events.csv': _csv(
    [
      'session_id',
      'event_type',
      'category',
      'detected_at',
      'confidence',
      'duration_ms',
      'passenger_context',
    ],
    [
      for (final s in sessions)
        for (final e in s.events)
          [
            s.id,
            e.eventType,
            tryCategoryForEventType(e.eventType)?.name,
            e.detectedAt.toIso8601String(),
            e.confidence,
            e.durationMs,
            e.passengerContext,
          ],
    ],
  ),
  if (workPeriods != null)
    'work_periods.csv': _csv(
      ['started_at', 'ended_at', 'source'],
      [
        for (final w in workPeriods)
          [
            w.startedAt.toIso8601String(),
            w.endedAt?.toIso8601String(),
            w.source.wireName,
          ],
      ],
    ),
  'context_segments.csv': _csv(
    [
      'session_id',
      'started_at',
      'ended_at',
      'passenger_status',
      'visible_passengers',
      'driver_tracking',
      'calibration_status',
      'valid_ms',
    ],
    [
      for (final s in sessions)
        for (final c in s.contexts)
          [
            s.id,
            c.startedAt.toIso8601String(),
            c.endedAt.toIso8601String(),
            c.context.passengerStatus.wireName,
            c.context.visiblePassengers,
            c.context.driverTracked ? 'tracked' : 'unavailable',
            c.context.calibration,
            c.validMs,
          ],
    ],
  ),
  'score_minutes.csv': _csv(
    [
      'session_id',
      'minute_index',
      'observed_ms',
      'valid_inferences',
      'fatigue_inferences',
      'distraction_inferences',
      'blink_count',
      'yawn_count',
      'fatigue_events',
      'distraction_events',
      'behavior_episodes',
      'fatigue_duration_ms',
      'distraction_duration_ms',
      'fatigue_penalty',
      'distraction_penalty',
      'blink_penalty',
      'yawn_penalty',
      'behavior_penalty',
      'drowsy_warnings',
      'drowsy_penalty',
      'score',
    ],
    [
      for (final s in sessions)
        for (final m in s.score?.minutes ?? const <MinuteScore>[])
          [
            s.id,
            m.minuteIndex,
            m.observedMs,
            m.validInferences,
            m.fatigueInferences,
            m.distractionInferences,
            m.blinkCount,
            m.yawnCount,
            m.fatigueEvents,
            m.distractionEvents,
            m.behaviorEpisodes,
            m.fatigueDurationMs,
            m.distractionDurationMs,
            m.fatiguePenalty,
            m.distractionPenalty,
            m.blinkPenalty,
            m.yawnPenalty,
            m.behaviorPenalty,
            m.drowsyWarnings,
            m.drowsyPenalty,
            m.score,
          ],
    ],
  ),
  'score_breakdown.csv': _csv(
    [
      'session_id',
      'score',
      'observed_ms',
      'valid_inferences',
      'fatigue_ratio',
      'distraction_ratio',
      'blink_count',
      'yawn_count',
      'texting_episodes',
      'turning_episodes',
      'talking_episodes',
      'fatigue_penalty',
      'distraction_penalty',
      'blink_penalty',
      'yawn_penalty',
      'behavior_penalty',
      'drowsy_penalty',
      'drowsy_minutes',
    ],
    [
      for (final s in sessions)
        if (s.score case final b?)
          [
            s.id,
            b.score,
            b.observedMs,
            b.validInferences,
            b.fatigueRatio,
            b.distractionRatio,
            b.blinkCount,
            b.yawnCount,
            b.textingEpisodes,
            b.turningEpisodes,
            b.talkingEpisodes,
            b.fatiguePenalty,
            b.distractionPenalty,
            b.blinkPenalty,
            b.yawnPenalty,
            b.behaviorPenalty,
            b.drowsyPenalty,
            b.drowsyMinutes,
          ],
    ],
  ),
  'alert_events.csv': _csv(
    [
      'session_id',
      'alerted_at',
      'category',
      'event_type',
      'urgent',
      'sound_played',
      'vibration_played',
      'delivered',
    ],
    [
      for (final s in sessions)
        for (final a in s.alerts)
          [
            s.id,
            a.alertedAt.toIso8601String(),
            a.category,
            a.eventType,
            a.urgent ? 1 : 0,
            a.soundPlayed ? 1 : 0,
            a.vibrationPlayed ? 1 : 0,
            a.delivered ? 1 : 0,
          ],
    ],
  ),
  'model_performance.csv': _csv(
    [
      'session_id',
      'model_id',
      'inference_count',
      'mean_ms',
      'p50_ms',
      'p95_ms',
      'min_ms',
      'max_ms',
      'mean_encode_ms',
    ],
    [
      for (final s in sessions)
        if (s.performance case final p?)
          [
            s.id,
            p.modelId,
            p.inferenceCount,
            p.meanMs,
            p.p50Ms,
            p.p95Ms,
            p.minMs,
            p.maxMs,
            p.meanEncodeMs,
          ],
    ],
  ),
};

// ── 3. Save as a .zip (Android) ──────────────────────────────────────────────

/// Opens Android's "Save as" screen and writes [files] into one .zip at the
/// place the driver picks. No storage permission is needed. Returns false
/// when the driver cancels.
class DataExportService {
  DataExportService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('roadaware/export');

  final MethodChannel _channel;

  Future<bool> saveZip(String fileName, Map<String, String> files) async =>
      await _channel.invokeMethod<bool>('saveZip', {
        'fileName': fileName,
        'files': files,
      }) ??
      false;
}
