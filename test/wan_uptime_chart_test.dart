import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiaomi_router_firewall/services/wan_uptime_history.dart';
import 'package:xiaomi_router_firewall/ui/widgets/wan_uptime_chart.dart';

void main() {
  testWidgets('空采样显示暂无采样', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: WanUptimeChart(samples: [])),
      ),
    );
    expect(find.text('暂无采样'), findsOneWidget);
  });

  testWidgets('短时间窗显示分钟前标签', (tester) async {
    final now = DateTime.now();
    final samples = [
      WanUptimeSample(
        atMs: now.subtract(const Duration(minutes: 8)).millisecondsSinceEpoch,
        online: true,
        rxBps: 1000,
        txBps: 200,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 720,
            child: WanUptimeChart(
              samples: samples,
              window: const Duration(minutes: 15),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('15分钟前'), findsOneWidget);
    expect(find.text('现在'), findsOneWidget);
  });

  testWidgets('有采样时显示网速图例', (tester) async {
    final now = DateTime.now();
    final samples = [
      WanUptimeSample(
        atMs: now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
        online: true,
        rxBps: 2.5 * 1000 * 1000,
        txBps: 300 * 1000,
      ),
      WanUptimeSample(
        atMs: now.subtract(const Duration(minutes: 4)).millisecondsSinceEpoch,
        online: false,
        rxBps: 1200,
        txBps: 200,
      ),
      WanUptimeSample(
        atMs: now.subtract(const Duration(seconds: 8)).millisecondsSinceEpoch,
        online: true,
        rxBps: 80 * 1000,
        txBps: 12 * 1000,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 720, child: WanUptimeChart(samples: samples)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('下行'), findsOneWidget);
    expect(find.text('上行'), findsOneWidget);
    expect(find.text('有网'), findsOneWidget);
    expect(find.text('断网'), findsOneWidget);
    expect(find.text('未记录'), findsOneWidget);
    expect(find.text('暂无采样'), findsNothing);
  });
}
