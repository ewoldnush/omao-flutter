import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/gatt_command_queue.dart';

void main() {
  test('serializes commands and never overlaps operations', () async {
    final queue = GattCommandQueue();
    final firstGate = Completer<void>();
    var inFlight = 0;
    var maxInFlight = 0;
    final order = <String>[];

    Future<void> operation(String name, [Future<void>? gate]) async {
      inFlight++;
      maxInFlight = inFlight > maxInFlight ? inFlight : maxInFlight;
      order.add('$name:start');
      if (gate != null) await gate;
      order.add('$name:end');
      inFlight--;
    }

    final first = queue.run(
      type: 'write',
      action: () => operation('first', firstGate.future),
    );
    final second = queue.run(
      type: 'discover',
      action: () => operation('second'),
    );

    await Future<void>.delayed(Duration.zero);
    expect(maxInFlight, 1);
    firstGate.complete();
    await Future.wait([first, second]);

    expect(maxInFlight, 1);
    expect(order, ['first:start', 'first:end', 'second:start', 'second:end']);
  });

  test('safety command is next and normal tryRun drops while busy', () async {
    final queue = GattCommandQueue();
    final gate = Completer<void>();
    final order = <String>[];

    final active = queue.run<void>(
      type: 'read',
      action: () async {
        order.add('active');
        await gate.future;
      },
    );
    final normal = queue.run<void>(
      type: 'notify',
      action: () async => order.add('normal'),
    );
    final dropped = queue.tryRun<void>(
      type: 'write',
      action: () async => order.add('dropped'),
    );
    final stop = queue.run<void>(
      type: 'stop',
      priority: GattCommandPriority.safety,
      action: () async => order.add('stop'),
    );

    expect(dropped, isNull);
    gate.complete();
    await Future.wait([active, normal, stop]);
    expect(order, ['active', 'stop', 'normal']);
  });

  test(
    'awaiter can publish discovery result before safety command runs',
    () async {
      final queue = GattCommandQueue();
      var writePathReady = false;

      final discover = queue.run<void>(type: 'discover', action: () async {});
      final stop = queue.run<bool>(
        type: 'stop',
        priority: GattCommandPriority.safety,
        action: () async => writePathReady,
      );

      await discover;
      writePathReady = true;
      expect(await stop, isTrue);
    },
  );

  test('cancels pending commands without interrupting the active command',
      () async {
    final queue = GattCommandQueue();
    final activeGate = Completer<void>();
    var activeCompleted = false;
    final order = <String>[];

    final active = queue.run<void>(
      type: 'discover',
      action: () async {
        order.add('active:start');
        await activeGate.future;
        activeCompleted = true;
        order.add('active:end');
      },
    );
    final pendingNormal = queue.run<void>(
      type: 'write',
      action: () async => order.add('normal'),
    );
    final pendingSafety = queue.run<void>(
      type: 'stop',
      priority: GattCommandPriority.safety,
      action: () async => order.add('safety'),
    );
    final normalCancelled = expectLater(
      pendingNormal,
      throwsA(isA<GattCommandCancelled>()),
    );
    final safetyCancelled = expectLater(
      pendingSafety,
      throwsA(isA<GattCommandCancelled>()),
    );

    await Future<void>.delayed(Duration.zero);
    queue.cancelPending();
    expect(activeCompleted, isFalse);

    activeGate.complete();
    await active;
    await Future.wait([normalCancelled, safetyCancelled]);

    await queue.run<void>(
      type: 'next',
      action: () async => order.add('next'),
    );
    expect(order, ['active:start', 'active:end', 'next']);
  });

  test('a failed command does not block the next queued command', () async {
    final queue = GattCommandQueue();
    final order = <String>[];
    final failed = queue.run<void>(
      type: 'read',
      action: () async {
        order.add('failed');
        throw StateError('simulated GATT failure');
      },
    );
    final next = queue.run<void>(
      type: 'write',
      action: () async => order.add('next'),
    );

    await expectLater(failed, throwsA(isA<StateError>()));
    await next;
    expect(order, ['failed', 'next']);
  });
}
