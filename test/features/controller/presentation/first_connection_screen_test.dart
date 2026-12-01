import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_connection_orchestrator.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/presentation/screens/first_connection_screen.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_device_connect_item.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_page_shell.dart';
import 'package:omao_app/shared/widgets/omao_back_button.dart';

void main() {
  testWidgets(
    'controller.first-connection.internal-app-bar-keeps-content-below-toolbar',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerConnectionFlowProvider.overrideWith(
              () => _FirstConnectionFlow(),
            ),
          ],
          child: const MaterialApp(home: FirstConnectionScreen()),
        ),
      );
      await tester.pump();

      expect(find.byType(ControllerPageShell), findsOneWidget);
      expect(find.text('控制'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.first-connection.back'),
        findsOneWidget,
      );
      expect(tester.getSize(find.byType(AppBar)).height, 56);
      expect(tester.getSize(find.byType(OmaoBackButton)), const Size(40, 40));
      expect(tester.getTopLeft(find.byType(OmaoBackButton)).dx, 20);
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        Colors.transparent,
      );
      expect(find.text('暂无已配对设备，快快添加吧～'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('controller.connect-device.content-excludes-page-chrome', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => _FirstConnectionFlow(),
          ),
        ],
        child: const MaterialApp(home: ControllerConnectDevicePage()),
      ),
    );
    await tester.pump();

    expect(find.byType(Scaffold), findsNothing);
    expect(find.byType(AppBar), findsNothing);
    expect(
      find.bySemanticsIdentifier('controller.first-connection.start'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('controller.content.connect-device'),
      findsOneWidget,
    );
    expect(find.text('暂无已配对设备，快快添加吧～'), findsOneWidget);
  });

  testWidgets('controller.connect-device.initial-content.scrolls', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => _FirstConnectionFlow(),
          ),
        ],
        child: const MaterialApp(
          home: SizedBox(height: 504, child: ControllerConnectDevicePage()),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('initial-content')), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'controller.connect-device.initial-content.separates-connect-action',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerConnectionFlowProvider.overrideWith(
              () => _FirstConnectionFlow(),
            ),
          ],
          child: const MaterialApp(home: FirstConnectionScreen()),
        ),
      );
      await tester.pump();

      final initialContent = find.byKey(const ValueKey('initial-content'));
      final connectAction = find.bySemanticsIdentifier(
        'controller.first-connection.start',
      );

      expect(
        tester.getTopLeft(connectAction).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(initialContent).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('controller.connect-device.connecting-keeps-connection-content', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => _ConnectingFlow(),
          ),
        ],
        child: const MaterialApp(home: ControllerConnectDevicePage()),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('searching-content')), findsOneWidget);
    expect(find.byKey(const ValueKey('initial-content')), findsNothing);
    expect(find.text('设备搜索中...'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('controller.connect-device.connecting-keeps-activity-animation', (
    tester,
  ) async {
    late _ScanningToConnectingFlow flow;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => flow = _ScanningToConnectingFlow(),
          ),
        ],
        child: const MaterialApp(home: ControllerConnectDevicePage()),
      ),
    );
    await tester.pump();

    final rotation = find.byType(RotationTransition);
    await tester.pump(const Duration(seconds: 1));
    flow.beginConnecting();
    await tester.pump();
    final before = tester.widget<RotationTransition>(rotation).turns.value;
    await tester.pump(const Duration(seconds: 1));
    final after = tester.widget<RotationTransition>(rotation).turns.value;

    expect(after, isNot(before));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'controller.connect-device.connecting-on-entry.starts-activity-animation',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerConnectionFlowProvider.overrideWith(
              () => _ConnectingFlow(),
            ),
          ],
          child: const MaterialApp(home: ControllerConnectDevicePage()),
        ),
      );
      await tester.pump();

      final rotation = find.byType(RotationTransition);
      final before = tester.widget<RotationTransition>(rotation).turns.value;
      await tester.pump(const Duration(seconds: 1));
      final after = tester.widget<RotationTransition>(rotation).turns.value;

      expect(after, isNot(before));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'controller.connect-device.connection-terminal.restores-initial-content',
    (tester) async {
      late _ConnectingFlow flow;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerConnectionFlowProvider.overrideWith(
              () => flow = _ConnectingFlow(),
            ),
          ],
          child: const MaterialApp(home: ControllerConnectDevicePage()),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('searching-content')), findsOneWidget);

      flow.finishDisconnected();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('initial-content')), findsOneWidget);
      expect(find.byKey(const ValueKey('searching-content')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('controller.connect-device.start-begins-scan-and-shows-search', (
    tester,
  ) async {
    late _RecordingConnectionFlow flow;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => flow = _RecordingConnectionFlow(),
          ),
        ],
        child: const MaterialApp(home: ControllerConnectDevicePage()),
      ),
    );
    await tester.pump();

    await tester.tap(
      find.bySemanticsIdentifier('controller.first-connection.start'),
    );
    await tester.pump();

    expect(flow.startScanCalls, 1);
    expect(find.text('设备搜索中...'), findsOneWidget);
  });

  testWidgets('controller.first-connection.back-stops-active-scan', (
    tester,
  ) async {
    late _RecordingConnectionFlow flow;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerConnectionFlowProvider.overrideWith(
            () => flow = _RecordingConnectionFlow(isSearching: true),
          ),
        ],
        child: const MaterialApp(home: FirstConnectionScreen()),
      ),
    );
    await tester.pump();

    await tester.tap(
      find.bySemanticsIdentifier('controller.first-connection.back'),
    );
    await tester.pump();

    expect(flow.stopScanCalls, 1);
  });

  testWidgets(
    'controller.connect-device.candidate-selection-forwards-candidate',
    (tester) async {
      final firstCandidate = DeviceDiscoveryCandidate(
        ref: DeviceDiscoveryCandidateRef.forTesting(candidateId: 'device-one'),
        displayName: 'OMAO ONE',
        rssi: -40,
      );
      final secondCandidate = DeviceDiscoveryCandidate(
        ref: DeviceDiscoveryCandidateRef.forTesting(candidateId: 'device-mio'),
        displayName: 'OMAO MIO',
        rssi: -42,
      );
      late _RecordingConnectionFlow flow;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerConnectionFlowProvider.overrideWith(
              () =>
                  flow = _RecordingConnectionFlow(
                    isSearching: true,
                    isAwaitingDeviceSelection: true,
                    candidates: [firstCandidate, secondCandidate],
                  ),
            ),
          ],
          child: const MaterialApp(home: ControllerConnectDevicePage()),
        ),
      );
      await tester.pump();

      expect(
        find.bySemanticsIdentifier(
          'controller.connection.connect.1.device-mio',
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(ControllerDeviceConnectItem).last,
          matching: find.text('连接'),
        ),
      );
      await tester.pump();

      expect(flow.connectedCandidates, [secondCandidate]);
    },
  );
}

class _FirstConnectionFlow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() => const ControllerConnectionFlowState(
    connectionStatus: DeviceConnectionStatus.disconnected,
  );
}

class _ConnectingFlow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() => const ControllerConnectionFlowState(
    connectionStatus: DeviceConnectionStatus.connecting,
  );

  void finishDisconnected() {
    state = state.copyWith(
      connectionStatus: DeviceConnectionStatus.disconnected,
    );
  }
}

class _ScanningToConnectingFlow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() => const ControllerConnectionFlowState(
    connectionStatus: DeviceConnectionStatus.disconnected,
    isSearching: true,
  );

  void beginConnecting() {
    state = state.copyWith(
      connectionStatus: DeviceConnectionStatus.connecting,
      isSearching: false,
    );
  }
}

class _RecordingConnectionFlow extends ControllerConnectionFlowController {
  _RecordingConnectionFlow({
    this.isSearching = false,
    this.isAwaitingDeviceSelection = false,
    this.candidates = const [],
  });

  final bool isSearching;
  final bool isAwaitingDeviceSelection;
  final List<DeviceDiscoveryCandidate> candidates;
  var startScanCalls = 0;
  var stopScanCalls = 0;
  final connectedCandidates = <DeviceDiscoveryCandidate>[];

  @override
  ControllerConnectionFlowState build() => ControllerConnectionFlowState(
    connectionStatus: DeviceConnectionStatus.disconnected,
    isSearching: isSearching,
    isAwaitingDeviceSelection: isAwaitingDeviceSelection,
    devices: candidates,
  );

  @override
  Future<void> startScan({
    OmaoProductId? targetProduct,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    startScanCalls++;
    state = state.copyWith(isSearching: true);
  }

  @override
  Future<void> stopScan({bool clearDevices = true}) async {
    stopScanCalls++;
    state = state.copyWith(isSearching: false);
  }

  @override
  Future<void> connectCandidate(DeviceDiscoveryCandidate candidate) async {
    connectedCandidates.add(candidate);
  }
}
