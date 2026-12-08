import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/detection_event.dart';
import '../models/session_record.dart';
import 'detection.dart';
import 'risk_rules.dart';

// Recommendations and per-session charts (History, Session Summary).
// Recommendations: types + rule-based tips
enum RecommendationSource { rules, llm }

class DrivingRecommendation {
  const DrivingRecommendation({required this.title, required this.detail});

  final String title;
  final String detail;
}

class RecommendationResult {
  const RecommendationResult({
    required this.recommendations,
    required this.source,
  });

  final List<DrivingRecommendation> recommendations;
  final RecommendationSource source;
}

/// A previous session used only for comparison. Totals only.
class RecentSessionStats {
  const RecentSessionStats({
    required this.safetyScore,
    required this.durationMinutes,
    required this.fatigueCount,
    required this.distractionCount,
  });

  final int? safetyScore;
  final int durationMinutes;
  final int fatigueCount;
  final int distractionCount;
}

class RecommendationRequest {
  const RecommendationRequest({
    required this.durationSeconds,
    required this.safetyScore,
    required this.fatigueCount,
    required this.distractionCount,
    required this.eventsByType,
    required this.fatigueFirstHalf,
    required this.fatigueSecondHalf,
    this.penalties,
    this.recentSessions = const [],
    this.findings = const [],
  });

  final int durationSeconds;
  final int? safetyScore;
  final int fatigueCount;
  final int distractionCount;
  final Map<String, int> eventsByType;
  final int fatigueFirstHalf;
  final int fatigueSecondHalf;
  final Map<String, int>? penalties;

  /// Up to five earlier sessions, most recent first.
  final List<RecentSessionStats> recentSessions;
  final List<({String title, String detail, String evidence})> findings;
  String get riskLevel =>
      SessionRiskScoreMapping.levelForSafetyScore(safetyScore);
  int countOf(Iterable<String> eventTypes) =>
      eventTypes.fold(0, (sum, type) => sum + (eventsByType[type] ?? 0));

  /// Mean safety score of the scored [recentSessions] and how many there are.
  ({double average, int count})? get recentAverage {
    final scores = recentSessions.map((s) => s.safetyScore).whereType<int>();
    if (scores.isEmpty) return null;
    return (
      average: scores.reduce((a, b) => a + b) / scores.length,
      count: scores.length,
    );
  }
}

class RecommendationException implements Exception {
  const RecommendationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Offline, deterministic tips derived from the session totals (at most 4).
/// Wording is advisory prototype guidance, not an approved safety rule.

List<DrivingRecommendation> ruleBasedRecommendations(
  RecommendationRequest request,
) {
  DrivingRecommendation tip(String title, String detail) =>
      DrivingRecommendation(title: title, detail: detail);
  final score = request.safetyScore;
  if (score == null) {
    return [
      tip(
        'Not enough data to score',
        'No valid detections were scored. Check camera placement and '
            'lighting before your next session.',
      ),
    ];
  }

  String episodes(int n) => '$n episode${n == 1 ? '' : 's'}';
  final fatigue = request.countOf(const ['drowsy_eye', 'yawn', 'nodding']);
  final later = request.fatigueSecondHalf;
  final phone = request.countOf(const ['talking_phone', 'texting_phone']);
  final lookingAway = request.countOf(const ['turning']);
  final other = request.countOf(const ['eating_drinking', 'hair_and_makeup']);
  final recent = request.recentAverage;
  final difference = recent == null ? 0.0 : score - recent.average;

  final tips = [
    if (request.riskLevel == 'High')
      tip(
        'Rest before your next trip',
        'Your safety score was $score/100 (high risk). Take a proper '
            'break before driving again.',
      ),
    if (later >= 2 && later > request.fatigueFirstHalf)
      tip(
        'Tiredness built up later on',
        '$later of ${request.fatigueCount} fatigue episodes came in the '
            'second half. Plan a rest stop earlier on similar trips.',
      )
    else if (fatigue > 0)
      tip(
        'Watch for tiredness',
        '${episodes(fatigue)} of drowsy eyes, yawning or nodding were '
            'recorded. Short, regular breaks help.',
      ),
    if (phone > 0)
      tip(
        'Keep the phone out of reach',
        '${episodes(phone)} of phone use were recorded. Mount the '
            'phone and leave calls and messages until you stop.',
      ),
    if (lookingAway > 0)
      tip(
        'Keep your eyes on the road',
        'Looking away was recorded '
            '${lookingAway == 1 ? 'once' : '$lookingAway times'}. Keep mirror '
            'and passenger checks brief.',
      ),
    if (other > 0)
      tip(
        'Save other tasks for stops',
        '${episodes(other)} of eating, drinking or grooming '
            'were recorded while monitoring.',
      ),
    if (recent != null && difference.abs() >= 10)
      tip(
        '${difference > 0 ? 'Better' : 'Lower'} than your recent sessions',
        'This score of $score compares with an average of '
            '${recent.average.round()} over your last ${recent.count} '
            'scored session${recent.count == 1 ? '' : 's'}.',
      ),
  ];

  if (request.findings.isNotEmpty) {
    final titles = <String>{};
    return [
      for (final f in request.findings)
        tip(f.title, '${f.detail} (${f.evidence})'),
      ...tips,
    ].where((t) => titles.add(t.title)).take(4).toList();
  }
  if (tips.isEmpty) {
    return [
      tip(
        'Steady session',
        'Your safety score was $score/100 with no notable fatigue or '
            'distraction pattern. Keep taking regular breaks.',
      ),
    ];
  }
  return tips.take(4).toList(growable: false);
}

// 2. Session charts data (frequency, counts, trends)

/// Fatigue and distraction episodes recorded in one time window of a session.
class EventFrequencyBucket {
  const EventFrequencyBucket({
    required this.startMinute,
    required this.endMinute,
    required this.fatigueCount,
    required this.distractionCount,
  });

  final int startMinute;
  final int endMinute;
  final int fatigueCount;
  final int distractionCount;

  int get total => fatigueCount + distractionCount;
}

class EventFrequency {
  const EventFrequency({required this.bucketMinutes, required this.buckets});

  final int bucketMinutes;
  final List<EventFrequencyBucket> buckets;

  bool get hasEvents => buckets.any((bucket) => bucket.total > 0);
}

/// Count of one behaviour type within a session, largest first.
class BehaviourCount {
  const BehaviourCount({
    required this.eventType,
    required this.category,
    required this.count,
  });

  final String eventType;
  final DetectionEventCategory? category;
  final int count;
}

/// One completed session as a point on the cross-session trend charts.
class SessionTrendPoint {
  const SessionTrendPoint({
    required this.session,
    required this.fatigueCount,
    required this.distractionCount,
  });

  final SessionRecord session;
  final int fatigueCount;
  final int distractionCount;

  /// Only penalty-scored sessions carry a 0–100 safety score. Older sessions
  /// that stored a categorical level only are not converted.
  int? get safetyScore => session.riskScoreAtEnd;

  int get eventCount => fatigueCount + distractionCount;
}

class SessionTrendSummary {
  const SessionTrendSummary({required this.points});

  /// Oldest first.
  final List<SessionTrendPoint> points;

  int get sessionCount => points.length;

  List<SessionTrendPoint> get scoredPoints =>
      points.where((point) => point.safetyScore != null).toList();

  double? get averageSafetyScore {
    final scored = scoredPoints;
    if (scored.isEmpty) return null;
    return scored.fold<int>(0, (sum, point) => sum + point.safetyScore!) /
        scored.length;
  }

  int get totalFatigue =>
      points.fold(0, (sum, point) => sum + point.fatigueCount);

  int get totalDistraction =>
      points.fold(0, (sum, point) => sum + point.distractionCount);

  int get totalSeconds =>
      points.fold(0, (sum, point) => sum + point.session.elapsedSeconds);

  int get totalMinutes => totalSeconds ~/ 60;

  /// Recorded episodes per hour of monitoring, or null below one minute.
  double? get eventsPerHour {
    final minutes = totalMinutes;
    if (minutes <= 0) return null;
    return (totalFatigue + totalDistraction) * 60 / minutes;
  }
}

class SessionAnalytics {
  const SessionAnalytics._();

  /// Groups events into at most [maxBuckets] equal time windows from the
  /// session start. Window length is a whole number of minutes.

  static EventFrequency eventFrequency({
    required DateTime startedAt,
    required Duration duration,
    required List<DetectionEvent> events,
    int maxBuckets = 12,
  }) {
    final lastEventSeconds = events.fold<int>(
      0,
      (latest, event) =>
          math.max(latest, event.detectedAt.difference(startedAt).inSeconds),
    );
    final totalSeconds = math.max(
      60,
      math.max(duration.inSeconds, lastEventSeconds + 1),
    );
    final totalMinutes = (totalSeconds / 60).ceil();
    final bucketMinutes = math.max(1, (totalMinutes / maxBuckets).ceil());
    final bucketSeconds = bucketMinutes * 60;
    final bucketCount = (totalSeconds / bucketSeconds).ceil();

    final fatigue = List<int>.filled(bucketCount, 0);
    final distraction = List<int>.filled(bucketCount, 0);
    for (final event in events) {
      final category = tryCategoryForEventType(event.eventType);
      if (category == null) continue;
      final offset = math.max(
        0,
        event.detectedAt.difference(startedAt).inSeconds,
      );
      final index = math.min(bucketCount - 1, offset ~/ bucketSeconds);
      if (category == DetectionEventCategory.fatigue) {
        fatigue[index]++;
      } else {
        distraction[index]++;
      }
    }

    return EventFrequency(
      bucketMinutes: bucketMinutes,
      buckets: [
        for (var i = 0; i < bucketCount; i++)
          EventFrequencyBucket(
            startMinute: i * bucketMinutes,
            endMinute: (i + 1) * bucketMinutes,
            fatigueCount: fatigue[i],
            distractionCount: distraction[i],
          ),
      ],
    );
  }

  static List<BehaviourCount> behaviourCounts(List<DetectionEvent> events) {
    final counts = <String, int>{};
    for (final event in events) {
      counts.update(event.eventType, (count) => count + 1, ifAbsent: () => 1);
    }
    return [
      for (final MapEntry(:key, :value) in counts.entries)
        BehaviourCount(
          eventType: key,
          category: tryCategoryForEventType(key),
          count: value,
        ),
    ]..sort(
      (a, b) =>
          b.count != a.count
              ? b.count.compareTo(a.count)
              : a.eventType.compareTo(b.eventType),
    );
  }

  /// Fatigue episodes in the first and second half of the session.
  static ({int firstHalf, int secondHalf}) fatigueSplit({
    required DateTime startedAt,
    required Duration duration,
    required List<DetectionEvent> events,
  }) {
    final midpoint = startedAt.add(duration ~/ 2);
    var firstHalf = 0;
    var secondHalf = 0;
    for (final event in events) {
      if (tryCategoryForEventType(event.eventType) !=
          DetectionEventCategory.fatigue) {
        continue;
      }
      if (event.detectedAt.isBefore(midpoint)) {
        firstHalf++;
      } else {
        secondHalf++;
      }
    }
    return (firstHalf: firstHalf, secondHalf: secondHalf);
  }

  /// Builds chronological trend points from sessions and grouped event counts.
  static SessionTrendSummary trends({
    required List<SessionRecord> sessions,
    required List<({int sessionId, String eventType, int count})> eventCounts,
  }) {
    final fatigue = <int, int>{};
    final distraction = <int, int>{};
    for (final row in eventCounts) {
      final totals = switch (tryCategoryForEventType(row.eventType)) {
        DetectionEventCategory.fatigue => fatigue,
        DetectionEventCategory.distraction => distraction,
        null => null,
      };
      totals?.update(
        row.sessionId,
        (n) => n + row.count,
        ifAbsent: () => row.count,
      );
    }
    final ordered = [...sessions]
      ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    return SessionTrendSummary(
      points: [
        for (final session in ordered)
          SessionTrendPoint(
            session: session,
            fatigueCount: fatigue[session.id] ?? 0,
            distractionCount: distraction[session.id] ?? 0,
          ),
      ],
    );
  }
}

// 3. On-device LLM tips (download, generate, parse)

/// Where the on-device model is in its download/install life cycle.
enum LlmModelStatus {
  checking,
  unsupported,
  notDownloaded,
  downloading,

  /// Copying the model packaged in the app to private storage (first run).
  installing,
  ready,
  error,
}

@immutable
class LlmModelState {
  const LlmModelState(this.status, {this.progress, this.message});

  final LlmModelStatus status;

  /// 0-1 while downloading.
  final double? progress;
  final String? message;
}

class OnDeviceLlm {
  OnDeviceLlm._({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('roadaware/llm');

  static final OnDeviceLlm instance = OnDeviceLlm._();

  static const modelName = 'Qwen2.5-1.5B-Instruct';
  static const downloadSizeLabel = '940 MB';
  static const modelUrl =
      'https://huggingface.co/bartowski/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/'
      'Qwen2.5-1.5B-Instruct-Q4_0.gguf';
  static const modelBytes = 937535744;
  static const modelSha256 =
      'a5ab77ebbd1d6d70250ff415339935bebac619b7acc508f71545f08231369dc1';

  final MethodChannel _channel;
  final ValueNotifier<LlmModelState> state = ValueNotifier(
    const LlmModelState(LlmModelStatus.checking),
  );
  HttpClient? _download;

  bool get isReady => state.value.status == LlmModelStatus.ready;

  /// The model is packaged in the app (pre-installed), so no download.
  bool get bundled => _bundled;
  bool _bundled = false;
  Future<void>? _refreshing;

  bool get _supportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<Map<String, Object?>> _info() async =>
      (await _channel.invokeMapMethod<String, Object?>('info')) ?? const {};

  /// Reads whether the model is supported and installed. A model packaged
  /// in the app is copied into place on first run (no download).
  Future<void> refresh() {
    final running = _refreshing;
    if (running != null) return running;
    final operation = _refresh();
    _refreshing = operation;
    return operation.whenComplete(() => _refreshing = null);
  }

  Future<void> _refresh() async {
    if (!_supportedPlatform) {
      state.value = const LlmModelState(LlmModelStatus.unsupported);
      return;
    }
    if (state.value.status == LlmModelStatus.downloading) return;
    try {
      var info = await _info();
      _bundled = info['bundled'] == true;
      bool installed() => info['exists'] == true && info['bytes'] == modelBytes;
      if (info['available'] == true && !installed() && _bundled) {
        state.value = const LlmModelState(
          LlmModelStatus.installing,
          message: 'Installing the built-in AI model…',
        );
        await _channel.invokeMethod<bool>('install');
        info = await _info();
      }
      if (info['available'] != true) {
        state.value = const LlmModelState(
          LlmModelStatus.unsupported,
          message: 'On-device AI needs a 64-bit Arm phone.',
        );
      } else if (installed()) {
        state.value = const LlmModelState(LlmModelStatus.ready);
      } else {
        state.value = const LlmModelState(LlmModelStatus.notDownloaded);
      }
    } on PlatformException catch (error) {
      state.value = LlmModelState(LlmModelStatus.error, message: error.message);
    } on MissingPluginException {
      state.value = const LlmModelState(LlmModelStatus.unsupported);
    }
  }

  /// One-time download (about 940 MB). Uses Wi-Fi or mobile data.
  Future<void> download() async {
    if (state.value.status == LlmModelStatus.downloading) return;
    final info = await _info();
    final path = info['path'] as String?;
    if (path == null) return;
    final partial = File('$path.part');
    state.value = const LlmModelState(LlmModelStatus.downloading, progress: 0);
    final client =
        HttpClient()..connectionTimeout = const Duration(seconds: 20);
    _download = client;
    try {
      final request = await client.getUrl(Uri.parse(modelUrl));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Download failed (HTTP ${response.statusCode}).');
      }
      final sink = partial.openWrite();
      var received = 0;
      var lastReported = 0.0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          final progress = received / modelBytes;
          if (progress - lastReported >= 0.01) {
            lastReported = progress;
            state.value = LlmModelState(
              LlmModelStatus.downloading,
              progress: progress.clamp(0, 1).toDouble(),
            );
          }
        }
      } finally {
        await sink.close();
      }
      if (received != modelBytes) {
        throw const HttpException('Download was incomplete. Please retry.');
      }
      state.value = const LlmModelState(
        LlmModelStatus.downloading,
        progress: 1,
        message: 'Checking the file…',
      );
      final valid = await _channel.invokeMethod<bool>('verify', {
        'path': partial.path,
        'sha256': modelSha256,
      });
      if (valid != true) {
        throw const HttpException(
          'Downloaded file failed its integrity check.',
        );
      }
      await partial.rename(path);
      state.value = const LlmModelState(LlmModelStatus.ready);
    } catch (error) {
      if (await partial.exists()) await partial.delete();
      state.value = LlmModelState(
        LlmModelStatus.notDownloaded,
        message:
            error is HttpException
                ? error.message
                : 'Download failed. Check the internet connection and retry.',
      );
    } finally {
      _download = null;
      client.close(force: true);
    }
  }

  void cancelDownload() => _download?.close(force: true);

  Future<void> delete() async {
    try {
      await _channel.invokeMethod<bool>('delete');
    } finally {
      await refresh();
    }
  }

  /// Runs the model once. Loads the model into memory on first use.
  Future<String> generate({
    required String system,
    required String user,
    required String grammar,
    int maxTokens = 400,
  }) async {
    await _channel.invokeMethod<bool>('load');
    final text = await _channel.invokeMethod<String>('generate', {
      'system': system,
      'user': user,
      'grammar': grammar,
      'maxTokens': maxTokens,
    });
    if (text == null || text.trim().isEmpty) {
      throw const RecommendationException('The on-device AI gave no answer.');
    }
    return text;
  }
}

/// Driving tips written by the on-device model. Nothing leaves the
/// device; the input is the session totals already shown on the summary.

class OnDeviceRecommendationService {
  OnDeviceRecommendationService({OnDeviceLlm? llm})
    : _llm = llm ?? OnDeviceLlm.instance;

  final OnDeviceLlm _llm;
  bool get isAvailable => _llm.isReady;
  static const systemPrompt =
      'You are a road safety coach for ride-hailing drivers who drive on '
      'public roads. The driver reads your tips after a monitoring session, '
      'when the car is parked. '
      'Safety score: 0-100, higher is safer; 70+ is low risk, 40-69 medium, '
      'below 40 high. Fatigue events are drowsy eyes, yawning and nodding. '
      'Distraction events are phone use, eating, grooming and looking away '
      'from the road. '
      'Write 3 or 4 tips, each about a different topic; never repeat a tip '
      'or give the same advice in other words. If there is little to '
      'report, add general safe-driving habits such as planning rest stops, '
      'setting navigation while parked or keeping the phone mounted. '
      'Each title has at most 6 words. Each detail is one '
      'or two short sentences in simple English that mention the real '
      'numbers. Every tip must be safe and practical on the road: for '
      'example stop in a safe place such as a rest area or petrol station '
      'before resting, eating or using the phone; set navigation and accept '
      'jobs only while parked; mount the phone and use hands-free calls; '
      'keep eyes on the road and check mirrors. Never suggest anything to '
      'do with the hands or eyes while the car is moving, never suggest '
      'stopping on the road shoulder except in an emergency, and never '
      'suggest caffeine or energy drinks as a cure for tiredness. '
      'Say "was detected", never accuse, and give no medical advice. If risk '
      'is high or fatigue rose in the second half, tell the driver to stop '
      'driving and rest before the next trip.';

  /// GBNF grammar (llama.cpp): forces exactly the JSON shape the app reads.
  static const grammar = r'''
    # {"recommendations": [ 3 to 4 tips ]}
    root  ::= "{" ws "\"recommendations\":" ws "[" ws items ws "]" ws "}"
    items ::= item ( ws "," ws item ){2,3}

    # One tip: {"title": "...", "detail": "..."}
    item  ::= "{" ws "\"title\":" ws title ws "," ws "\"detail\":" ws detail ws "}"

    # No quotes, backslashes or line breaks inside. The lengths keep four
    # tips within the token limit, so the JSON is never cut off.
    title  ::= "\"" [^"\\\n\r]{3,60} "\""
    detail ::= "\"" [^"\\\n\r]{3,200} "\""

    # Up to two spaces or newlines between tokens.
    ws    ::= [ \n]{0,2}
  ''';

  /// Plain-language summary of the totals; easier for a small model than JSON.
  @visibleForTesting
  static String describe(RecommendationRequest request) {
    String label(String type) => type.replaceAll('_', ' ');
    // " (drowsy eye 2, yawn 1)": counts of one category's event types.
    String events(DetectionEventCategory c) {
      final parts = [
        for (final MapEntry(:key, :value) in request.eventsByType.entries)
          if (tryCategoryForEventType(key) == c && value > 0)
            '${label(key)} $value',
      ];
      return parts.isEmpty ? '' : ' (${parts.join(', ')})';
    }

    final minutes = (request.durationSeconds / 60).toStringAsFixed(1);
    final score =
        request.safetyScore == null
            ? 'no safety score'
            : 'safety score ${request.safetyScore}/100 (${request.riskLevel} risk)';
    final lost = [
      for (final MapEntry(:key, :value) in (request.penalties ?? {}).entries)
        if (value > 0) '${label(key)} $value',
    ];
    final recent = request.recentAverage;
    return [
      'Session: $minutes minutes, $score.',
      'Fatigue events: ${request.fatigueCount}'
          '${events(DetectionEventCategory.fatigue)}; '
          '${request.fatigueFirstHalf} in the first half, '
          '${request.fatigueSecondHalf} in the second half.',
      'Distraction events: ${request.distractionCount}'
          '${events(DetectionEventCategory.distraction)}.',
      if (lost.isNotEmpty) 'Points lost: ${lost.join(', ')}.',
      if (recent != null)
        'Average score of the previous ${recent.count} sessions: '
            '${recent.average.round()}.',
      if (request.findings.isNotEmpty) ...[
        'Verified findings (use only these numbers):',
        for (final f in request.findings) '- ${f.title}: ${f.evidence}',
      ],
    ].join('\n');
  }

  Future<RecommendationResult> recommend(RecommendationRequest request) async {
    if (!_llm.isReady) {
      throw const RecommendationException(
        'Download the on-device AI model in Settings first.',
      );
    }
    try {
      final text = await _llm.generate(
        system: systemPrompt,
        user: describe(request),
        grammar: grammar,
      );
      final result = parse(text);
      return RecommendationResult(
        recommendations: topUp(result.recommendations, request),
        source: result.source,
      );
    } on PlatformException catch (error) {
      throw RecommendationException(
        error.message ?? 'The on-device AI could not answer.',
      );
    } on FormatException {
      throw const RecommendationException(
        'The on-device AI answer could not be read.',
      );
    }
  }

  @visibleForTesting
  static RecommendationResult parse(String text) {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Expected a JSON object.');
    }
    final items = decoded['recommendations'];
    if (items is! List) throw const FormatException('Missing recommendations.');
    final recommendations = <DrivingRecommendation>[];
    for (final item in items.take(5)) {
      if (item case {
        'title': final String title,
        'detail': final String detail,
      } when title.trim().isNotEmpty && detail.trim().isNotEmpty) {
        final tip = DrivingRecommendation(
          title: _clip(title.trim(), 80),
          detail: _clip(detail.trim(), 320),
        );
        // A small model sometimes repeats a tip in other words: keep the first.
        if (!recommendations.any((r) => _sameTip(r, tip))) {
          recommendations.add(tip);
        }
      }
    }
    if (recommendations.isEmpty) {
      throw const FormatException('No usable recommendations.');
    }
    return RecommendationResult(
      recommendations: recommendations,
      source: RecommendationSource.llm,
    );
  }

  @visibleForTesting
  static List<DrivingRecommendation> topUp(
    List<DrivingRecommendation> tips,
    RecommendationRequest request, {
    int minimum = 3,
  }) {
    final out = [...tips];
    bool covers(String topic) =>
        out.any((t) => '${t.title} ${t.detail}'.toLowerCase().contains(topic));
    for (final tip in ruleBasedRecommendations(request)) {
      if (out.length >= minimum) break;
      if (!out.any((t) => _sameTip(t, tip))) out.add(tip);
    }
    for (final (topic, tip) in generalTips) {
      if (out.length >= minimum) break;
      if (!covers(topic) && !out.any((t) => _sameTip(t, tip))) out.add(tip);
    }
    return out.take(4).toList(growable: false);
  }

  static const generalTips = [
    (
      'rest',
      DrivingRecommendation(
        title: 'Plan regular rest stops',
        detail:
            'On long shifts, stop in a safe place such as a rest area or '
            'petrol station for a break, even if you feel fine.',
      ),
    ),
    (
      'navigation',
      DrivingRecommendation(
        title: 'Set up before you drive',
        detail:
            'Set navigation and accept jobs only while parked, so your eyes '
            'stay on the road.',
      ),
    ),
    (
      'phone',
      DrivingRecommendation(
        title: 'Keep the phone mounted',
        detail:
            'Mount the phone and use hands-free calls. Leave messages until '
            'you stop.',
      ),
    ),
  ];

  /// Words of 3+ letters, lower case, for comparing tips.
  static Set<String> _words(String text) =>
      text
          .toLowerCase()
          .split(RegExp('[^a-z0-9]+'))
          .where((w) => w.length > 2)
          .toSet();

  /// Same tip: the same title, or at least 60% of words shared (Jaccard).
  static bool _sameTip(DrivingRecommendation a, DrivingRecommendation b) {
    final ta = _words(a.title), tb = _words(b.title);
    if (ta.isNotEmpty && ta.length == tb.length && ta.containsAll(tb)) {
      return true;
    }
    final wa = _words('${a.title} ${a.detail}');
    final wb = _words('${b.title} ${b.detail}');
    final union = wa.union(wb).length;
    return union > 0 && wa.intersection(wb).length / union >= 0.6;
  }

  static String _clip(String value, int max) =>
      value.length <= max ? value : '${value.substring(0, max - 1)}…';
}

class RecommendationController extends ChangeNotifier {
  RecommendationController({
    OnDeviceRecommendationService? ai,
    OnDeviceLlm? llm,
  }) : _llm = llm ?? OnDeviceLlm.instance,
       _ai = ai ?? OnDeviceRecommendationService(llm: llm) {
    _llm.state.addListener(notifyListeners);
  }

  final OnDeviceLlm _llm;
  final OnDeviceRecommendationService _ai;

  RecommendationRequest? _request;
  RecommendationResult? _result;
  bool _loadingAi = false;

  /// The page can close while the on-device model is still writing tips;
  /// a late result must not touch a disposed controller.
  bool _disposed = false;
  String? _aiError;

  RecommendationResult? get result => _result;
  bool get loadingAi => _loadingAi;
  String? get aiError => _aiError;

  /// True once the on-device model has been downloaded to this phone.
  bool get aiAvailable => _ai.isAvailable;

  void update(RecommendationRequest request) {
    if (_disposed) return;
    _request = request;
    _result = RecommendationResult(
      recommendations: ruleBasedRecommendations(request),
      source: RecommendationSource.rules,
    );
    _aiError = null;
    notifyListeners();
  }

  Future<void> requestAiRecommendations() async {
    final request = _request;
    if (_disposed || request == null || _loadingAi) return;
    _loadingAi = true;
    _aiError = null;
    notifyListeners();
    try {
      final aiResult = await _ai.recommend(request);
      if (identical(request, _request)) _result = aiResult;
    } on RecommendationException catch (error) {
      _aiError = '${error.message} Showing the built-in tips instead.';
    } finally {
      _loadingAi = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _llm.state.removeListener(notifyListeners);
    super.dispose();
  }
}

String formatEventDuration(int ms) {
  if (ms < 10000) return '${(ms / 1000).toStringAsFixed(1)} s';
  final seconds = (ms / 1000).round();
  if (seconds < 60) return '$seconds s';
  final rest = seconds % 60;
  return rest == 0 ? '${seconds ~/ 60} min' : '${seconds ~/ 60} min $rest s';
}
