// Demo version switch (Settings → Demo version).
//
// When on, it shows the synthetic demo sessions panel in Settings, the
// illustrated demo driver in the camera preview, and a "DEMO" corner ribbon.
// None of these creates detections, scores or alerts. It is on by default on
// the Android emulator (VM) and off on a real phone. The driver's choice is
// saved in app_settings under [settingKey].

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DemoMode {
  DemoMode._();

  static const settingKey = 'demo_mode';
  static const _channel = MethodChannel('roadaware/device');
  static bool _isEmulator = false;

  /// Current state; widgets listen to it so the switch applies at once.
  static final ValueNotifier<bool> notifier = ValueNotifier(false);

  static bool get enabled => notifier.value;
  static set enabled(bool value) => notifier.value = value;

  /// True when the app runs on an Android emulator.
  static bool get isEmulator => _isEmulator;

  /// Detects the emulator once at startup and uses it as the default.
  /// Errors and non-Android platforms count as a real device.
  static Future<void> init() async {
    try {
      _isEmulator = await _channel.invokeMethod<bool>('isEmulator') ?? false;
    } catch (_) {
      _isEmulator = false;
    }
    notifier.value = _isEmulator;
  }
}
