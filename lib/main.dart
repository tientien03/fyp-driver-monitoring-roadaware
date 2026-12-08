import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'app_shell.dart';
import 'features/background_monitoring.dart';
import 'features/demo_mode.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MonitoringNotification.init();
  FlutterForegroundTask.initCommunicationPort();
  await DemoMode.init();
  runApp(const RoadAwareApp());
}

class RoadAwareApp extends StatelessWidget {
  const RoadAwareApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RoadAware',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      builder:
          (context, child) => Stack(
            children: [
              child!,
              ValueListenableBuilder<bool>(
                valueListenable: DemoMode.notifier,
                builder:
                    (context, demo, _) =>
                        demo
                            ? const IgnorePointer(
                              child: Banner(
                                message: 'DEMO',
                                location: BannerLocation.topEnd,
                                color: Color(0xFFE08A1E),
                                child: SizedBox.expand(),
                              ),
                            )
                            : const SizedBox.shrink(),
              ),
            ],
          ),
      home: const AppShell(),
    );
  }
}
