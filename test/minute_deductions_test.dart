import 'package:driver_monitoring/features/risk_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime(2026, 11, 26, 9);

  /// One clean minute of model checks (one per second) from [from].
  void observe(SessionScoreAccumulator scorer, int fromSecond, int seconds) {
    for (var s = fromSecond; s < fromSecond + seconds; s++) {
      scorer.addInference(
        start.add(Duration(seconds: s)),
        fatigue: false,
        distraction: false,
      );
    }
  }

  group('penalty table (26 Nov 2026)', () {
    test('a fatigue warning classifies its minute as drowsy, once', () {
      final scorer = SessionScoreAccumulator(startedAt: start);
      observe(scorer, 0, 120);
      scorer
        ..addDrowsyWarning(start.add(const Duration(seconds: 70)))
        ..addDrowsyWarning(start.add(const Duration(seconds: 100)));
      final result = scorer.result()!;
      expect([for (final m in result.minutes) m.drowsyPenalty], [0, 20]);
      expect(result.minutes[1].drowsyWarnings, 2);
      expect([for (final m in result.minutes) m.score], [100, 80]);
      expect(result.score, 90);
      expect(result.drowsyMinutes, 1);
      expect(result.drowsyPenalty, 10);
    });

    test('blinks per minute: 15 or fewer 0, 16-25 -5, more than 25 -10', () {
      int penaltyFor(int blinks) {
        final scorer = SessionScoreAccumulator(startedAt: start);
        observe(scorer, 0, 60);
        for (var i = 0; i < blinks; i++) {
          scorer.addBlink(start.add(Duration(seconds: i * 2)));
        }
        return scorer.result()!.minutes.single.blinkPenalty;
      }

      expect(penaltyFor(15), 0);
      expect(penaltyFor(16), 5);
      expect(penaltyFor(25), 5);
      expect(penaltyFor(26), 10);
    });

    test('minutes saved before v22 read without a drowsy penalty', () {
      final saved =
          MinuteScore(
              minuteIndex: 0,
              observedMs: 60000,
              validInferences: 60,
              fatigueInferences: 0,
              distractionInferences: 0,
              blinkCount: 0,
              yawnCount: 0,
              fatigueEvents: 0,
              distractionEvents: 0,
              behaviorEpisodes: 0,
              fatigueDurationMs: 0,
              distractionDurationMs: 0,
              fatiguePenalty: 0,
              distractionPenalty: 0,
              blinkPenalty: 0,
              yawnPenalty: 0,
              behaviorPenalty: 0,
              score: 100,
            ).toMap(1)
            ..remove('drowsy_warnings')
            ..remove('drowsy_penalty');
      final read = MinuteScore.fromMap(saved);
      expect(read.drowsyPenalty, 0);
      expect(read.drowsyWarnings, 0);
    });
  });

  group('SessionRiskScorer.episodesByMinute', () {
    test('groups episodes by the minute they started in, then by type', () {
      final grouped = SessionRiskScorer.episodesByMinute(start, [
        ('texting_phone', start.add(const Duration(seconds: 10))),
        ('texting_phone', start.add(const Duration(seconds: 50))),
        ('yawn', start.add(const Duration(seconds: 59, milliseconds: 999))),
        ('turning', start.add(const Duration(minutes: 1))),
        ('drowsy_eye', start.add(const Duration(minutes: 2, seconds: 5))),
      ]);
      expect(grouped[0], {'texting_phone': 2, 'yawn': 1});
      expect(grouped[1], {'turning': 1});
      expect(grouped[2], {'drowsy_eye': 1});
    });

    test('an event before the start counts in the first minute', () {
      final grouped = SessionRiskScorer.episodesByMinute(start, [
        ('yawn', start.subtract(const Duration(seconds: 1))),
      ]);
      expect(grouped[0], {'yawn': 1});
    });

    test('matches the minute the accumulator charged', () {
      final scorer = SessionScoreAccumulator(startedAt: start);
      final at = start.add(const Duration(minutes: 1, seconds: 30));
      for (var s = 0; s < 120; s++) {
        scorer.addInference(
          start.add(Duration(seconds: s)),
          fatigue: false,
          distraction: false,
        );
      }
      scorer.addEpisode('texting_phone', at);
      final minutes = scorer.result()!.minutes;
      final grouped = SessionRiskScorer.episodesByMinute(start, [
        ('texting_phone', at),
      ]);
      final charged = minutes.singleWhere((m) => m.behaviorPenalty > 0);
      expect(grouped.keys.single, charged.minuteIndex);
      expect(charged.behaviorPenalty, 15);
      expect(charged.score, 85);
    });

    test('a long episode is charged once, in its start minute', () {
      final scorer = SessionScoreAccumulator(startedAt: start);
      for (var s = 0; s < 180; s++) {
        // Texting seen in every frame for three minutes.
        scorer.addInference(
          start.add(Duration(seconds: s)),
          fatigue: false,
          distraction: true,
        );
      }
      final begun = start.add(const Duration(seconds: 5));
      scorer
        ..addEpisode('texting_phone', begun)
        ..addEpisodeDuration('texting_phone', begun, 170000);
      final minutes = scorer.result()!.minutes;
      expect([for (final m in minutes) m.behaviorPenalty], [15, 0, 0]);
      expect([for (final m in minutes) m.distractionPenalty], [25, 25, 25]);
      expect([for (final m in minutes) m.score], [60, 75, 75]);
      expect(minutes[1].distractionDurationMs, 60000);
    });
  });
}
