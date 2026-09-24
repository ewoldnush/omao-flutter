import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/application/services/verification_guard.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';

void main() {
  const unverified = User(
    id: 'user-1',
    phone: '13812345678',
    verificationStatus: VerificationStatus.unverified,
  );
  const verified = User(
    id: 'user-1',
    phone: '13812345678',
    isVerified: true,
    verificationStatus: VerificationStatus.verified,
  );

  testWidgets('auth.verification-guard.gates-entry', (tester) async {
    await _pumpGuard(tester, initialUser: null, refreshedUser: null);
    await tester.tap(find.text('检查实名认证'));
    await tester.pump();

    expect(find.text('结果：拦截'), findsOneWidget);

    await _pumpGuard(tester, initialUser: verified, refreshedUser: verified);
    await tester.tap(find.text('检查实名认证'));
    await tester.pump();

    expect(find.text('结果：放行'), findsOneWidget);

    await _pumpGuard(tester, initialUser: unverified, refreshedUser: verified);
    await tester.tap(find.text('检查实名认证'));
    await tester.pump();

    expect(find.text('结果：放行'), findsOneWidget);
  });

  testWidgets('auth.verification-guard.force-remote-check-refreshes-cache', (
    tester,
  ) async {
    final notifier = _FixedAuthNotifier(verified, unverified);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authNotifierProvider.overrideWith(() => notifier)],
        child: const MaterialApp(
          home: _VerificationGuardHarness(forceRemoteCheck: true),
        ),
      ),
    );

    await tester.tap(find.text('检查实名认证'));
    await tester.pumpAndSettle();

    expect(notifier.refreshCalls, 1);
    expect(notifier.preserveVerifiedArguments, [false]);
    expect(find.text('认证提示'), findsOneWidget);
  });
}

Future<void> _pumpGuard(
  WidgetTester tester, {
  required User? initialUser,
  required User? refreshedUser,
}) {
  return tester.pumpWidget(
    ProviderScope(
      key: ValueKey(
        '${initialUser?.verificationStatus}-${initialUser?.isVerified}',
      ),
      overrides: [
        authNotifierProvider.overrideWith(
          () => _FixedAuthNotifier(initialUser, refreshedUser),
        ),
      ],
      child: const MaterialApp(home: _VerificationGuardHarness()),
    ),
  );
}

class _FixedAuthNotifier extends AuthNotifier {
  _FixedAuthNotifier(this.initialUser, this.refreshedUser);

  final User? initialUser;
  final User? refreshedUser;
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
    return refreshedUser;
  }
}

class _VerificationGuardHarness extends ConsumerStatefulWidget {
  const _VerificationGuardHarness({this.forceRemoteCheck = false});

  final bool forceRemoteCheck;

  @override
  ConsumerState<_VerificationGuardHarness> createState() =>
      _VerificationGuardHarnessState();
}

class _VerificationGuardHarnessState
    extends ConsumerState<_VerificationGuardHarness> {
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
                final allowed = await VerificationGuard.check(
                  context,
                  ref,
                  forceRemoteCheck: widget.forceRemoteCheck,
                );
                if (mounted) setState(() => _allowed = allowed);
              },
              child: const Text('检查实名认证'),
            ),
            if (_allowed != null) Text('结果：${_allowed! ? '放行' : '拦截'}'),
          ],
        ),
      ),
    );
  }
}
