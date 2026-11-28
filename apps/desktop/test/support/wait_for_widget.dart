import 'package:flutter_test/flutter_test.dart';

// File I/O and the external codec complete outside Flutter's fake test clock.
Future<void> waitForWidget(WidgetTester tester, Finder target) async {
  final elapsed = Stopwatch()..start();
  while (target.evaluate().isEmpty) {
    if (elapsed.elapsed > const Duration(seconds: 20))
      fail('Timed out waiting for $target');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}
