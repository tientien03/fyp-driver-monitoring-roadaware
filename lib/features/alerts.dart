import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'detection.dart';

// Alerts: sound/vibration delivery, the cooldown policy and warning cards.
// Alert delivery & cooldown (AlertPolicy)

/// Which alert outputs this device can currently produce.
class AlertCapabilities {
  const AlertCapabilities({
    required this.soundAvailable,
    required this.vibrationAvailable,
  });

  /// False when the alarm volume is muted or audio output is unavailable.
  final bool soundAvailable;
  final bool vibrationAvailable;

  static const unknown = AlertCapabilities(
    soundAvailable: false,
    vibrationAvailable: false,
  );
}

/// What actually played for one alert. Never true for an unavailable channel.
class AlertDelivery {
  const AlertDelivery({required this.sound, required this.vibration});

  final bool sound;
  final bool vibration;

  static const none = AlertDelivery(sound: false, vibration: false);

  bool get any => sound || vibration;

  String describe() => switch ((sound, vibration)) {
    (true, true) => 'sound + vibration',
    (true, false) => 'sound',
    (false, true) => 'vibration',
    (false, false) => 'on-screen only',
  };
}


abstract interface class AlertService {
  Future<AlertCapabilities> capabilities();

  /// [urgent] selects the stronger fatigue pattern.
  Future<AlertDelivery> alert({
    required bool urgent,
    required bool sound,
    required bool vibration,
  });

  /// Speaks [text] once with the phone's offline voice. False when no
  /// offline voice or volume is available (nothing is claimed as played).
  Future<bool> speak(String text);
}

/// One alert raised for a recorded detection episode.
class DriverAlert {
  const DriverAlert({
    required this.eventType,
    required this.category,
    required this.at,
    required this.delivery,
  });

  final String eventType;
  final DetectionEventCategory category;
  final DateTime at;
  final AlertDelivery delivery;
}

class AlertPolicy {
  AlertPolicy({this.cooldown = defaultCooldown});

  static const defaultCooldown = Duration(seconds: 5);

  final Duration cooldown;
  DateTime? _lastAlertAt;
  DetectionEventCategory? _lastCategory;

  bool shouldAlert(DateTime at, DetectionEventCategory category) {
    final last = _lastAlertAt;
    final inCooldown = last != null && at.difference(last) < cooldown;
    final breaksThrough =
        category == DetectionEventCategory.fatigue &&
        _lastCategory == DetectionEventCategory.distraction;
    if (inCooldown && !breaksThrough) return false;
    _lastAlertAt = at;
    _lastCategory = category;
    return true;
  }

  static int priority(DetectionEventCategory? category) =>
      category == DetectionEventCategory.fatigue ? 0 : 1;

  static bool isUrgent(DetectionEventCategory category) =>
      category == DetectionEventCategory.fatigue;

  void reset() {
    _lastAlertAt = null;
    _lastCategory = null;
  }
}

// Warning levels & cards (WarningEscalation)

/// What the on-screen warning card shows.
enum WarningLevel { fatigue1, fatigue2, distraction, rest, restFatigue }

/// One on-screen warning card. Shown for [WarningEscalation.displayFor],
/// then dismissed automatically; it never replaces the sound/vibration.
class DriverWarning {
  const DriverWarning(this.level, this.at, {this.monitoredMinutes = 0});

  final WarningLevel level;
  final DateTime at;

  /// For [WarningLevel.rest]: minutes of monitoring so far.
  final int monitoredMinutes;

  String get title => switch (level) {
    WarningLevel.fatigue1 => 'Warning Level 1',
    WarningLevel.fatigue2 => 'Warning Level 2',
    WarningLevel.distraction => 'Distraction Warning',
    WarningLevel.rest => 'Rest Reminder',
    WarningLevel.restFatigue => 'Rest Suggestion',
  };

  String get message => switch (level) {
    WarningLevel.fatigue1 => 'Fatigue detected. Stay alert.',
    WarningLevel.fatigue2 =>
      'Persistent fatigue detected. Pull over safely and rest.',
    WarningLevel.distraction => 'Distraction detected. Eyes on the road.',
    WarningLevel.rest =>
      '${monitoredMinutes ~/ 60} h ${monitoredMinutes % 60} min of monitoring. '
          'Consider taking a rest break.',
    WarningLevel.restFatigue =>
      'Signs of fatigue keep appearing. Stop in a safe place and rest.',
  };

  /// Calm sentence spoken once for a rest prompt; warnings are not spoken.
  String? get voice => switch (level) {
    WarningLevel.restFatigue =>
      'Signs of fatigue detected. Please stop in a safe place and rest.',
    WarningLevel.rest =>
      'You have been monitoring for a long time. Please plan a rest stop '
          'in a safe place.',
    _ => null,
  };
}


class WarningEscalation {
  static const level2Episodes = 3;
  static const level2Window = Duration(minutes: 5);
  static const restAfter = Duration(hours: 2);
  static const restRepeat = Duration(minutes: 30);
  static const restFatigueEpisodes = 5;
  static const restFatigueWindow = Duration(minutes: 15);
  static const displayFor = Duration(seconds: 5);
  final List<DateTime> _fatigue = [];
  final Set<WarningLevel> _prompted = {};

  void record(DetectionEventCategory category, DateTime at) {
    if (category != DetectionEventCategory.fatigue) return;
    _fatigue
      ..add(at)
      ..removeWhere((t) => at.difference(t) > restFatigueWindow);
  }

  bool fatigueRestDue(DateTime at) =>
      _fatigue.where((t) => at.difference(t) <= restFatigueWindow).length >=
      restFatigueEpisodes;

  bool firstTime(WarningLevel level) => _prompted.add(level);

  WarningLevel levelFor(DetectionEventCategory category, DateTime at) {
    if (category == DetectionEventCategory.distraction) {
      return WarningLevel.distraction;
    }
    final recent =
        _fatigue.where((t) => at.difference(t) <= level2Window).length;
    return recent >= level2Episodes
        ? WarningLevel.fatigue2
        : WarningLevel.fatigue1;
  }

  static bool restDue(int elapsedSeconds) {
    final first = restAfter.inSeconds;
    return elapsedSeconds >= first &&
        (elapsedSeconds - first) % restRepeat.inSeconds == 0;
  }

  void reset() {
    _fatigue.clear();
    _prompted.clear();
  }
}

// Android alert service (sound, vibration, spoken rest prompt) 
/// Plays alert tones and vibration through the `roadaware/alerts` channel.
class AndroidAlertService implements AlertService {
  AndroidAlertService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('roadaware/alerts');

  final MethodChannel _channel;

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<AlertCapabilities> capabilities() async {
    if (!_supported) return AlertCapabilities.unknown;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'capabilities',
      );
      return AlertCapabilities(
        soundAvailable: result?['soundAvailable'] == true,
        vibrationAvailable: result?['vibrationAvailable'] == true,
      );
    } on PlatformException catch (error) {
      debugPrint('Alert capabilities unavailable: $error');
      return AlertCapabilities.unknown;
    } on MissingPluginException {
      return AlertCapabilities.unknown;
    }
  }

  @override
  Future<AlertDelivery> alert({
    required bool urgent,
    required bool sound,
    required bool vibration,
  }) async {
    if (!_supported || (!sound && !vibration)) return AlertDelivery.none;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('alert', {
        'urgent': urgent,
        'sound': sound,
        'vibration': vibration,
      });
      return AlertDelivery(
        sound: result?['sound'] == true,
        vibration: result?['vibration'] == true,
      );
    } on PlatformException catch (error) {
      debugPrint('Alert could not be delivered: $error');
      return AlertDelivery.none;
    } on MissingPluginException {
      return AlertDelivery.none;
    }
  }

  @override
  Future<bool> speak(String text) async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('speak', {'text': text}) ??
          false;
    } on PlatformException catch (error) {
      debugPrint('Voice prompt unavailable: $error');
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
