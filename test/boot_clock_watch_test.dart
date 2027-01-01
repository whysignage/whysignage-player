import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/boot_clock_watch.dart';

void main() {
  testWidgets('a clock correction triggers one retry, ordinary uptime does not', (tester) async {
    var wall = DateTime.utc(2026, 8, 14);
    var elapsed = Duration.zero;
    final watch = BootClockWatch(now: () => wall, elapsed: () => elapsed);
    var count = 0;
    watch.start(() => count++);
    elapsed = const Duration(minutes: 2);
    wall = wall.add(elapsed);
    await tester.pump(const Duration(seconds: 2));
    expect(count, 0);
    wall = DateTime.utc(2027, 1, 1);
    await tester.pump(const Duration(seconds: 6));
    expect(count, 1);
    watch.cancel();
    wall = wall.add(const Duration(hours: 1));
    await tester.pump(const Duration(seconds: 4));
    expect(count, 1);
  });

  testWidgets('correction during bootstrap is detected after registration', (tester) async {
    var wall = DateTime.utc(2026, 8, 14);
    final watch = BootClockWatch(now: () => wall, elapsed: () => Duration.zero);
    var count = 0;
    wall = DateTime.utc(2027, 1, 1);
    watch.start(() => count++);
    await tester.pump(const Duration(seconds: 2));
    expect(count, 1);
    watch.cancel();
  });
}
