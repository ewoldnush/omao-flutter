import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/native_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('bridge.admission.prequeried-evidence.is-rechecked-at-native-begin', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'queryUnityHostAdmission') {
        return {'status': 'idle', 'nativeIncarnation': 'original', 'admissionRevision': 5};
      }
      if (call.method == 'beginUnityVisit') {
        final args = call.arguments as Map;
        expect(args['nativeIncarnation'], 'original');
        expect(args['admissionRevision'], 5);
        throw PlatformException(code: 'host_admission_rejected');
      }
      throw StateError('Unexpected call');
    });
    final bridge = NativeBridge();
    final evidence = await bridge.queryUnityHostAdmission();
    expect(calls, ['queryUnityHostAdmission']);
    await expectLater(bridge.beginUnityVisitWithAdmission('31:1:1', evidence),
      throwsA(isA<PlatformException>()));
    expect(calls, ['queryUnityHostAdmission', 'beginUnityVisit']);
    final terminal = await bridge.finishUnityVisit('31:1:1', notifyUnity: false);
    expect(terminal.notification, 'skipped');
    expect(calls, ['queryUnityHostAdmission', 'beginUnityVisit']);
  });

  test('bridge.admission.prequery-busy-does-not-submit-begin', () async {
    final pending = Completer<Object?>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      return pending.future;
    });
    final bridge = NativeBridge();
    final first = bridge.queryUnityHostAdmission();
    await expectLater(bridge.queryUnityHostAdmission(), throwsA(isA<PlatformException>()));
    expect(calls, ['queryUnityHostAdmission']);
    pending.complete({'status': 'idle', 'nativeIncarnation': 'query-only', 'admissionRevision': 3});
    final evidence = await first;
    expect(evidence.admissionRevision, 3);
    expect(calls, ['queryUnityHostAdmission']);
  });

  test('bridge.terminal.failed-finish.requires-new-idle-proof', () async {
    var admission = 'idle';
    var begins = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'queryUnityHostAdmission':
          return {
            'status': admission,
            'nativeIncarnation': 'registry-f',
            'admissionRevision': 1,
          };
        case 'beginUnityVisit':
          begins++;
          return {
            'entryOperationId': (call.arguments as Map)['entryOperationId'],
            'hostVisitToken': 13,
            'canRelay': false,
          };
        case 'finishUnityVisit':
          throw PlatformException(code: 'native_unavailable');
      }
      return null;
    });
    final bridge = NativeBridge();
    await bridge.beginUnityVisit('10:1:1');
    await expectLater(
      bridge.finishUnityVisit('10:1:1', notifyUnity: false),
      throwsA(isA<PlatformException>()),
    );
    for (final state in ['occupied', 'returning', 'unknown']) {
      admission = state;
      await expectLater(
        bridge.beginUnityVisit('10:2:2'),
        throwsA(isA<PlatformException>()),
      );
    }
    expect(begins, 1);
    admission = 'idle';
    final next = await bridge.beginUnityVisit('10:2:2');
    expect(next.entryOperationId, '10:2:2');
    expect(begins, 2);
  });

  test('bridge.admission.stale-snapshot.rejects-native-begin', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'queryUnityHostAdmission') {
        return {
          'status': 'idle',
          'nativeIncarnation': 'registry-r',
          'admissionRevision': 4,
        };
      }
      if (call.method == 'beginUnityVisit') {
        throw PlatformException(code: 'host_admission_rejected');
      }
      throw StateError('Unexpected call: ${call.method}');
    });
    await expectLater(
      NativeBridge().beginUnityVisit('11:1:1'),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, ['queryUnityHostAdmission', 'beginUnityVisit']);
  });

  test('bridge.terminal.finish.preserves-original-host-identity', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'queryUnityHostAdmission':
          return {
            'status': 'idle',
            'nativeIncarnation': 'registry-t',
            'admissionRevision': 4,
          };
        case 'beginUnityVisit':
          return {
            'entryOperationId': '9:8:7',
            'hostVisitToken': 21,
            'canRelay': false,
          };
        case 'finishUnityVisit':
          return {'notification': 'relayed', 'hostState': 'returning'};
      }
      return null;
    });
    final bridge = NativeBridge();
    await bridge.beginUnityVisit('9:8:7');
    final result = await bridge.finishUnityVisit('9:8:7', notifyUnity: true);
    expect(calls.last.arguments, {
      'entryOperationId': '9:8:7',
      'nativeIncarnation': 'registry-t',
      'hostVisitToken': 21,
      'notifyUnity': true,
      'reason': 'unknown',
    });
    expect(result.notification, 'relayed');
    expect(result.hostState, 'returning');
  });

  test('bridge.terminal.pending-begin.finishes-without-token', () async {
    final reply = Completer<Object?>();
    final started = Completer<void>();
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'queryUnityHostAdmission':
          return {
            'status': 'idle',
            'nativeIncarnation': 'registry-p',
            'admissionRevision': 1,
          };
        case 'beginUnityVisit':
          started.complete();
          return reply.future;
        case 'finishUnityVisit':
          return {'notification': 'skipped', 'hostState': 'ended'};
      }
      return null;
    });
    final bridge = NativeBridge();
    final begin = bridge.beginUnityVisit('8:8:8');
    await started.future;
    final terminal = await bridge.finishUnityVisit('8:8:8', notifyUnity: false);
    expect((calls.last.arguments as Map)['hostVisitToken'], isNull);
    expect(terminal.hostState, 'ended');
    reply.complete({
      'entryOperationId': '8:8:8',
      'hostVisitToken': 42,
      'canRelay': false,
    });
    await begin;
    expect(
      () => bridge.showUnityVisit('8:8:8'),
      throwsA(isA<PlatformException>()),
    );
  });

  test('bridge.admission.idle-snapshot.is-checked-by-native-begin', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'queryUnityHostAdmission') {
        return {
          'status': 'idle',
          'nativeIncarnation': 'registry-a',
          'admissionRevision': 7,
        };
      }
      return {
        'entryOperationId': '1:1:1',
        'hostVisitToken': 5,
        'canRelay': false,
      };
    });
    final result = await NativeBridge().beginUnityVisit('1:1:1');
    expect(result.hostVisitToken, 5);
    expect(calls.map((call) => call.method), [
      'queryUnityHostAdmission',
      'beginUnityVisit',
    ]);
    expect(calls.last.arguments, {
      'entryOperationId': '1:1:1',
      'nativeIncarnation': 'registry-a',
      'admissionRevision': 7,
    });
  });

  test('bridge.admission.occupied-or-malformed.never-begins', () async {
    for (final response in [
      {'status': 'returning', 'nativeIncarnation': 'a', 'admissionRevision': 1},
      {'status': 'unknown', 'nativeIncarnation': 'a', 'admissionRevision': 1},
      {'status': 'idle', 'nativeIncarnation': '', 'admissionRevision': 1},
    ]) {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return response;
      });
      await expectLater(
        NativeBridge().beginUnityVisit('1:1:1'),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, ['queryUnityHostAdmission']);
    }
  });

  test('bridge.admission.concurrent-query.keeps-single-request-slot', () async {
    final response = Completer<Object?>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) {
      calls++;
      return response.future;
    });
    final first = NativeBridge().beginUnityVisit('1:1:1');
    await expectLater(
      NativeBridge().beginUnityVisit('1:2:2'),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, 1);
    response.complete({
      'status': 'occupied',
      'nativeIncarnation': 'a',
      'admissionRevision': 1,
    });
    await expectLater(first, throwsA(isA<PlatformException>()));
  });

  test('bridge.admission.cancelled-query.never-sends-late-begin', () async {
    final response = Completer<Object?>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      return response.future;
    });
    final bridge = NativeBridge();
    final pending = bridge.beginUnityVisit('5:5:5');
    await bridge.cancelUnityVisit('5:5:5');
    response.complete({
      'status': 'idle',
      'nativeIncarnation': 'a',
      'admissionRevision': 1,
    });
    await expectLater(pending, throwsA(isA<PlatformException>()));
    expect(calls, ['queryUnityHostAdmission']);
  });

  test('bridge.admission.timed-out-query.retains-slot-until-settled', () async {
    final response = Completer<Object?>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) {
      calls++;
      return response.future;
    });
    await expectLater(
      NativeBridge().beginUnityVisit('6:6:6'),
      throwsA(isA<TimeoutException>()),
    );
    await expectLater(
      NativeBridge().beginUnityVisit('6:7:7'),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, 1);
    response.complete({
      'status': 'idle',
      'nativeIncarnation': 'a',
      'admissionRevision': 1,
    });
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
  });
}
