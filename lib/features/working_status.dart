import 'package:flutter/foundation.dart';

// Working status (24 Nov 2026).
// 1 Types · 2 Store boundary · 3 Controller
//
// The driver is asked "Are you starting ride-hailing work now?" when they
// tap Start Monitoring while not working (always, before the camera opens)
// and when RoadAware is opened while not working (30 min quiet after Not
// Now). "Stopped working?" is asked when a session ends while working. Home
// also has a manual Start / End work button. RoadAware does not detect other
// apps.

// ── 1. Types ────────────────────────────────────────────────────────────────

enum WorkingSource {
  manual('manual', 'Started by you'),
  startMonitoring('start_monitoring', 'Confirmed at Start Monitoring'),
  appOpen('app_open', 'Confirmed when RoadAware opened'),

  // Earlier triggers (removed 24 Nov 2026); kept so saved rows still read.
  simulatedGrab('simulated_grab', 'Grab Driver (simulated)'),
  simulatedOpen('simulated_open', 'RoadAware opened (simulated)'),
  grabDetected('grab_detected', 'Grab Driver opened');

  const WorkingSource(this.wireName, this.label);

  final String wireName;
  final String label;

  static WorkingSource? tryParse(String? value) {
    for (final s in values) {
      if (s.wireName == value) return s;
    }
    return null;
  }
}

/// One stretch of working, from confirmation to the driver ending it.
class WorkPeriod {
  WorkPeriod({
    this.id,
    required this.startedAt,
    this.endedAt,
    required this.source,
  });

  int? id;
  final DateTime startedAt;
  DateTime? endedAt;
  final WorkingSource source;

  bool get open => endedAt == null;

  Map<String, Object?> toMap() => {
    'started_at': startedAt.toIso8601String(),
    'ended_at': endedAt?.toIso8601String(),
    'source': source.wireName,
  };

  factory WorkPeriod.fromMap(Map<String, Object?> map) => WorkPeriod(
    id: map['id'] as int?,
    startedAt: DateTime.parse(map['started_at'] as String),
    endedAt:
        map['ended_at'] == null
            ? null
            : DateTime.parse(map['ended_at'] as String),
    source:
        WorkingSource.tryParse(map['source'] as String?) ??
        WorkingSource.manual,
  );
}

// ── 2. Store boundary (SQLite in the app, a fake in tests) ──────────────────

abstract interface class WorkingStatusStore {
  Future<WorkPeriod?> openWorkPeriod();
  Future<int> insertWorkPeriod(WorkPeriod period);
  Future<void> endWorkPeriod(int id, DateTime endedAt);
  Future<DateTime?> promptDismissedAt();
  Future<void> setPromptDismissedAt(DateTime at);
}

// ── 3. Controller ────────────────────────────────────────────────────────────

class WorkingStatusController extends ChangeNotifier {
  WorkingStatusController(
    this._store, {
    DateTime Function()? clock,
    this.promptCooldown = const Duration(minutes: 30),
  }) : _clock = clock ?? DateTime.now;

  final WorkingStatusStore _store;
  final DateTime Function() _clock;

  /// After "Not Now" on the app-open question, no new one for this long.
  final Duration promptCooldown;

  WorkPeriod? _current;
  DateTime? _dismissedAt;
  bool _promptOpen = false;
  bool _restored = false;

  WorkPeriod? get current => _current;
  bool get isWorking => _current?.open ?? false;
  bool get restored => _restored;

  /// Loads an open work period, so working survives a restart and switching
  /// to navigation or the ride-hailing app.
  Future<void> restore() async {
    try {
      _current = await _store.openWorkPeriod();
      _dismissedAt = await _store.promptDismissedAt();
    } catch (error) {
      debugPrint('Working status could not be restored: $error');
    }
    _restored = true;
    notifyListeners();
  }

  /// Start Monitoring while not working: always asked, since the driver
  /// chose to start. False when working or the question is already open.
  bool askAtStartMonitoring() {
    if (isWorking || _promptOpen) return false;
    _promptOpen = true;
    return true;
  }

  /// Remaining quiet time after "Not Now", or null.
  Duration? cooldownLeft([DateTime? at]) {
    final dismissed = _dismissedAt;
    if (dismissed == null) return null;
    final left = promptCooldown - (at ?? _clock()).difference(dismissed);
    return left > Duration.zero ? left : null;
  }

  /// RoadAware opened while not working: ask, unless the question is open
  /// or "Not Now" was chosen in the last [promptCooldown].
  bool askOnAppOpen([DateTime? at]) {
    if (isWorking || _promptOpen || cooldownLeft(at) != null) return false;
    _promptOpen = true;
    return true;
  }

  /// "Not Now" on the app-open question: status unchanged; quiet for
  /// [promptCooldown] (saved, so a restart does not ask again).
  Future<void> notNow([DateTime? at]) async {
    _promptOpen = false;
    final now = at ?? _clock();
    _dismissedAt = now;
    notifyListeners();
    try {
      await _store.setPromptDismissedAt(now);
    } catch (error) {
      debugPrint('Prompt cooldown could not be saved: $error');
    }
  }

  /// "Not Now" at Start Monitoring: status unchanged.
  void declineAtStartMonitoring() {
    _promptOpen = false;
    notifyListeners();
  }

  /// "Start Working" at Start Monitoring, or "Start work" on Home. Records
  /// the activation time. Does nothing while already working.
  Future<void> startWorking(WorkingSource source, [DateTime? at]) async {
    _promptOpen = false;
    if (isWorking) return;
    final period = WorkPeriod(startedAt: at ?? _clock(), source: source);
    _current = period;
    notifyListeners();
    try {
      period.id = await _store.insertWorkPeriod(period);
    } catch (error) {
      debugPrint('Work period could not be saved: $error');
    }
  }

  /// "Stop working" after a session, or "End work" on Home.
  Future<void> endWorking([DateTime? at]) async {
    final period = _current;
    if (period == null || !period.open) return;
    final now = at ?? _clock();
    period.endedAt = now;
    _current = null;
    notifyListeners();
    final id = period.id;
    if (id == null) return;
    try {
      await _store.endWorkPeriod(id, now);
    } catch (error) {
      debugPrint('Work period end could not be saved: $error');
    }
  }
}
