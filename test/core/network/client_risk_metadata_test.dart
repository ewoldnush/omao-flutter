import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/client_risk_metadata.dart';

void main() {
  group('core.network.risk-context', () {
    test('omits-empty-header', () {
      expect(const ClientRiskMetadata().toHeaderValue(), isNull);
    });

    test('encodes-allowlisted-fields', () {
      final header =
          ClientRiskMetadata(
            manufacturerOs: ' HyperOS\n',
            manufacturerOsVersion: '${'v' * 140}\r',
            marketModel: '  Xiaomi 17  ',
          ).toHeaderValue();

      expect(header, isNotNull);
      expect(header!.contains('='), isFalse);
      final body = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(header))),
      );
      expect(body, <String, dynamic>{
        'v': 1,
        'mfr_os': 'HyperOS',
        'mfr_os_version': 'v' * 128,
        'market_model': 'Xiaomi 17',
      });
    });

    test('collector-failure-omits-header', () async {
      final throwing = ClientRiskMetadataCollector(
        isAndroid: () => true,
        androidMetadata: () async => throw StateError('channel failed'),
      );
      final malformed = ClientRiskMetadataCollector(
        isAndroid: () => true,
        androidMetadata: () async => {'mfrOs': 123, 'mfrOsVersion': null},
      );

      expect((await throwing.collect()).toHeaderValue(), isNull);
      expect((await malformed.collect()).toHeaderValue(), isNull);
    });

    test('collector-timeout-omits-header-without-blocking-request', () async {
      final pendingMetadata = Completer<Map<Object?, Object?>?>();
      var calls = 0;
      final collector = ClientRiskMetadataCollector(
        isAndroid: () => true,
        androidMetadata: () {
          calls++;
          return pendingMetadata.future;
        },
        collectionTimeout: const Duration(milliseconds: 10),
      );

      final stopwatch = Stopwatch()..start();
      final first = await collector.collect();
      final second = await collector.collect();
      stopwatch.stop();

      expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 200)));
      expect(first.toHeaderValue(), isNull);
      expect(second.toHeaderValue(), isNull);
      expect(calls, 2);
    });
  });
}
