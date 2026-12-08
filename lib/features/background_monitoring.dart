import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'camera.dart';
import 'detection.dart';
import 'face_placement.dart';

class BackgroundCameraFeed implements CameraFeed, BehaviourDetectionFeed {
  BackgroundCameraFeed({
    MethodChannel methods = const MethodChannel('roadaware/background_camera'),
    EventChannel frames = const EventChannel(
      'roadaware/background_camera/frames',
    ),
  }) : _methods = methods,
       _frames = frames;

  final MethodChannel _methods;
  final EventChannel _frames;
  final FacePlacementController _placement = FacePlacementController(
    AndroidFaceAnalyzer(),
  );
  final BehaviourDetectionController _behaviour = BehaviourDetectionController(
    BehaviourModelService.instance,
    AndroidCameraFrameEncoder(),
  );
  StreamSubscription<Object?>? _sub;
  VoidCallback? _onError;
  bool _closed = false;

  @override
  ValueListenable<FacePlacementSnapshot> get placement => _placement;

  @override
  ValueListenable<BehaviourDetectionSnapshot> get behaviourDetections =>
      _behaviour;

  /// Opens the background camera; throws if Android refuses it.
  Future<void> start() async {
    await _placement.initialize();
    _sub = _frames.receiveBroadcastStream().listen(
      _onFrame,
      onError: (_) => _onError?.call(),
    );
    await _methods.invokeMethod<bool>('start');
  }

  void _onFrame(Object? event) {
    if (_closed || event is! Map) return;
    final frame = FaceAnalysisFrame(
      bytes: event['bytes'] as Uint8List,
      width: event['width'] as int,
      height: event['height'] as int,
      rotation: event['rotation'] as int,
    );
    _placement.process(() => frame);
    _behaviour.process(() => frame);
  }

  @override
  Widget buildPreview() => const SizedBox.shrink();

  @override
  void setErrorHandler(VoidCallback handler) => _onError = handler;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub?.cancel();
    try {
      await _methods.invokeMethod<void>('stop');
    } on PlatformException catch (error) {
      debugPrint('Background camera stop failed: $error');
    }
    await Future.wait([_placement.close(), _behaviour.close()]);
  }
}

class MonitoringBubble {
  const MonitoringBubble([
    this._channel = const MethodChannel('roadaware/monitoring_bubble'),
  ]);

  final MethodChannel _channel;

  /// Whether "Display over other apps" is allowed.
  Future<bool> canShow() async =>
      await _channel.invokeMethod<bool>('canShow') ?? false;

  Future<void> openSettings() => _channel.invokeMethod('openSettings');

  Future<bool> show() async =>
      await _channel.invokeMethod<bool>('show') ?? false;

  Future<void> update({
    required String title,
    required String detail,
    bool alert = false,
  }) => _channel.invokeMethod('update', {
    'title': title,
    'detail': detail,
    'alert': alert,
  });

  Future<void> hide() => _channel.invokeMethod('hide');
}

class WarningNotification {
  const WarningNotification([
    this._channel = const MethodChannel('roadaware/warning_notification'),
  ]);

  final MethodChannel _channel;

  /// False when Android blocked notifications (nothing was shown).
  Future<bool> show({
    required String title,
    required String message,
    bool urgent = false,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('show', {
            'title': title,
            'message': message,
            'urgent': urgent,
          }) ??
          false;
    } on PlatformException catch (error) {
      debugPrint('Warning notification failed: $error');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> cancel() async {
    try {
      await _channel.invokeMethod('cancel');
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }
}

class MonitoringNotification {
  const MonitoringNotification._();

  static const endActionId = 'end_session';

  /// Call once at app start, before any session.
  static void init() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'monitoring_status',
        channelName: 'Monitoring status',
        channelDescription: 'Shown while driver monitoring runs.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true, // keep the CPU awake for the background camera
        allowAutoRestart: false,
        stopWithTask: true,
      ),
    );
  }

  static Future<bool> start() async {
    try {
      if (await FlutterForegroundTask.checkNotificationPermission() !=
          NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
      final result = await FlutterForegroundTask.startService(
        serviceTypes: [ForegroundServiceTypes.camera],
        notificationTitle: 'Driver monitoring active',
        notificationText: 'Camera monitoring is running on this phone.',
        notificationButtons: const [
          NotificationButton(id: endActionId, text: 'End session'),
        ],
        callback: _monitoringCallback,
      );
      return result is ServiceRequestSuccess;
    } catch (error) {
      debugPrint('Monitoring notification could not start: $error');
      return false;
    }
  }

  static Future<void> update(String text) async {
    try {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'Driver monitoring active',
        notificationText: text,
      );
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }
}

@pragma('vm:entry-point')
void _monitoringCallback() =>
    FlutterForegroundTask.setTaskHandler(_MonitoringTaskHandler());

/// Runs in the service isolate: forwards notification taps to the app.
class _MonitoringTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) =>
      FlutterForegroundTask.sendDataToMain(id);

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
}

// Controls the background camera, bubble and notification while another app
class BackgroundMonitoringController with WidgetsBindingObserver {
  BackgroundMonitoringController({
    required this.onPlacement,
    required this.onDetection,
    required this.onCameraActive,
    required this.onEndRequested,
    MonitoringBubble bubble = const MonitoringBubble(),
    WarningNotification warnings = const WarningNotification(),
  }) : _bubble = bubble,
       _warnings = warnings;

  final ValueChanged<FacePlacementSnapshot> onPlacement;
  final ValueChanged<BehaviourDetectionSnapshot> onDetection;

  /// Background camera started (true) or could not start (false).
  final ValueChanged<bool> onCameraActive;

  /// The driver pressed End session on the notification.
  final VoidCallback onEndRequested;
  final MonitoringBubble _bubble;
  final WarningNotification _warnings;

  bool _active = false;
  bool _inBackground = false;
  bool _bubbleAllowed = false;
  bool _notificationShown = false;
  BackgroundCameraFeed? _feed;
  VoidCallback? _releaseCamera;
  Future<void> _transitions = Future.value();
  String _title = 'Monitoring';
  String _detail = '';
  DateTime? _notificationUpdatedAt;

  bool get isActive => _active;
  bool get inBackground => _inBackground;
  bool get notificationShown => _notificationShown;
  bool get bubbleAllowed => _bubbleAllowed;
  bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> start() async {
    if (_active || !_supported) return;
    _active = true;
    WidgetsBinding.instance.addObserver(this);
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    _notificationShown = await MonitoringNotification.start();
    _bubbleAllowed = await _bubble.canShow();
  }

  void _onTaskData(Object data) {
    if (data == MonitoringNotification.endActionId) onEndRequested();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_active) return;
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _transitions = _transitions.then((_) => _enterBackground());
      case AppLifecycleState.resumed:
        _transitions = _transitions.then((_) => _enterForeground());
      default:
        break;
    }
  }

  Future<void> _enterBackground() async {
    if (!_active || _inBackground) return;
    _inBackground = true;
    _bubbleAllowed = await _bubble.canShow();
    if (_bubbleAllowed) {
      await _bubble.show();
      await _bubble.update(title: _title, detail: _detail);
    }
    _releaseCamera = CameraOwnership.holdForBackground();
    final feed = BackgroundCameraFeed();
    _feed = feed;
    feed.placement.addListener(() => onPlacement(feed.placement.value));
    feed.behaviourDetections.addListener(
      () => onDetection(feed.behaviourDetections.value),
    );
    feed.setErrorHandler(() => onCameraActive(false));
    try {
      await feed.start();
      onCameraActive(true);
    } catch (error) {
      debugPrint('Background camera unavailable: $error');
      onCameraActive(false);
      await update(title: 'Monitoring paused', detail: 'Camera unavailable');
    }
  }

  Future<void> _enterForeground() async {
    if (!_inBackground) return;
    _inBackground = false;
    // Back in RoadAware: the in-app warning card takes over.
    await _warnings.cancel();
    if (_bubbleAllowed) await _bubble.hide();
    final feed = _feed;
    _feed = null;
    await feed?.close();
    _releaseCamera?.call();
    _releaseCamera = null;
  }

 
  Future<bool> warn({
    required String title,
    required String message,
    bool urgent = false,
  }) async {
    if (!_active || !_inBackground) return false;
    return _warnings.show(title: title, message: message, urgent: urgent);
  }

  /// Updates the bubble (immediately) and notification (at most every 5 s).
  Future<void> update({
    required String title,
    required String detail,
    bool alert = false,
  }) async {
    if (!_active) return;
    _title = title;
    _detail = detail;
    if (_inBackground && _bubbleAllowed) {
      await _bubble.update(title: title, detail: detail, alert: alert);
    }
    final now = DateTime.now();
    final last = _notificationUpdatedAt;
    if (_notificationShown &&
        (alert ||
            last == null ||
            now.difference(last) >= const Duration(seconds: 5))) {
      _notificationUpdatedAt = now;
      await MonitoringNotification.update('$title · $detail');
    }
  }

  Future<void> stop() async {
    if (!_active) return;
    _active = false;
    WidgetsBinding.instance.removeObserver(this);
    FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    await (_transitions = _transitions.then((_) => _enterForeground()));
    await _warnings.cancel();
    await MonitoringNotification.stop();
    _notificationShown = false;
  }
}
