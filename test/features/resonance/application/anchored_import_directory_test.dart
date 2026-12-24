import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/anchored_import_directory.dart';

class _Writer implements AnchoredImportFileWriter {
  final List<int> written = [];
  bool closed = false;
  @override
  Future<void> write(List<int> bytes) async => written.addAll(bytes);
  @override
  Future<void> close() async => closed = true;
}

class _Handle implements AnchoredImportDirectoryHandle {
  final writer = _Writer();
  bool cleaned = false;
  @override
  String get path => '/owned';
  @override
  Future<AnchoredImportFileWriter> createExclusive(String name) async => writer;
  @override
  Future<void> cleanupOwned() async {
    if (!writer.closed) throw StateError('Writer is still open');
    cleaned = true;
  }
}

class _Budget implements ImportChunkBudget {
  final events = <String>[];
  @override
  Future<void> beforeWrite(int bytes) async => events.add('before:$bytes');
  @override
  Future<void> afterWrite(int bytes) async => events.add('after:$bytes');
}

class _RetryBudget implements ImportChunkBudget, AbortableImportChunkBudget {
  bool pending = false;
  var attempts = 0;
  @override
  Future<void> beforeWrite(int bytes) async => pending = true;
  @override
  Future<void> afterWrite(int bytes) async =>
      throw StateError('capacity refresh failed');
  @override
  Future<void> abandonPendingAfterWriterExit() async {
    if (!pending) return;
    attempts++;
    if (attempts == 1) throw StateError('capacity refresh failed');
    pending = false;
  }
}

void main() {
  test('resonance.import.artifact.copy-checks-each-chunk', () async {
    final handle = _Handle();
    final budget = _Budget();
    final directory = AnchoredImportDirectory(handle: handle, budget: budget);
    await directory.copyFrom(
      Stream.fromIterable([
        [1, 2],
        [3],
      ]),
      'audio.mp3',
    );
    expect(handle.writer.written, [1, 2, 3]);
    expect(budget.events, ['before:3', 'after:3']);
    expect(handle.writer.closed, isTrue);
    await directory.cleanup();
    expect(handle.cleaned, isTrue);
  });

  test('resonance.import.artifact.cancel-closes-writer', () async {
    final handle = _Handle();
    final budget = _Budget();
    final directory = AnchoredImportDirectory(handle: handle, budget: budget);
    final stream = StreamController<List<int>>();
    final write = directory.copyFrom(stream.stream, 'audio.mp3');
    final result = expectLater(
      write,
      throwsA(isA<ImportArtifactWriteCancelled>()),
    );
    await Future<void>.delayed(Duration.zero);
    await directory.cancelAndWait();
    await result;
    expect(handle.writer.closed, isTrue);
    await directory.cleanup();
    expect(handle.cleaned, isTrue);
    await stream.close();
  });

  test('resonance.import.artifact.large-input-splits-bounded-chunks', () async {
    final handle = _Handle();
    final budget = _Budget();
    final directory = AnchoredImportDirectory(handle: handle, budget: budget);
    await directory.copyFrom(
      Stream.value(List.filled(1024 * 1024 + 1, 1)),
      'audio.mp3',
    );
    expect(budget.events, [
      'before:1048576',
      'after:1048576',
      'before:1',
      'after:1',
    ]);
    expect(handle.writer.written.length, 1024 * 1024 + 1);
  });

  test('resonance.import.artifact.cleanup-retries-budget-release', () async {
    final handle = _Handle();
    final budget = _RetryBudget();
    final directory = AnchoredImportDirectory(handle: handle, budget: budget);
    await expectLater(
      directory.copyFrom(Stream.value([1]), 'audio.mp3'),
      throwsStateError,
    );
    expect(handle.writer.closed, isTrue);
    expect(budget.pending, isTrue);
    await directory.cleanup();
    expect(handle.cleaned, isTrue);
    expect(budget.pending, isFalse);
    expect(budget.attempts, 2);
  });
}
