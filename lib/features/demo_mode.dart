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

  static final ValueNotifier<bool> notifier = ValueNotifier(false);

  static bool get enabled => notifier.value;
  static set enabled(bool value) => notifier.value = value;

  static bool get isEmulator => _isEmulator;

  static Future<void> init() async {
    try {
      _isEmulator = await _channel.invokeMethod<bool>('isEmulator') ?? false;
    } catch (_) {
      _isEmulator = false;
    }
    notifier.value = _isEmulator;
  }
}
