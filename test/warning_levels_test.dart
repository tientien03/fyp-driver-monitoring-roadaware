import 'package:driver_monitoring/features/alerts.dart';
import 'package:driver_monitoring/features/detection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fatigue = DetectionEventCategory.fatigue;
  const distraction = DetectionEventCategory.distraction;
  final t0 = DateTime(2026, 11, 20, 9);

  test(
    'first fatigue episodes are Level 1, the third within 5 min Level 2',
    () {
      final e = WarningEscalation();
      e.record(fatigue, t0);
      expect(e.levelFor(fatigue, t0), WarningLevel.fatigue1);
      final t1 = t0.add(const Duration(minutes: 2));
      e.record(fatigue, t1);
      expect(e.levelFor(fatigue, t1), WarningLevel.fatigue1);
      final t2 = t0.add(const Duration(minutes: 4));
      e.record(fatigue, t2);
      expect(e.levelFor(fatigue, t2), WarningLevel.fatigue2);
    },
  );

  test('episodes older than 5 minutes no longer count', () {
    final e = WarningEscalation();
    e.record(fatigue, t0);
    e.record(fatigue, t0.add(const Duration(minutes: 1)));
    final late = t0.add(const Duration(minutes: 7));
    e.record(fatigue, late);
    expect(e.levelFor(fatigue, late), WarningLevel.fatigue1);
  });

  test('distraction gets its own card and does not escalate fatigue', () {
    final e = WarningEscalation();
    for (var i = 0; i < 5; i++) {
      e.record(distraction, t0.add(Duration(seconds: i * 10)));
    }
    expect(e.levelFor(distraction, t0), WarningLevel.distraction);
    e.record(fatigue, t0);
    expect(e.levelFor(fatigue, t0), WarningLevel.fatigue1);
  });

  test('rest reminder at 2 h, then every 30 min', () {
    expect(WarningEscalation.restDue(7199), isFalse);
    expect(WarningEscalation.restDue(7200), isTrue);
    expect(WarningEscalation.restDue(7201), isFalse);
    expect(WarningEscalation.restDue(7200 + 1800), isTrue);
    expect(WarningEscalation.restDue(7200 + 900), isFalse);
  });

  test('cards auto-dismiss after 5 s and read clearly', () {
    expect(WarningEscalation.displayFor, const Duration(seconds: 5));
    expect(DriverWarning(WarningLevel.fatigue1, t0).title, 'Warning Level 1');
    expect(DriverWarning(WarningLevel.fatigue2, t0).title, 'Warning Level 2');
    final rest = DriverWarning(WarningLevel.rest, t0, monitoredMinutes: 150);
    expect(rest.title, 'Rest Reminder');
    expect(rest.message, contains('2 h 30 min'));
  });

  test('rest suggestion: 5 fatigue episodes within 15 minutes', () {
    final e = WarningEscalation();
    for (var i = 0; i < 4; i++) {
      e.record(fatigue, t0.add(Duration(minutes: i * 3)));
    }
    expect(e.fatigueRestDue(t0.add(const Duration(minutes: 9))), isFalse);
    final fifth = t0.add(const Duration(minutes: 14));
    e.record(fatigue, fifth);
    expect(e.fatigueRestDue(fifth), isTrue);
  });

  test('episodes spread over more than 15 minutes do not count', () {
    final e = WarningEscalation();
    for (var i = 0; i < 5; i++) {
      e.record(fatigue, t0.add(Duration(minutes: i * 5)));
    }
    // First episode is 20 minutes before the fifth.
    expect(e.fatigueRestDue(t0.add(const Duration(minutes: 20))), isFalse);
  });

  test('distraction never triggers the rest suggestion', () {
    final e = WarningEscalation();
    for (var i = 0; i < 10; i++) {
      e.record(distraction, t0.add(Duration(seconds: i)));
    }
    expect(e.fatigueRestDue(t0.add(const Duration(seconds: 10))), isFalse);
  });

  test('each rest prompt is spoken once per session', () {
    final e = WarningEscalation();
    expect(e.firstTime(WarningLevel.restFatigue), isTrue);
    expect(e.firstTime(WarningLevel.restFatigue), isFalse);
    expect(e.firstTime(WarningLevel.rest), isTrue);
    e.reset();
    expect(e.firstTime(WarningLevel.restFatigue), isTrue);
  });

  test('rest prompts are calm suggestions; warnings are not spoken', () {
    final rest = DriverWarning(WarningLevel.restFatigue, t0);
    expect(rest.title, 'Rest Suggestion');
    expect(rest.voice, contains('stop in a safe place'));
    expect(rest.voice, isNot(contains('accident')));
    expect(DriverWarning(WarningLevel.fatigue2, t0).voice, isNull);
    expect(DriverWarning(WarningLevel.distraction, t0).voice, isNull);
  });

  test('reset clears the history at a new session', () {
    final e = WarningEscalation();
    for (var i = 0; i < 3; i++) {
      e.record(fatigue, t0.add(Duration(seconds: i)));
    }
    e.reset();
    e.record(fatigue, t0.add(const Duration(seconds: 5)));
    expect(
      e.levelFor(fatigue, t0.add(const Duration(seconds: 5))),
      WarningLevel.fatigue1,
    );
  });
}
