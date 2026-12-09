import 'dart:async';
import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'data/csv_export.dart';
import 'data/demo_data.dart';
import 'data/session_database.dart';
import 'features/alerts.dart';
import 'features/analytics.dart';
import 'features/background_monitoring.dart';
import 'features/behaviour_analytics.dart';
import 'features/calibration.dart';
import 'features/camera.dart';
import 'features/demo_mode.dart';
import 'features/detection.dart';
import 'features/driver_tracking.dart';
import 'features/help_guide.dart';
import 'features/face_placement.dart';
import 'features/risk_rules.dart';
import 'features/working_status.dart';
import 'models/analytics_records.dart' show AlertRecord;
import 'models/detection_event.dart';
import 'models/session_record.dart';
import 'screens/live_camera_panel.dart';

part 'screens/home_page.dart';
part 'screens/setup_page.dart';
part 'screens/calibration_page.dart';
part 'screens/monitoring_page.dart';
part 'screens/session_summary_page.dart';
part 'screens/settings_page.dart';
part 'screens/app_widgets.dart';
part 'screens/analytics_widgets.dart';
part 'screens/history_page.dart';
part 'screens/insights_widgets.dart';
part 'screens/help_guide_page.dart';

enum _AppPage {
  home,
  settings,
  setup,
  calibration,
  calibrationComplete,
  monitoring,
  summary,
  history,
  helpGuide,
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  // State variables for the whole app, including the monitoring session.
  _AppPage _page = _AppPage.home;
  int _sessionSeconds = 0;
  Timer? _demoTimer;
  bool _alertSound = true;
  bool _vibration = true;
  final AlertService _alertService = AndroidAlertService();
  final AlertPolicy _alertPolicy = AlertPolicy();
  final WarningEscalation _escalation = WarningEscalation();

  DriverWarning? _warning;
  Timer? _warningTimer;

  Timer? _restTimer;

  bool _driverWasLost = false;
  AlertCapabilities? _alertCapabilities;
  DriverAlert? _lastAlert;
  String? _testAlertResult;
  static const _alertSoundKey = 'alert_sound';
  static const _alertVibrationKey = 'alert_vibration';
  bool _modelReady = false;

  // Face analysis (ML Kit) setting fixed at the start of the session.
  bool _sessionFaceAnalysis = true;
  String _homeCameraStatus = 'Checking';
  String _homeModelStatus = 'Checking';
  String _homeStorageStatus = 'Checking';

  SessionTrendPoint? _homeLastSession;

  OverviewStats? _homeWeek, _homePreviousWeek;
  AnalyticsInsight? _homeInsight;
  bool _cameraReady = false;
  BehaviourDetectionSnapshot _behaviourSnapshot =
      BehaviourDetectionSnapshot.waiting;
  TemporalRiskRules? _temporalRiskRules;
  TemporalRiskSnapshot _temporalRiskSnapshot =
      const TemporalRiskSnapshot.unavailable();
  int? _activeSessionId;
  DateTime? _sessionStartedAt;
  Future<int>? _sessionStartOperation;
  Future<void> _eventWriteQueue = Future<void>.value();
  DetectionEventTracker? _eventTracker;
  BehaviourDetectionSnapshot? _pendingSessionDetection;
  int _fatigueEventCount = 0;
  int _distractionEventCount = 0;

  SessionScoreAccumulator? _scoreAccumulator;

  Future<void> _checkpointOperation = Future<void>.value();

  final LightingMonitor _lighting = LightingMonitor();

  // Driver target, passengers and model crop (docs/05, 24 Nov 2026).
  final DriverTargetTracker _driverTracker = DriverTargetTracker();
  DriverTrackingSnapshot _driverTracking = DriverTrackingSnapshot.off;
  final AdaptiveRoiController _roi = AdaptiveRoiController();
  final PassengerCountEstimator _passengerCount = PassengerCountEstimator();
  static const _ownership = PredictionOwnership();

  int? _visiblePassengers;

  ContextTimeline? _contextTimeline;

  final WorkingStatusController _working = WorkingStatusController(
    SessionDatabase.instance,
  );

  bool _askOnOpen = false;
  bool _promptShowing = false;
  bool _promptScheduled = false;
  bool _appVisible = true;
  DateTime? _hiddenAt;

  bool _sessionWorking = false;
  String? _sessionWorkingSource;
  int _sessionBlinkCount = 0;
  int? _finalRiskScore;
  SessionRiskScore? _finalRiskBreakdown;
  InferencePerformanceTracker? _inferenceTracker;
  InferencePerformanceSummary? _finalPerformance;
  bool _modelSwitching = false;
  bool _benchmarkRunning = false;
  InferencePerformanceSummary? _benchmarkResult;
  String? _benchmarkError;

  final Map<String, InferencePerformanceSummary> _benchmarkByModel = {};
  late final Future<void> _modelSelectionRestore;
  static const _modelSettingKey = 'behaviour_model';

  SessionRecord? _reviewedSession;
  final Set<String> _activeTemporalEvents = {};

  final Map<String, _OpenEvent> _openEvents = {};
  DateTime? _headPoseLogAt; // TEMP diagnostic

  final Map<String, DateTime> _lastEventAt = {};
  final List<
    ({
      String eventType,
      DateTime detectedAt,
      double confidence,
      DateTime? endedAt,
    })
  >
  _pendingTemporalEvents = [];
  String? _localStorageError;
  bool _sessionFinalizing = false;
  bool _sessionSaved = false;
  late final LiveCalibrationController _calibrationController;

  BackgroundMonitoringController? _background;

  static const _checkpointEvery = 15;

  // Lifecycle
  @override
  void initState() {
    super.initState();
    _calibrationController =
        LiveCalibrationController()..addListener(_onCalibrationChanged);
    _modelSelectionRestore = _restoreModelSelection();
    unawaited(_refreshHomeSystemStatus());
    unawaited(_restoreAlertPreferences());
    _working.addListener(_onWorkingChanged);
    WidgetsBinding.instance.addObserver(this);
    // Pre-installed AI model: copied into place on first run (no download).
    unawaited(OnDeviceLlm.instance.refresh());
    unawaited(() async {
      await _working.restore();
      _appOpened();
    }());
  }

  @override
  void dispose() {
    _warningTimer?.cancel();
    _restTimer?.cancel();
    _demoTimer?.cancel();
    unawaited(_background?.stop());
    ModelCropRegion.current = null;
    DriverOverlay.current = null;
    WidgetsBinding.instance.removeObserver(this);
    _working
      ..removeListener(_onWorkingChanged)
      ..dispose();
    _calibrationController
      ..removeListener(_onCalibrationChanged)
      ..dispose();
    super.dispose();
  }

  // 1. Alerts & warning cards
  Future<void> _restoreAlertPreferences() async {
    try {
      final sound = await SessionDatabase.instance.getSetting(_alertSoundKey);
      final vibration = await SessionDatabase.instance.getSetting(
        _alertVibrationKey,
      );
      final demo = await SessionDatabase.instance.getSetting(
        DemoMode.settingKey,
      );
      final face = await SessionDatabase.instance.getSetting(
        FaceAnalysisSetting.settingKey,
      );
      if (!mounted) return;
      setState(() {
        if (sound != null) _alertSound = sound == 'true';
        if (vibration != null) _vibration = vibration == 'true';
        if (demo != null) DemoMode.enabled = demo == 'true';
        if (face != null) FaceAnalysisSetting.enabled = face == 'true';
      });
    } catch (error) {
      debugPrint('Alert preferences could not be restored: $error');
    }
  }

  Future<void> _refreshAlertCapabilities() async {
    final capabilities = await _alertService.capabilities();
    if (mounted) setState(() => _alertCapabilities = capabilities);
  }

  void _setAlertPreference({bool? sound, bool? vibration}) {
    setState(() {
      if (sound != null) _alertSound = sound;
      if (vibration != null) _vibration = vibration;
      _testAlertResult = null;
    });
    unawaited(() async {
      try {
        if (sound != null) {
          await SessionDatabase.instance.setSetting(_alertSoundKey, '$sound');
        }
        if (vibration != null) {
          await SessionDatabase.instance.setSetting(
            _alertVibrationKey,
            '$vibration',
          );
        }
      } catch (error) {
        debugPrint('Alert preference could not be saved: $error');
      }
    }());
  }

  Future<void> _testAlert() async {
    await _refreshAlertCapabilities();
    final delivery = await _alertService.alert(
      urgent: true,
      sound: _alertSound,
      vibration: _vibration,
    );
    if (!mounted) return;
    setState(() {
      _testAlertResult =
          !_alertSound && !_vibration
              ? 'Sound and vibration are both off.'
              : delivery.any
              ? 'Played: ${delivery.describe()}.'
              : 'Nothing played. Check the alarm volume and vibration settings.';
    });
  }

  void _raiseAlert(String eventType, DateTime detectedAt) {
    final category = tryCategoryForEventType(eventType);
    if (category == null) return;
    _escalation.record(category, detectedAt);
    if (category == DetectionEventCategory.fatigue &&
        _escalation.fatigueRestDue(detectedAt) &&
        _escalation.firstTime(WarningLevel.restFatigue)) {
      _restTimer?.cancel();
      _restTimer = Timer(
        WarningEscalation.displayFor,
        () => _suggestRest(WarningLevel.restFatigue, speak: true),
      );
    }
    if (!_alertPolicy.shouldAlert(detectedAt, category)) return;
    final level = _escalation.levelFor(category, detectedAt);
    if (category == DetectionEventCategory.fatigue) {
      _scoreAccumulator?.addDrowsyWarning(detectedAt);
    }
    unawaited(() async {
      final delivery = await _alertService.alert(
        urgent: AlertPolicy.isUrgent(category),
        sound: _alertSound,
        vibration: _vibration,
      );
      if (_activeSessionId case final id?) {
        unawaited(
          SessionDatabase.instance
              .insertAlert(
                AlertRecord(
                  sessionId: id,
                  alertedAt: detectedAt,
                  category: category.name,
                  eventType: eventType,
                  urgent: AlertPolicy.isUrgent(category),
                  soundPlayed: delivery.sound,
                  vibrationPlayed: delivery.vibration,
                ),
              )
              .catchError((Object e) => debugPrint('Alert save failed: $e')),
        );
      }
      if (!mounted || _page != _AppPage.monitoring) return;
      _updateBackgroundStatus(
        alertLabel:
            level == WarningLevel.fatigue2
                ? 'Persistent fatigue'
                : category.label,
      );
      _showWarning(DriverWarning(level, detectedAt));
      setState(() {
        _lastAlert = DriverAlert(
          eventType: eventType,
          category: category,
          at: detectedAt,
          delivery: delivery,
        );
      });
    }());
  }

  void _showWarning(DriverWarning warning) {
    _warningTimer?.cancel();
    // With a navigation (or any other) app in front, the card cannot be
    // seen, so the same warning also appears as a heads-up notification.
    final background = _background;
    if (background != null) {
      unawaited(
        background.warn(
          title: warning.title,
          message: warning.message,
          urgent: warning.level == WarningLevel.fatigue2,
        ),
      );
    }
    setState(() => _warning = warning);
    _warningTimer = Timer(WarningEscalation.displayFor, _clearWarning);
  }

  void _clearWarning() {
    _warningTimer?.cancel();
    _warningTimer = null;
    if (mounted && _warning != null) setState(() => _warning = null);
  }

  // Shows a rest suggestion or reminder if the session is still running.
  void _suggestRest(WarningLevel level, {required bool speak}) {
    if (!mounted || _page != _AppPage.monitoring || _sessionFinalizing) return;
    final card = DriverWarning(
      level,
      DateTime.now(),
      monitoredMinutes: _sessionSeconds ~/ 60,
    );
    unawaited(() async {
      final voice = card.voice;
      final spoken =
          speak && _alertSound && voice != null
              ? await _alertService.speak(voice)
              : false;
      await _alertService.alert(
        urgent: false,
        sound: _alertSound && !spoken,
        vibration: _vibration,
      );
    }());
    _updateBackgroundStatus(
      alertLabel:
          level == WarningLevel.restFatigue
              ? 'Rest suggestion'
              : 'Rest reminder',
    );
    _showWarning(card);
  }

  // Behaviour model selection & benchmarking
  Future<void> _restoreModelSelection() async {
    try {
      final saved = BehaviourModelOption.tryFromId(
        await SessionDatabase.instance.getSetting(_modelSettingKey),
      );
      if (saved != null &&
          saved != BehaviourModelService.instance.selectedModel) {
        await BehaviourModelService.instance.selectModel(saved);
      }
    } catch (error) {
      debugPrint('Saved model selection could not be restored: $error');
    }
  }

  // Benchmarking the on-device model: runs a few inference cycles and measures
  Future<void> _runBenchmark() async {
    if (_benchmarkRunning || _modelSwitching) return;
    setState(() {
      _benchmarkRunning = true;
      _benchmarkResult = null;
      _benchmarkError = null;
    });
    final service = BehaviourModelService.instance;
    InferencePerformanceSummary? result;
    String? error;
    try {
      if (!await service.loadBundledModel()) {
        error = 'Model is not loaded: ${service.runtimeDetail}';
      } else {
        result = await ModelBenchmark.run(
          model: service,
          encoder: AndroidCameraFrameEncoder(),
          modelId: service.selectedModel.id,
        );
      }
    } catch (e) {
      error = 'Benchmark failed: $e';
    }
    if (!mounted) return;
    setState(() {
      _benchmarkRunning = false;
      _benchmarkResult = result;
      _benchmarkError = error;
      if (result != null) _benchmarkByModel[result.modelId] = result;
    });
  }

  Future<void> _changeModel(BehaviourModelOption option) async {
    if (_modelSwitching ||
        option == BehaviourModelService.instance.selectedModel) {
      return;
    }
    setState(() {
      _modelSwitching = true;
      _homeModelStatus = 'Loading';
      _benchmarkResult = _benchmarkByModel[option.id];
      _benchmarkError = null;
    });
    final ready = await BehaviourModelService.instance.selectModel(option);
    try {
      await SessionDatabase.instance.setSetting(_modelSettingKey, option.id);
    } catch (error) {
      debugPrint('Model selection could not be saved: $error');
    }
    if (!mounted) return;
    setState(() {
      _modelSwitching = false;
      _homeModelStatus = ready ? 'Ready' : 'Unavailable';
    });
  }

  // 3. Home card & demo data
  Future<void> _refreshHomeSystemStatus() async {
    _homeCameraStatus = 'Checking';
    _homeModelStatus = 'Checking';
    _homeStorageStatus = 'Checking';
    if (mounted) setState(() {});

    unawaited(() async {
      try {
        final access = await DeviceCameraService().checkAccess();
        if (!mounted) return;
        setState(() {
          _homeCameraStatus = switch (access) {
            CameraAccess.granted => 'Allowed',
            CameraAccess.denied => 'Not allowed',
            CameraAccess.permanentlyDenied => 'Settings needed',
            CameraAccess.restricted => 'Restricted',
          };
        });
      } catch (_) {
        if (mounted) setState(() => _homeCameraStatus = 'Unavailable');
      }
    }());

    unawaited(() async {
      await _modelSelectionRestore;
      final ready = await BehaviourModelService.instance.loadBundledModel();
      if (mounted) {
        setState(() => _homeModelStatus = ready ? 'Ready' : 'Unavailable');
      }
    }());

    unawaited(_refreshHomeHistory());
  }

  Future<void> _refreshHomeHistory() async {
    try {
      final trends = SessionAnalytics.trends(
        sessions: await SessionDatabase.instance.getSessions(),
        eventCounts: await SessionDatabase.instance.getEventTypeCounts(),
      );
      if (mounted) {
        setState(() {
          _homeStorageStatus = 'Ready';
          _homeLastSession = trends.points.isEmpty ? null : trends.points.last;
        });
      }
      final data = await SessionDatabase.instance.loadDatasets();
      const analytics = BehaviourAnalytics();
      final week = DateRange.preset(RangePreset.last7, DateTime.now());
      final current = week.filter(data);
      final previous = week.previous!.filter(data);
      final insights = analytics.insights(
        current,
        previous: previous,
        limit: 1,
      );
      if (mounted) {
        setState(() {
          _homeWeek = current.isEmpty ? null : analytics.overview(current);
          _homePreviousWeek =
              previous.isEmpty ? null : analytics.overview(previous);
          _homeInsight = insights.isEmpty ? null : insights.first;
        });
      }
    } catch (error, stackTrace) {
      debugPrint('Local SQLite readiness check failed: $error\n$stackTrace');
      if (mounted) setState(() => _homeStorageStatus = 'Unavailable');
    }
  }

  void _returnHome() {
    setState(() => _page = _AppPage.home);
    unawaited(_refreshHomeSystemStatus());
  }

  String get _homeReadinessLabel {
    if (_homeCameraStatus == 'Checking' ||
        _homeModelStatus == 'Checking' ||
        _homeStorageStatus == 'Checking') {
      return 'Checking device';
    }
    if (_homeModelStatus != 'Ready' || _homeStorageStatus != 'Ready') {
      return 'Setup required';
    }
    if (_homeCameraStatus != 'Allowed') return 'Camera access needed';
    return 'Ready for Monitoring';
  }

  void _setDemoMode(bool value) {
    setState(() => DemoMode.enabled = value);
    unawaited(() async {
      try {
        await SessionDatabase.instance.setSetting(
          DemoMode.settingKey,
          '$value',
        );
      } catch (error) {
        debugPrint('Demo version setting could not be saved: $error');
      }
    }());
  }

  void _setFaceAnalysis(bool value) {
    setState(() => FaceAnalysisSetting.enabled = value);
    unawaited(() async {
      try {
        await SessionDatabase.instance.setSetting(
          FaceAnalysisSetting.settingKey,
          '$value',
        );
      } catch (error) {
        debugPrint('Face analysis setting could not be saved: $error');
      }
    }());
  }

  Future<String> _loadDemoData() async {
    final count = await seedDemoData(SessionDatabase.instance);
    await _refreshHomeHistory();
    return '$count demo sessions added. Open History & Trends to see them.';
  }

  Future<String> _removeDemoData() async {
    final count = await removeDemoData(SessionDatabase.instance);
    await _refreshHomeHistory();
    return count == 0
        ? 'No demo sessions to remove.'
        : '$count demo sessions removed. Your real sessions were kept.';
  }

  // Working status & simulated ride-hailing prompt (docs/04, 24 Nov 2026)
  void _onWorkingChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _appVisible = true;
        final opened = _hiddenAt != null;
        _hiddenAt = null;
        if (opened) {
          _appOpened();
        } else {
          _schedulePrompt();
        }
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _appVisible = false;
        _hiddenAt ??= DateTime.now();
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  // Called when the app is opened or returns to the foreground.
  void _appOpened() {
    if (!mounted) return;
    if (!_askOnOpen && _working.askOnAppOpen()) _askOnOpen = true;
    _schedulePrompt();
  }

  bool get _promptSafe =>
      _appVisible &&
      const {
        _AppPage.home,
        _AppPage.history,
        _AppPage.settings,
        _AppPage.summary,
        _AppPage.helpGuide,
      }.contains(_page);

  void _schedulePrompt() {
    if (!_askOnOpen && !_askStopWork) return;
    if (_promptShowing || _promptScheduled || !_promptSafe) return;
    _promptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _promptScheduled = false;
      unawaited(_askStopWork ? _showStopWorkPrompt() : _showOpenPrompt());
    });
  }

  bool _askStopWork = false;

  Future<void> _showStopWorkPrompt() async {
    if (!_askStopWork || _promptShowing || !_promptSafe || !mounted) return;
    _askStopWork = false;
    if (!_working.isWorking) return;
    _promptShowing = true;
    final stop = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder:
          (context) => const _RideHailingPrompt(
            title: 'Stopped working?',
            message:
                'Monitoring has ended. Have you finished ride-hailing work '
                'for now?',
            note: '',
            noLabel: 'Still working',
            yesLabel: 'Stop working',
            icon: Icons.flag_rounded,
          ),
    );
    _promptShowing = false;
    if (stop == true) await _working.endWorking();
    if (mounted) _schedulePrompt();
  }

  Future<void> _showOpenPrompt() async {
    if (!_askOnOpen || _promptShowing || !_promptSafe || !mounted) return;
    _askOnOpen = false;
    if (_working.isWorking) {
      _working.declineAtStartMonitoring(); // just clears the open question
      return;
    }
    _promptShowing = true;
    final start = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder:
          (context) => const _RideHailingPrompt(
            message: 'Are you starting ride-hailing work now?',
            note: '',
          ),
    );
    _promptShowing = false;
    if (start == true) {
      await _working.startWorking(WorkingSource.appOpen);
    } else {
      await _working.notNow();
    }
  }

  // Exports all saved sessions as CSV files in a ZIP archive.
  Future<String> _exportData() async {
    final sessions = await SessionDatabase.instance.loadExportSessions();
    if (sessions.isEmpty) return 'No saved sessions to export yet.';
    final files = sessionsCsv(
      sessions,
      workPeriods: await SessionDatabase.instance.getWorkPeriods(),
    );
    final d = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final saved = await DataExportService().saveZip(
      'roadaware_export_${d.year}-${two(d.month)}-${two(d.day)}.zip',
      files,
    );
    return saved
        ? 'Saved ${sessions.length} sessions as ${files.length} CSV files.'
        : 'Export cancelled. Nothing was saved.';
  }

  // 4. Calibration
  void _onCalibrationChanged() {
    if (!mounted) return;
    setState(() {
      if (_page == _AppPage.calibration &&
          _calibrationController.state.isComplete) {
        _page = _AppPage.calibrationComplete;
      }
    });
  }

  void _onFaceSnapshot(FacePlacementSnapshot snapshot) {
    _calibrationController.accept(snapshot);
  }

  void _startCalibration() {
    _demoTimer?.cancel();
    // Demo version: a short demo calibration with a typical baseline.
    DemoMode.enabled
        ? _calibrationController.startDemo()
        : _calibrationController.start();
    setState(() {
      _page = _AppPage.calibration;
    });
  }

  // 5. Monitoring session
  Future<void> _startMonitoring() async {
    _demoTimer?.cancel();
    _askOnOpen = false;

    final faceAnalysis = FaceAnalysisSetting.enabled;
    final calibration = _calibrationController.state.result;
    if (faceAnalysis && calibration == null) return;
    final modelReady = await BehaviourModelService.instance.loadBundledModel();
    if (!mounted) return;
    if (!modelReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'The on-device detection model is unavailable. Monitoring did not start.',
          ),
        ),
      );
      return;
    }
    _modelReady = true;
    _sessionFaceAnalysis = faceAnalysis;
    _sessionWorking = _working.isWorking;
    _sessionWorkingSource =
        _working.isWorking ? _working.current?.source.wireName : null;
    _cameraReady = false;
    _behaviourSnapshot = BehaviourDetectionSnapshot.waiting;
    _temporalRiskRules =
        faceAnalysis ? TemporalRiskRules(calibration: calibration!) : null;
    _temporalRiskSnapshot = const TemporalRiskSnapshot.unavailable();
    _activeSessionId = null;
    _sessionStartedAt = null;
    _sessionStartOperation = null;
    _eventWriteQueue = Future<void>.value();
    _eventTracker = null;
    _pendingSessionDetection = null;
    _fatigueEventCount = 0;
    _distractionEventCount = 0;
    _scoreAccumulator = null;
    _lighting.reset();
    _resetDriverTracking(calibration: faceAnalysis ? calibration : null);
    _contextTimeline = null;
    _openEvents.clear();
    _sessionBlinkCount = 0;
    _finalRiskScore = null;
    _finalRiskBreakdown = null;
    _alertPolicy.reset();
    _escalation.reset();
    _restTimer?.cancel();
    _clearWarning();
    _lastAlert = null;
    unawaited(_refreshAlertCapabilities());
    _inferenceTracker = InferencePerformanceTracker(
      BehaviourModelService.instance.selectedModel.id,
    );
    _finalPerformance = null;
    _activeTemporalEvents.clear();
    _lastEventAt.clear();
    _pendingTemporalEvents.clear();
    _localStorageError = null;
    _sessionFinalizing = false;
    _sessionSaved = false;
    _sessionSeconds = 0;
    unawaited(_background?.stop());
    _background = BackgroundMonitoringController(
      onPlacement: _onMonitoringFaceSnapshot,
      onDetection: _onBehaviourDetectionChanged,
      onCameraActive: _setCameraReady,
      onEndRequested: _stopMonitoring,
    );
    setState(() => _page = _AppPage.monitoring);
  }

  void _onMonitoringCameraStatus(CameraPreviewStatus status) {
    if (_background?.inBackground ?? false) return;
    _setCameraReady(status == CameraPreviewStatus.ready);
  }

  void _setCameraReady(bool ready) {
    if (_page != _AppPage.monitoring || !mounted || _sessionFinalizing) return;
    if (_cameraReady == ready) return;
    _demoTimer?.cancel();
    _cameraReady = ready;
    if (ready) {
      _beginLocalSessionRecord();
      final background = _background;
      if (background != null && !background.isActive) {
        unawaited(_startBackgroundMonitoring(background));
      }
      _demoTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _page != _AppPage.monitoring || !_cameraReady) {
          return timer.cancel();
        }
        setState(() => _sessionSeconds++);
        _updateBackgroundStatus();
        if (WarningEscalation.restDue(_sessionSeconds)) {
          _suggestRest(
            WarningLevel.rest,
            speak: _escalation.firstTime(WarningLevel.rest),
          );
        }
        if (_sessionSeconds % _checkpointEvery == 0) {
          unawaited(_checkpointSession());
        }
      });
    } else {
      _updateContext(DateTime.now());
      _temporalRiskRules?.reset();
      _activeTemporalEvents.clear();
      _temporalRiskSnapshot = const TemporalRiskSnapshot.unavailable();
      _behaviourSnapshot = const BehaviourDetectionSnapshot(
        status: BehaviourDetectionStatus.stopped,
      );
    }
    setState(() {});
  }

  void _stopMonitoring() {
    _clearWarning();
    _restTimer?.cancel();
    if (_sessionFinalizing) return;
    _sessionFinalizing = true;
    _closeOpenEvents(DateTime.now());
    _closeContext(DateTime.now());
    ModelCropRegion.current = null;
    DriverOverlay.current = null;
    _demoTimer?.cancel();
    _temporalRiskRules?.reset();
    final background = _background;
    _background = null;
    unawaited(background?.stop());
    unawaited(_finalizeLocalSession());
  }

  Future<void> _startBackgroundMonitoring(
    BackgroundMonitoringController background,
  ) async {
    await background.start();
    if (!mounted || !identical(_background, background)) return;
    _updateBackgroundStatus();
    if (!background.bubbleAllowed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: const Text(
            'To see a monitoring bubble over Google Maps, allow '
            '"Display over other apps".',
          ),
          action: SnackBarAction(
            label: 'Allow',
            onPressed: () => unawaited(const MonitoringBubble().openSettings()),
          ),
        ),
      );
    }
  }

  // Updates the background monitoring status and bubble text.
  void _updateBackgroundStatus({String? alertLabel}) {
    final background = _background;
    if (background == null || !background.isActive) return;
    final minutes = (_sessionSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (_sessionSeconds % 60).toString().padLeft(2, '0');
    final String title;
    if (alertLabel != null) {
      title = '⚠ $alertLabel detected';
    } else if (_lighting.issue case final issue?) {
      title = '⚠ ${issue.label} · detection paused';
    } else if (_sessionFaceAnalysis &&
        _cameraReady &&
        !_driverTracking.available) {
      title = '⚠ Driver not identified · monitoring unavailable';
    } else if (_cameraReady) {
      title = '● Monitoring · $minutes:$seconds';
    } else {
      title = 'Monitoring paused';
    }
    unawaited(
      background.update(
        title: title,
        detail:
            '$_fatigueEventCount fatigue · '
            '$_distractionEventCount distraction',
        alert: alertLabel != null,
      ),
    );
  }

  // 6. Detections → events
  void _onBehaviourDetectionChanged(BehaviourDetectionSnapshot snapshot) {
    if (!mounted || _page != _AppPage.monitoring || _sessionFinalizing) return;
    final completed =
        snapshot.status == BehaviourDetectionStatus.detections ||
        snapshot.status == BehaviourDetectionStatus.noDetections;
    if (completed && snapshot.timing != null) {
      _inferenceTracker?.add(snapshot.timing!);
    }
    final driverUnavailable =
        _sessionFaceAnalysis && completed && !_driverTracking.available;
    if (_sessionFaceAnalysis && completed && !driverUnavailable) {
      final owned = _ownership.driverDetections(
        snapshot.detections,
        _driverTracking,
      );
      snapshot = BehaviourDetectionSnapshot(
        status:
            owned.isEmpty
                ? BehaviourDetectionStatus.noDetections
                : BehaviourDetectionStatus.detections,
        detections: owned,
        updatedAt: snapshot.updatedAt,
        timing: snapshot.timing,
        crop: snapshot.crop,
      );
    }
    setState(() => _behaviourSnapshot = snapshot);
    if (!completed) return;
    if (driverUnavailable) {
      if (_eventTracker == null) {
        _pendingSessionDetection = null;
      } else {
        _recordDetectionEpisodes(
          BehaviourDetectionSnapshot(
            status: BehaviourDetectionStatus.noDetections,
            updatedAt: snapshot.updatedAt,
          ),
        );
      }
      return;
    }

    if (_lighting.paused) {
      if (_eventTracker == null) {
        _pendingSessionDetection = null;
      } else {
        _recordDetectionEpisodes(
          BehaviourDetectionSnapshot(
            status: BehaviourDetectionStatus.noDetections,
            updatedAt: snapshot.updatedAt,
          ),
        );
      }
      return;
    }
    // TEMP diagnostic (18 Nov 2026): model turning results. Debug only.
    if (kDebugMode && snapshot.detections.isNotEmpty) {
      debugPrint(
        '[HeadPose] model=${snapshot.detections.map((d) => '${d.className}:${(d.confidence * 100).round()}').join(',')} '
        'turnRecent=${_temporalRiskSnapshot.turnAngleRecent}',
      );
    }
    final classes =
        snapshot.detections
            .map((detection) => _canonicalClass(detection.className))
            .where(_modelClassConfirmed)
            .toSet();
    _scoreAccumulator?.addInference(
      snapshot.updatedAt ?? DateTime.now(),
      fatigue: classes.any(
        (t) => tryCategoryForEventType(t) == DetectionEventCategory.fatigue,
      ),
      distraction: classes.any(
        (t) => tryCategoryForEventType(t) == DetectionEventCategory.distraction,
      ),
    );
    if (_eventTracker == null) {
      _pendingSessionDetection = snapshot;
      return;
    }
    _recordDetectionEpisodes(snapshot);
  }

  void _onMonitoringFaceSnapshot(FacePlacementSnapshot snapshot) {
    if (!mounted || _page != _AppPage.monitoring || _sessionFinalizing) return;
    final detectedAt = DateTime.now();
    final wasPaused = _lighting.paused;
    _lighting.update(snapshot.frameBrightness, detectedAt);
    if (wasPaused != _lighting.paused) _updateBackgroundStatus();
    final lightingOk = !_lighting.paused;
    // Face analysis off: frames give brightness only, no face rules.
    final rules = _temporalRiskRules;
    if (rules == null) {
      if (wasPaused != _lighting.paused) setState(() {});
      return;
    }
    // Only the selected driver's face is measured (calibration locking).
    final faceFrame =
        snapshot.status == FacePlacementStatus.visible ||
        snapshot.status == FacePlacementStatus.multipleFaces ||
        snapshot.status == FacePlacementStatus.noFace;
    _driverTracking = _driverTracker.update(
      faceFrame ? snapshot.faces : const [],
      detectedAt,
    );
    DriverOverlay.current = _driverTracking;
    _noteDriverReturn();
    final updated = rules.update(
      snapshot,
      behaviour: _behaviourSnapshot,
      timestamp: detectedAt,
      driverSelected: true,
      driverFace: _driverTracking.driver,
    );
    ModelCropRegion.current = _roi.update(
      _driverTracking,
      detectedAt,
      yawDeviation: updated.yawDeviation,
      pitchDeviation: updated.pitchDeviation,
    );
    _visiblePassengers = _passengerCount.update(_driverTracking, detectedAt);
    _updateContext(detectedAt);
    // Each new completed blink is placed in its minute for the blink rate.
    for (var i = _sessionBlinkCount; i < rules.sessionBlinkCount; i++) {
      _scoreAccumulator?.addBlink(DateTime.now());
    }
    _sessionBlinkCount = rules.sessionBlinkCount;
    // TEMP diagnostic (18 Nov 2026): why turning is not detected. Debug only.
    if (kDebugMode) {
      final face = snapshot.faces.length == 1 ? snapshot.faces.single : null;
      final gap =
          _headPoseLogAt == null
              ? '-'
              : '${detectedAt.difference(_headPoseLogAt!).inMilliseconds}';
      _headPoseLogAt = detectedAt;
      debugPrint(
        '[HeadPose] gap=${gap}ms status=${snapshot.status.name} '
        'faces=${snapshot.faces.length} '
        'yaw=${face?.headYawDegrees?.toStringAsFixed(1)} '
        'pitch=${face?.headPitchDegrees?.toStringAsFixed(1)} '
        'ear=${face?.leftEyeOpenRatio?.toStringAsFixed(2)} '
        'baseYaw=${rules.calibration.baseline.averageYaw.toStringAsFixed(1)} '
        'usable=${updated.inputUsable} '
        'devDur=${updated.headDeviationDuration.inMilliseconds} '
        'away=${updated.lookingAway} turnRecent=${updated.turnAngleRecent}',
      );
    }

    _recordTemporalCue(
      'drowsy_eye',
      lightingOk && updated.drowsyEye,
      detectedAt,
      confidence: updated.drowsyEyeConfidence ?? 1,
    );
    // Nodding from ML Kit alone: a completed down-and-up movement.
    final nod = updated.nodCycle;
    if (lightingOk && nod != null) {
      _recordCompletedCue('nodding', nod.start, nod.end);
    }
    _recordTemporalCue(
      'turning',
      lightingOk && updated.lookingAway,
      detectedAt,
    );
    setState(() => _temporalRiskSnapshot = updated);
  }

  void _recordTemporalCue(
    String eventType,
    bool active,
    DateTime detectedAt, {
    double confidence = 1,
  }) {
    if (!active) {
      if (!_activeTemporalEvents.remove(eventType)) return;
      if (_activeSessionId == null) {
        final i = _pendingTemporalEvents.lastIndexWhere(
          (e) => e.eventType == eventType && e.endedAt == null,
        );
        if (i >= 0) {
          final e = _pendingTemporalEvents[i];
          _pendingTemporalEvents[i] = (
            eventType: e.eventType,
            detectedAt: e.detectedAt,
            confidence: e.confidence,
            endedAt: detectedAt,
          );
        }
        return;
      }
      _endEvent(eventType, _EventSource.face, detectedAt);
      return;
    }
    if (!_activeTemporalEvents.add(eventType)) return;
    if (_activeSessionId == null) {
      _pendingTemporalEvents.add((
        eventType: eventType,
        detectedAt: detectedAt,
        confidence: confidence,
        endedAt: null,
      ));
      return;
    }
    _enqueueDetectionEvent(
      eventType,
      detectedAt,
      confidence: confidence,
      source: _EventSource.face,
    );
  }

  void _recordCompletedCue(String eventType, DateTime start, DateTime end) {
    if (_activeSessionId == null) {
      _pendingTemporalEvents.add((
        eventType: eventType,
        detectedAt: start,
        confidence: 1,
        endedAt: end,
      ));
      return;
    }
    _enqueueDetectionEvent(
      eventType,
      start,
      confidence: 1,
      source: _EventSource.face,
    );
    _endEvent(eventType, _EventSource.face, end);
  }

  void _noteDriverReturn() {
    switch (_driverTracking.status) {
      case DriverTrackingStatus.lost:
        _driverWasLost = true;
        _reselectDriver();
      case DriverTrackingStatus.tracked:
        _driverWasLost = false;
      default:
        break;
    }
  }

  void _resetDriverTracking({CalibrationResult? calibration}) {
    _driverWasLost = false;
    _driverTracker.reset();
    if (calibration?.driverBounds case final bounds?) {
      _driverTracker.lockTo(bounds, trackingId: calibration!.driverTrackingId);
    }
    _driverTracking =
        _sessionFaceAnalysis
            ? _driverTracker.snapshot
            : DriverTrackingSnapshot.off;
    DriverOverlay.current = _sessionFaceAnalysis ? _driverTracking : null;
    _roi.reset();
    _passengerCount.reset();
    _visiblePassengers = null;
    ModelCropRegion.current = null;
  }

  void _reselectDriver() {
    if (!_sessionFaceAnalysis) return;
    _driverTracker.reset();
    _driverTracking = _driverTracker.snapshot;
    DriverOverlay.current = _driverTracking;
    _temporalRiskRules?.reset();
    _activeTemporalEvents.clear();
    _temporalRiskSnapshot = const TemporalRiskSnapshot.unavailable();
    _roi.reset();
    _passengerCount.reset();
    _visiblePassengers = null;
    ModelCropRegion.current = null;
    setState(() {});
  }

  MonitoringContext _currentContext() => MonitoringContext(
    passengerStatus: PassengerStatus.fromCount(_visiblePassengers),
    visiblePassengers: _visiblePassengers,
    driverTracked: _driverTracking.available,
    calibration: 'locked',
    valid: _driverTracking.available && _cameraReady && !_lighting.paused,
  );

  void _updateContext(DateTime at) {
    final timeline = _contextTimeline;
    if (timeline == null || _sessionFinalizing) return;
    final change = timeline.update(_currentContext(), at);
    if (change.closed case final closed?) _saveSegment(closed);
    if (change.opened case final opened?) {
      _eventWriteQueue = _eventWriteQueue.then((_) async {
        try {
          opened.id = await SessionDatabase.instance.insertContextSegment(
            opened,
          );
        } catch (error) {
          debugPrint('Context segment could not be saved: $error');
        }
      });
    }
  }

  void _saveSegment(ContextSegment segment) {
    _eventWriteQueue = _eventWriteQueue.then((_) async {
      try {
        await SessionDatabase.instance.updateContextSegment(segment);
      } catch (error) {
        debugPrint('Context segment could not be updated: $error');
      }
    });
  }

  void _closeContext(DateTime at) {
    final closed = _contextTimeline?.close(at);
    _contextTimeline = null;
    if (closed != null) _saveSegment(closed);
  }

  void _recordDetectionEpisodes(BehaviourDetectionSnapshot snapshot) {
    final tracker = _eventTracker;
    if (tracker == null) return;
    // drowsy_eye, nodding and turning are saved (and alert) only when the
    // face measurements confirm them.
    final detections = snapshot.detections
        .where((d) => _modelClassConfirmed(_canonicalClass(d.className)))
        .toList(growable: false);
    final confirmedSnapshot =
        snapshot.status == BehaviourDetectionStatus.detections
            ? BehaviourDetectionSnapshot(
              status:
                  detections.isEmpty
                      ? BehaviourDetectionStatus.noDetections
                      : BehaviourDetectionStatus.detections,
              detections: detections,
              updatedAt: snapshot.updatedAt,
            )
            : snapshot;
    final events = tracker.consume(confirmedSnapshot);
    final at = snapshot.updatedAt ?? DateTime.now();
    for (final ended in tracker.lastEnded) {
      _endEvent(ended, _EventSource.model, at);
    }
    if (events.isEmpty) return;
    // Episodes starting together: fatigue first, so it takes the alert.
    final ordered = List.of(events)..sort(
      (a, b) => AlertPolicy.priority(
        tryCategoryForEventType(a.eventType),
      ).compareTo(AlertPolicy.priority(tryCategoryForEventType(b.eventType))),
    );
    for (final event in ordered) {
      _enqueueDetectionEvent(
        event.eventType,
        event.detectedAt,
        confidence: event.confidence,
        source: _EventSource.model,
      );
    }
    setState(() {});
  }

  void _enqueueDetectionEvent(
    String eventType,
    DateTime detectedAt, {
    required double confidence,
    required _EventSource source,
  }) {
    final sessionId = _activeSessionId;
    if (sessionId == null) return;
    final previous = _lastEventAt[eventType];
    if (previous != null &&
        detectedAt.difference(previous).abs() < duplicateEventWindow) {
      return;
    }
    _lastEventAt[eventType] = detectedAt;
    final stillOpen = _openEvents[eventType];
    if (stillOpen != null) _endEvent(eventType, stillOpen.source, detectedAt);
    final open = _OpenEvent(source, detectedAt);
    _openEvents[eventType] = open;
    _scoreAccumulator?.addEpisode(eventType, detectedAt);
    final event = DetectionEvent(
      sessionId: sessionId,
      eventType: eventType,
      detectedAt: detectedAt,
      confidence: confidence,
      passengerContext:
          _sessionFaceAnalysis
              ? PassengerStatus.fromCount(_visiblePassengers).wireName
              : null,
    );
    if (_isFatigueEvent(eventType)) {
      _fatigueEventCount++;
    } else {
      _distractionEventCount++;
    }
    _eventWriteQueue = _eventWriteQueue.then((_) async {
      try {
        open.rowId = await SessionDatabase.instance.insertDetectionEvent(event);
      } catch (_) {
        _localStorageError =
            'Some detection events could not be saved on this device.';
        if (mounted) setState(() {});
      }
    });
    _raiseAlert(eventType, detectedAt);
  }

  void _endEvent(String eventType, _EventSource source, DateTime endedAt) {
    final open = _openEvents[eventType];
    if (open == null || open.source != source) return;
    _openEvents.remove(eventType);
    final durationMs = endedAt.difference(open.startedAt).inMilliseconds;
    _scoreAccumulator?.addEpisodeDuration(
      eventType,
      open.startedAt,
      durationMs,
    );
    _eventWriteQueue = _eventWriteQueue.then((_) async {
      final id = open.rowId;
      if (id == null) return;
      try {
        await SessionDatabase.instance.updateEventDuration(
          id,
          durationMs < 0 ? 0 : durationMs,
        );
      } catch (_) {
        // The event stays saved without a duration.
      }
    });
  }

  void _closeOpenEvents(DateTime at) {
    for (final entry in _openEvents.entries.toList()) {
      _endEvent(entry.key, entry.value.source, at);
    }
  }

  bool _modelClassConfirmed(String canonicalClass) {
    if (!_sessionFaceAnalysis) return true;
    final risk = _temporalRiskSnapshot;
    return switch (canonicalClass) {
      'drowsy_eye' => risk.eyeClosureConfirmed,
      'nodding' => risk.nodAngleRecent,
      'turning' => risk.turnAngleRecent,
      _ => true,
    };
  }

  bool _isFatigueEvent(String eventType) =>
      tryCategoryForEventType(eventType) == DetectionEventCategory.fatigue;

  String _canonicalClass(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_');

  // 7. Saving the session
  void _beginLocalSessionRecord() {
    if (_sessionStartOperation != null || _activeSessionId != null) return;
    final startedAt = DateTime.now();
    _sessionStartedAt = startedAt;
    _scoreAccumulator = SessionScoreAccumulator(startedAt: startedAt);
    final operation = SessionDatabase.instance.insertSession(
      SessionRecord(
        title: 'Monitoring session',
        startedAt: startedAt,
        durationMinutes: 0,
        coveragePercent: 0,
        summary: 'Monitoring session in progress.',
        faceAnalysis: _sessionFaceAnalysis,
        working: _sessionWorking,
        workingSource: _sessionWorkingSource,
      ),
    );
    _sessionStartOperation = operation;
    unawaited(_completeLocalSessionStart(operation));
  }

  Future<void> _completeLocalSessionStart(Future<int> operation) async {
    try {
      final sessionId = await operation;
      _activeSessionId = sessionId;
      _eventTracker = DetectionEventTracker(sessionId: sessionId);
      if (_sessionFaceAnalysis && !_sessionFinalizing) {
        _contextTimeline = ContextTimeline(sessionId: sessionId);
        _updateContext(DateTime.now());
      }
      final pending = _pendingSessionDetection;
      _pendingSessionDetection = null;
      if (pending != null) _recordDetectionEpisodes(pending);
      final pendingTemporalEvents = List.of(_pendingTemporalEvents);
      _pendingTemporalEvents.clear();
      for (final event in pendingTemporalEvents) {
        _enqueueDetectionEvent(
          event.eventType,
          event.detectedAt,
          confidence: event.confidence,
          source: _EventSource.face,
        );
        if (event.endedAt case final endedAt?) {
          _endEvent(event.eventType, _EventSource.face, endedAt);
        }
      }
      if (mounted) setState(() {});
    } catch (_) {
      _localStorageError =
          'Local session recording is unavailable; detections are not being saved.';
      if (mounted) setState(() {});
    }
  }

  // Returns the percentage of the session that has been scored, or 0 if no score is available.
  int _coveragePercent(SessionRiskScore? score) {
    if (score == null || _sessionSeconds <= 0) return 0;
    return (score.observedMs / (_sessionSeconds * 1000) * 100).round().clamp(
      0,
      100,
    );
  }

  Future<void> _checkpointSession() {
    final operation = _checkpointOperation.then((_) => _writeCheckpoint());
    _checkpointOperation = operation.catchError((_) {});
    return operation;
  }

  Future<void> _writeCheckpoint() async {
    final id = _activeSessionId;
    final startedAt = _sessionStartedAt;
    if (id == null || startedAt == null || _sessionFinalizing) return;
    final score = _scoreAccumulator?.result();
    if (_contextTimeline?.open case final open?) _saveSegment(open);
    try {
      await SessionDatabase.instance.updateSession(
        SessionRecord(
          id: id,
          title: 'Monitoring session',
          startedAt: startedAt,
          durationMinutes: _sessionSeconds ~/ 60,
          durationSeconds: _sessionSeconds,
          coveragePercent: _coveragePercent(score),
          summary:
              '$_fatigueEventCount fatigue and $_distractionEventCount '
              'distraction episodes recorded locally.',
          riskLevelAtEnd: SessionRiskScoreMapping.levelForSafetyScore(
            score?.score,
          ),
          riskScoreAtEnd: score?.score,
          faceAnalysis: _sessionFaceAnalysis,
          working: _sessionWorking,
          workingSource: _sessionWorkingSource,
        ),
      );
      if (score != null && !_sessionFinalizing && _sessionSeconds % 60 == 0) {
        await SessionDatabase.instance.saveScoreBreakdown(id, score);
      }
    } catch (error) {
      debugPrint('Session checkpoint failed: $error');
    }
  }

  Future<void> _finalizeLocalSession() async {
    final startOperation = _sessionStartOperation;
    if (startOperation != null) {
      try {
        await startOperation;
      } catch (_) {
        // The failure is reflected in the summary's local-storage status.
      }
    }
    await _eventWriteQueue;
    await _checkpointOperation;
    final id = _activeSessionId;
    final startedAt = _sessionStartedAt;
    final score = _scoreAccumulator?.result();
    _finalRiskScore = score?.score;
    _finalRiskBreakdown = score;
    final performance = _inferenceTracker?.summarize();
    _finalPerformance = performance;
    final finalRiskLevel = SessionRiskScoreMapping.levelForSafetyScore(
      score?.score,
    );
    if (id != null && startedAt != null) {
      try {
        await SessionDatabase.instance.updateSession(
          SessionRecord(
            id: id,
            title: 'Monitoring session',
            startedAt: startedAt,
            durationMinutes: _sessionSeconds ~/ 60,
            durationSeconds: _sessionSeconds,
            coveragePercent: _coveragePercent(score),
            summary:
                '$_fatigueEventCount fatigue and $_distractionEventCount distraction episodes recorded locally.',
            riskLevelAtEnd: finalRiskLevel,
            riskScoreAtEnd: score?.score,
            faceAnalysis: _sessionFaceAnalysis,
            working: _sessionWorking,
            workingSource: _sessionWorkingSource,
          ),
        );
        _sessionSaved = _localStorageError == null;
      } catch (_) {
        _localStorageError =
            'The session summary could not be saved on this device.';
      }
      if (score != null) {
        try {
          await SessionDatabase.instance.saveScoreBreakdown(id, score);
        } catch (error) {
          // The final score is saved with the session; only the breakdown
          // would be missing from Session Details.
          debugPrint('Score breakdown could not be saved: $error');
        }
      }
      if (performance != null) {
        try {
          await SessionDatabase.instance.saveModelPerformance(id, performance);
        } catch (error) {
          // Latency figures are diagnostic; the session itself is still saved.
          debugPrint('Model performance could not be saved: $error');
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _reviewedSession = null;
      _page = _AppPage.summary;
      _askStopWork = _working.isWorking;
    });
  }

  // 8. Navigation
  void _openHistory() => setState(() => _page = _AppPage.history);

  void _openSettings() {
    setState(() {
      _testAlertResult = null;
      _page = _AppPage.settings;
    });
    unawaited(_refreshAlertCapabilities());
  }

  void _selectTab(AppTab tab) {
    switch (tab) {
      case AppTab.home:
        if (_page != _AppPage.home) _returnHome();
      case AppTab.history:
        if (_page != _AppPage.history) _openHistory();
      case AppTab.settings:
        if (_page != _AppPage.settings) _openSettings();
    }
  }

  void _openSavedSession(SessionRecord session) => setState(() {
    _reviewedSession = session;
    _page = _AppPage.summary;
  });

  void _closeSummary() {
    if (_reviewedSession != null) return _openHistory();
    _returnHome();
  }

  _AppPage _helpReturnPage = _AppPage.settings;

  void _openHelp() => setState(() {
    _helpReturnPage = _page;
    _page = _AppPage.helpGuide;
  });

  void _back() {
    if (_page == _AppPage.calibration) _demoTimer?.cancel();
    setState(() {
      _page = switch (_page) {
        _AppPage.helpGuide => _helpReturnPage,
        _AppPage.setup => _AppPage.home,
        _AppPage.calibration => _AppPage.setup,
        _AppPage.calibrationComplete => _AppPage.calibration,
        _AppPage.summary =>
          _reviewedSession != null ? _AppPage.history : _AppPage.home,
        _ => _AppPage.home,
      };
    });
    if (_page == _AppPage.home) unawaited(_refreshHomeSystemStatus());
  }

  // 9. Build
  @override
  Widget build(BuildContext context) {
    final page = switch (_page) {
      _AppPage.home => HomePage(
        cameraStatus: _homeCameraStatus,
        modelStatus: _homeModelStatus,
        storageStatus: _homeStorageStatus,
        readinessLabel: _homeReadinessLabel,
        onStart: () => setState(() => _page = _AppPage.setup),
        lastSession: _homeLastSession,
        onOpenLastSession: _openSavedSession,
        week: _homeWeek,
        previousWeek: _homePreviousWeek,
        insight: _homeInsight,
        working: _working.current,
        onStartWork:
            () => unawaited(_working.startWorking(WorkingSource.manual)),
        onEndWork: () => unawaited(_working.endWorking()),
      ),
      _AppPage.helpGuide => HelpGuidePage(
        onBack: () => setState(() => _page = _helpReturnPage),
      ),
      _AppPage.settings => SettingsPage(
        onOpenHelp: _openHelp,
        alertSound: _alertSound,
        vibration: _vibration,
        onAlertSoundChanged: (v) => _setAlertPreference(sound: v),
        onVibrationChanged: (v) => _setAlertPreference(vibration: v),
        alertCapabilities: _alertCapabilities,
        testAlertResult: _testAlertResult,
        onTestAlert: _testAlert,
        selectedModel: BehaviourModelService.instance.selectedModel,
        modelStatus: _homeModelStatus,
        modelSwitching: _modelSwitching,
        onModelChanged: _changeModel,
        runtimeDetail: BehaviourModelService.instance.runtimeDetail,
        benchmarkRunning: _benchmarkRunning,
        benchmarkResult: _benchmarkResult,
        benchmarkError: _benchmarkError,
        benchmarkByModel: _benchmarkByModel,
        onRunBenchmark: _runBenchmark,
        demoMode: DemoMode.enabled,
        onDemoModeChanged: _setDemoMode,
        faceAnalysis: FaceAnalysisSetting.enabled,
        onFaceAnalysisChanged: _setFaceAnalysis,
        onLoadDemoData: _loadDemoData,
        onRemoveDemoData: _removeDemoData,
        onExportData: _exportData,
      ),
      _AppPage.setup => SetupPage(
        onBack: _back,
        onContinue:
            FaceAnalysisSetting.enabled ? _startCalibration : _startMonitoring,
      ),
      _AppPage.calibration => CalibrationPage(
        state: _calibrationController.state,
        onBack: _back,
        onRestart: _startCalibration,
        onContinue: _startMonitoring,
        onFaceSnapshot: _onFaceSnapshot,
      ),
      _AppPage.calibrationComplete => CalibrationCompletePage(
        onBack: _back,
        onStart: _startMonitoring,
        result: _calibrationController.state.result!,
      ),
      _AppPage.monitoring => MonitoringPage(
        elapsedSeconds: _sessionSeconds,
        modelReady: _modelReady,
        cameraReady: _cameraReady,
        behaviourSnapshot: _behaviourSnapshot,
        temporalRiskSnapshot: _temporalRiskSnapshot,
        modelLabel: BehaviourModelOption.labelForId(
          BehaviourModelService.instance.selectedModel.id,
        ),
        latestInferenceMs: _inferenceTracker?.latestMs,
        meanInferenceMs: _inferenceTracker?.meanMs,
        lastAlert: _lastAlert,
        warning: _warning,
        onDismissWarning: _clearWarning,
        alertSoundOn: _alertSound,
        vibrationOn: _vibration,
        localRecordStatus:
            _localStorageError ??
            (_activeSessionId == null
                ? _cameraReady
                    ? 'Preparing local session record…'
                    : 'Local session recording starts when the camera is ready.'
                : 'Session events are saved on this device.'),
        onCameraStatusChanged: _onMonitoringCameraStatus,
        onBehaviourDetectionChanged: _onBehaviourDetectionChanged,
        onFaceSnapshot: _onMonitoringFaceSnapshot,
        lightingIssue: _lighting.issue,
        faceAnalysisOn: _sessionFaceAnalysis,
        driverTracking: _driverTracking.status,
        visiblePassengers: _visiblePassengers,
        roiActive: ModelCropRegion.current != null,
        driverSearchingAgain:
            _driverWasLost &&
            _driverTracking.status != DriverTrackingStatus.tracked,
        working: _sessionWorking,
        onStop: _stopMonitoring,
      ),
      _AppPage.summary => switch (_reviewedSession) {
        final saved? => SummaryPage(
          key: ValueKey('saved-${saved.id}'),
          sessionId: saved.id,
          durationSeconds: saved.elapsedSeconds,
          fatigueEventCount: 0,
          distractionEventCount: 0,
          sessionSaved: true,
          finalRiskScore: saved.riskScoreAtEnd,
          riskBreakdown: null,
          performance: null,
          fromHistory: true,
          onOpenHelp: _openHelp,
          onBack: _closeSummary,
          onDone: _closeSummary,
          onHistory: _openHistory,
        ),
        null => SummaryPage(
          key: ValueKey('finished-$_activeSessionId'),
          sessionId: _activeSessionId,
          durationSeconds: _sessionSeconds,
          fatigueEventCount: _fatigueEventCount,
          distractionEventCount: _distractionEventCount,
          sessionSaved: _sessionSaved,
          finalRiskScore: _finalRiskScore,
          riskBreakdown: _finalRiskBreakdown,
          performance: _finalPerformance,
          onOpenHelp: _openHelp,
          onBack: _closeSummary,
          onDone: _closeSummary,
          onHistory: _openHistory,
        ),
      },
      _AppPage.history => HistoryPage(onOpenSession: _openSavedSession),
    };

    final tab = switch (_page) {
      _AppPage.home => AppTab.home,
      _AppPage.history => AppTab.history,
      _AppPage.settings => AppTab.settings,
      _ => null,
    };

    _schedulePrompt();
    return PopScope(
      canPop: tab == null || tab == AppTab.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && tab != null) _returnHome();
      },
      child: Scaffold(
        backgroundColor: _Palette.bg,
        body: page,
        bottomNavigationBar:
            tab == null
                ? null
                : AppTabBar(selected: tab, onSelected: _selectTab),
      ),
    );
  }
}

enum _EventSource { model, face }

class _OpenEvent {
  _OpenEvent(this.source, this.startedAt);

  final _EventSource source;
  final DateTime startedAt;

  int? rowId;
}
