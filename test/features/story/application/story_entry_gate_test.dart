import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart';
import 'package:omao_app/features/device/application/providers/device_history_providers.dart';
import 'package:omao_app/features/story/application/services/story_entry_gate.dart';

void main() {
  const cachedVerified = User(
    id: 'user-1',
    phone: '13800000000',
    isVerified: true,
    verificationStatus: VerificationStatus.verified,
  );
  const remoteVerified = cachedVerified;

  testWidgets(
    'story.entry.gate.refreshes-remote-verification-before-device-history',
    (tester) async {
      final auth = _FixedAuthNotifier(cachedVerified, remoteVerified);
      var historyReads = 0;

      await _pumpGate(
        tester,
        auth: auth,
        hasEverConnected: () async {
          historyReads += 1;
          return true;
        },
      );

      await tester.tap(find.text('进入剧情'));
      await tester.pumpAndSettle();

      expect(auth.refreshCalls, 1);
      expect(auth.preserveVerifiedArguments, [false]);
      expect(historyReads, 1);
      expect(find.text('结果：放行'), findsOneWidget);
    },
  );

  testWidgets(
    'story.entry.gate.blocks-before-device-history-when-remote-verification-is-not-approved',
    (tester) async {
      final auth = _FixedAuthNotifier(
        cachedVerified,
        const User(
          id: 'user-1',
          phone: '13800000000',
          verificationStatus: VerificationStatus.unverified,
        ),
      );
      var historyReads = 0;

      await _pumpGate(
        tester,
        auth: auth,
        hasEverConnected: () async {
          historyReads += 1;
          return true;
        },
      );

      await tester.tap(find.text('进入剧情'));
      await tester.pumpAndSettle();

      expect(auth.refreshCalls, 1);
      expect(historyReads, 0);
      expect(find.text('认证提示'), findsOneWidget);
    },
  );

  testWidgets('story.entry.gate.blocks-when-remote-device-history-is-empty', (
    tester,
  ) async {
    await _pumpGate(
      tester,
      auth: _FixedAuthNotifier(cachedVerified, remoteVerified),
      hasEverConnected: () async => false,
      deviceBindings: () async => [_binding],
    );

    await tester.tap(find.text('进入剧情'));
    await tester.pumpAndSettle();

    // A successful authoritative empty response must not be bypassed by a
    // stale local binding.
    expect(find.text('未连接设备'), findsOneWidget);
    expect(find.text('结果：放行'), findsNothing);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('结果：拦截'), findsOneWidget);
  });

  testWidgets(
    'story.entry.resolved-binding.allows-offline-fallback',
    (tester) async {
      await _pumpGate(
        tester,
        auth: _FixedAuthNotifier(cachedVerified, remoteVerified),
        hasEverConnected: () => Future<bool>.error(Exception('offline')),
        deviceBindings: () async => [_binding],
      );

      await tester.tap(find.text('进入剧情'));
      await tester.pumpAndSettle();

      expect(find.text('结果：放行'), findsOneWidget);
    },
  );

  testWidgets(
    'story.entry.legacy-binding.blocks-offline-fallback',
    (tester) async {
      await _pumpGate(
        tester,
        auth: _FixedAuthNotifier(cachedVerified, remoteVerified),
        hasEverConnected: () => Future<bool>.error(Exception('offline')),
        deviceBindings: () async => [_legacyBinding],
      );

      await tester.tap(find.text('进入剧情'));
      await tester.pumpAndSettle();

      expect(find.text('未连接设备'), findsOneWidget);
      expect(find.text('结果：放行'), findsNothing);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('结果：拦截'), findsOneWidget);
    },
  );
}

final _binding = DeviceBinding(
  deviceId: 'device-1',
  logicalDeviceId: 'logical-1',
  profileId: 'story.profile',
  deviceName: 'OMAO',
  boundAt: DateTime(2026),
  identityStatus: DeviceBindingIdentityStatus.resolved,
);

final _legacyBinding = DeviceBinding(
  deviceId: 'legacy-device',
  deviceName: 'Legacy OMAO',
  boundAt: DateTime(2026),
);

Future<void> _pumpGate(
  WidgetTester tester, {
  required _FixedAuthNotifier auth,
  required Future<bool> Function() hasEverConnected,
  Future<List<DeviceBinding>> Function()? deviceBindings,
}) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [
        authNotifierProvider.overrideWith(() => auth),
        hasEverConnectedDeviceProvider.overrideWith((_) => hasEverConnected()),
        activeDeviceBindingsProvider.overrideWith(
          (_) async =>
              deviceBindings == null ? const <DeviceBinding>[] : await deviceBindings(),
        ),
      ],
      child: const MaterialApp(home: _StoryEntryGateHarness()),
    ),
  );
}

class _FixedAuthNotifier extends AuthNotifier {
  _FixedAuthNotifier(this.initialUser, this.remoteUser);

  final User? initialUser;
  final User? remoteUser;
  int refreshCalls = 0;
  final preserveVerifiedArguments = <bool>[];

  @override
  AsyncValue<User?> build() => AsyncData(initialUser);

  @override
  Future<User?> refreshCurrentUser({
    bool preserveVerifiedOnStaleResponse = true,
  }) async {
    refreshCalls += 1;
    preserveVerifiedArguments.add(preserveVerifiedOnStaleResponse);
    return remoteUser;
  }
}

class _StoryEntryGateHarness extends ConsumerStatefulWidget {
  const _StoryEntryGateHarness();

  @override
  ConsumerState<_StoryEntryGateHarness> createState() =>
      _StoryEntryGateHarnessState();
}

class _StoryEntryGateHarnessState
    extends ConsumerState<_StoryEntryGateHarness> {
  bool? _allowed;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () async {
                final allowed = await StoryEntryGate.check(context, ref);
                if (mounted) setState(() => _allowed = allowed);
              },
              child: const Text('进入剧情'),
            ),
            if (_allowed != null) Text('结果：${_allowed! ? '放行' : '拦截'}'),
          ],
        ),
      ),
    );
  }
}
