import 'package:driver_monitoring/features/analytics.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic model replies only.
String reply(List<(String, String)> tips) =>
    '{"recommendations": [${tips.map((t) => '{"title": "${t.$1}", "detail": "${t.$2}"}').join(', ')}]}';

void main() {
  List<String> titles(String text) => [
    for (final r in OnDeviceRecommendationService.parse(text).recommendations)
      r.title,
  ];

  test('the same tip repeated by the model is shown once', () {
    expect(
      titles(
        reply([
          ('Take a rest break', '3 drowsy eye episodes were detected.'),
          ('Take a rest break', 'Drowsy eyes were detected 3 times.'),
        ]),
      ),
      ['Take a rest break'],
    );
  });

  test('a reworded copy of the same advice is dropped', () {
    expect(
      titles(
        reply([
          (
            'Rest before driving again',
            'Fatigue was detected 4 times. Stop in a safe place and rest.',
          ),
          (
            'Rest before you drive again',
            'Fatigue was detected 4 times, so stop in a safe place to rest.',
          ),
        ]),
      ),
      ['Rest before driving again'],
    );
  });

  test('different tips are all kept, in order', () {
    expect(
      titles(
        reply([
          ('Rest before driving again', '4 fatigue episodes were detected.'),
          ('Mount your phone', 'Phone use was detected 2 times.'),
          ('Eat at rest stops', 'Eating was detected once.'),
        ]),
      ),
      ['Rest before driving again', 'Mount your phone', 'Eat at rest stops'],
    );
  });

  test('the grammar asks the model for 3 or 4 tips', () {
    expect(
      OnDeviceRecommendationService.grammar,
      contains('item ( ws "," ws item ){2,3}'),
    );
  });

  group('at least three tips (28 Nov 2026)', () {
    const quiet = RecommendationRequest(
      durationSeconds: 1800,
      safetyScore: 92,
      fatigueCount: 0,
      distractionCount: 0,
      eventsByType: {},
      fatigueFirstHalf: 0,
      fatigueSecondHalf: 0,
    );
    const phone = RecommendationRequest(
      durationSeconds: 1800,
      safetyScore: 75,
      fatigueCount: 0,
      distractionCount: 2,
      eventsByType: {'texting_phone': 2},
      fatigueFirstHalf: 0,
      fatigueSecondHalf: 0,
    );
    const keepItUp = DrivingRecommendation(
      title: 'Keep it up',
      detail: 'No fatigue or distraction was detected.',
    );

    test('a single model tip is topped up to three', () {
      final tips = OnDeviceRecommendationService.topUp([keepItUp], quiet);
      expect(tips.length, 3);
      expect(tips.first, same(keepItUp));
      // Rule-based "Steady session" first, then a general habit.
      expect(tips[1].title, 'Steady session');
      expect(tips[2].title, 'Plan regular rest stops');
    });

    test(
      'session tips come before general habits; topics are not repeated',
      () {
        final tips = OnDeviceRecommendationService.topUp([keepItUp], phone);
        expect(tips.map((t) => t.title), [
          'Keep it up',
          'Keep the phone out of reach',
          'Plan regular rest stops',
        ]);
        // The general phone tip is skipped: the phone is already covered.
        expect(tips.any((t) => t.title == 'Keep the phone mounted'), isFalse);
      },
    );

    test('three or four model tips are kept unchanged', () {
      final four = [
        for (final t in ['A tip one', 'B tip two', 'C tip three', 'D tip four'])
          DrivingRecommendation(title: t, detail: 'Detail for $t.'),
      ];
      expect(OnDeviceRecommendationService.topUp(four, phone), four);
      expect(
        OnDeviceRecommendationService.topUp(four.take(3).toList(), phone),
        four.take(3).toList(),
      );
    });
  });
}
