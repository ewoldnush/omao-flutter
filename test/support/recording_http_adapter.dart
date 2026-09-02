import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

typedef HttpResponseFactory =
    FutureOr<ResponseBody> Function(RequestOptions options);

/// A deterministic Dio adapter that records every request and never uses the
/// network. Individual tests supply the response factory they need.
class RecordingHttpAdapter implements HttpClientAdapter {
  RecordingHttpAdapter(this._responseFactory);

  final HttpResponseFactory _responseFactory;
  final List<RequestOptions> requests = [];
  bool _closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (_closed) {
      throw StateError('RecordingHttpAdapter is closed');
    }
    requests.add(options);
    return _responseFactory(options);
  }

  @override
  void close({bool force = false}) {
    _closed = true;
  }
}
