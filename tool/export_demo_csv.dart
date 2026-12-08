import 'dart:io';

import 'package:driver_monitoring/data/demo_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('export demo data CSV', () {
    final sessions = buildDemoSessions(now: DateTime(2026, 11, 20, 12));
    final dir = Directory('docs/demo_data')..createSync(recursive: true);
    final files = demoDataCsv(sessions);
    for (final MapEntry(:key, :value) in files.entries) {
      File('${dir.path}/$key').writeAsStringSync(value);
    }
    // ignore: avoid_print
    print('Wrote ${files.length} files to ${dir.path}');
  });
}
