import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// In-memory GET responses only. No sockets, HTTP posts, or production visits.
class LocalHttpClient implements HttpClient {
  LocalHttpClient({this.status = 200, this.body = '{}', this.fail = false});
  final int status;
  final String body;
  final bool fail;
  bool closed = false;
  final urls = <Uri>[];

  @override
  set connectionTimeout(Duration? value) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    urls.add(url);
    if (fail) throw const SocketException('QA offline');
    return _Request(status, body);
  }

  @override
  void close({bool force = false}) => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Network operation forbidden in QA: ${invocation.memberName}');
}

class _Request implements HttpClientRequest {
  _Request(this.status, this.body);
  final int status;
  final String body;

  @override
  HttpHeaders get headers => _Headers();

  @override
  Future<HttpClientResponse> close() async => _Response(status, body);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this.body);
  @override
  final int statusCode;
  final String body;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream.value(utf8.encode(body)).listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
