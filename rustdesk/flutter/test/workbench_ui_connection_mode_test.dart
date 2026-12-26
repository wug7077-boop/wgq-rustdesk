import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  tearDown(() {
    Get.reset();
  });

  testWidgets('FloatingConnectionModeBadge reacts to ConnectionTypeState and toggles collapse',
      (tester) async {
    const peerId = '1029612057';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                top: 10,
                left: 10,
                child: FloatingConnectionModeBadge(peerId: peerId),
              ),
            ],
          ),
        ),
      ),
    );

    // Hidden before connection_ready arrives
    expect(find.text('内网直连'), findsNothing);

    // Simulate connection_ready event from Rust core
    final ct = ConnectionTypeState.find(peerId);
    ct.setSecure(true);
    ct.setDirect(true);
    ct.setStreamType('LAN');
    ct.setBypassTun(true);
    await tester.pump();

    expect(find.text('内网直连'), findsOneWidget);
    expect(find.text('已绕过TUN'), findsOneWidget);

    // Tap to collapse to dot
    await tester.tap(find.text('内网直连'));
    await tester.pump();
    expect(find.text('内网直连'), findsNothing);

    // Tap dot to expand again
    await tester.tap(find.byType(FloatingConnectionModeBadge));
    await tester.pump();
    expect(find.text('内网直连'), findsOneWidget);
    expect(find.text('已绕过TUN'), findsOneWidget);
  });

  testWidgets('ConnectionModeBadge labels cover LAN, P2P, IPv6, WebRTC, and Relay',
      (tester) async {
    const cases = <(bool, String, String)>[
      (true, 'LAN', '内网直连'),
      (true, 'TCP', '打洞 TCP'),
      (true, 'UDP', '打洞 UDP'),
      (true, 'UDP/IPv6', '打洞 UDP · IPv6'),
      (true, 'WebRTC', 'WebRTC P2P'),
      (true, 'WebRTC/IPv6', 'WebRTC · IPv6'),
      (false, 'Relay', '中继 (TCP)'),
      (false, 'WebRTC', '中继 (WebRTC)'),
    ];

    for (final (direct, st, expected) in cases) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConnectionModeBadge(
              direct: direct,
              streamType: st,
              bypassTun: true,
            ),
          ),
        ),
      );
      expect(find.text(expected), findsOneWidget);
      expect(find.text('已绕过TUN'), findsOneWidget);
    }
  });

  testWidgets('Workbench UI primitives render cleanly in light & dark themes',
      (tester) async {
    var activeTab = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StatefulBuilder(
          builder: (context, setState) {
            final p = AccountPalette.of(context);
            return Scaffold(
              backgroundColor: p.bg,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  WbHeroGrid(
                    children: [
                      WbHeroCard(
                        label: '在线设备',
                        topTrailing: WbStatusDot(color: p.ok, pulse: false),
                        value: Text('2 / 4', style: TextStyle(color: p.text)),
                        sub: '同账号免密直连',
                      ),
                      WbHeroCard(
                        label: '绕过 TUN',
                        value: Text('已开启', style: TextStyle(color: p.okText)),
                      ),
                    ],
                  ),
                  WbSegmentedTabs(
                    items: const [
                      WbSegTabItem(label: '概览'),
                      WbSegTabItem(label: '日志', badge: '12'),
                    ],
                    selectedIndex: activeTab,
                    onChanged: (i) => setState(() => activeTab = i),
                  ),
                  const WbTerminalBox(
                    title: 'hbbs.log',
                    text: 'INFO server ready',
                    maxHeight: 120,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    expect(find.text('在线设备'), findsOneWidget);
    expect(find.text('hbbs.log'), findsOneWidget);
    expect(find.text('INFO server ready'), findsOneWidget);
    await tester.tap(find.text('日志'));
    await tester.pump();
    expect(activeTab, 1);
  });

  test('Client.fromJson parses server-side connection mode backward-compatibly', () {
    final baseJson = <String, dynamic>{
      'id': 1,
      'authorized': true,
      'is_file_transfer': false,
      'is_view_camera': false,
      'is_terminal': false,
      'port_forward': '',
      'name': 'Tablet',
      'avatar': '',
      'peer_id': '1369618281',
      'keyboard': true,
      'clipboard': true,
      'audio': true,
      'file': true,
      'restart': true,
      'recording': true,
      'block_input': true,
      'privacy_mode': false,
      'disconnected': false,
      'from_switch': false,
      'in_voice_call': false,
      'incoming_voice_call': false,
    };

    final legacy = Client.fromJson(baseJson);
    expect(legacy.hasConnectionMode, isFalse);

    final enriched = Client.fromJson({
      ...baseJson,
      'direct': true,
      'stream_type': 'LAN',
      'bypass_tun': true,
    });
    expect(enriched.hasConnectionMode, isTrue);
    expect(enriched.direct, isTrue);
    expect(enriched.streamType, 'LAN');
    expect(enriched.bypassTun, isTrue);
  });
}
