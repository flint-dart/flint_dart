import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flint_dart/src/app.dart';

/// Response returned by [FlintTestClient].
class FlintTestResponse {
  final int statusCode;
  final List<int> bodyBytes;
  final Map<String, List<String>> headers;
  final Map<String, String> cookies;

  const FlintTestResponse({
    required this.statusCode,
    required this.bodyBytes,
    required this.headers,
    required this.cookies,
  });

  /// Decoded UTF-8 response body.
  String get body => utf8.decode(bodyBytes, allowMalformed: true);

  /// Decodes the response body as JSON.
  dynamic jsonAny() => jsonDecode(body);

  /// Decodes the response body as a JSON object (`Map<String, dynamic>`).
  Map<String, dynamic> json() => jsonDecode(body) as Map<String, dynamic>;

  /// Returns the joined header value for [name] (case-insensitive), or `null`.
  String? header(String name) {
    final values = headers[name.toLowerCase()];
    if (values == null || values.isEmpty) return null;
    return values.join(', ');
  }
}

/// In-memory HTTP test client for dispatching requests directly to a [Flint] app
/// without binding a TCP socket.
class FlintTestClient {
  final Flint app;
  final bool persistCookies;
  final Map<String, String> defaultHeaders;
  final Map<String, String> _cookies = {};

  FlintTestClient(
    this.app, {
    this.persistCookies = true,
    Map<String, String>? defaultHeaders,
  }) : defaultHeaders = Map<String, String>.from(defaultHeaders ?? const {});

  /// Clears stored cookies from previous responses.
  void clearCookies() => _cookies.clear();

  /// Sets or updates a default `Authorization: Bearer <token>` header.
  void withBearerToken(String token) {
    defaultHeaders[HttpHeaders.authorizationHeader] = 'Bearer $token';
  }

  /// Sends an in-memory `GET` request.
  Future<FlintTestResponse> get(
    String path, {
    Map<String, String>? headers,
    Map<String, dynamic>? query,
  }) =>
      request('GET', path, headers: headers, query: query);

  /// Sends an in-memory `HEAD` request.
  Future<FlintTestResponse> head(
    String path, {
    Map<String, String>? headers,
    Map<String, dynamic>? query,
  }) =>
      request('HEAD', path, headers: headers, query: query);

  /// Sends an in-memory `POST` request.
  Future<FlintTestResponse> post(
    String path, {
    Object? body,
    Map<String, String>? headers,
    Map<String, dynamic>? query,
  }) =>
      request('POST', path, body: body, headers: headers, query: query);

  /// Sends an in-memory `PUT` request.
  Future<FlintTestResponse> put(
    String path, {
    Object? body,
    Map<String, String>? headers,
    Map<String, dynamic>? query,
  }) =>
      request('PUT', path, body: body, headers: headers, query: query);

  /// Sends an in-memory `PATCH` request.
  Future<FlintTestResponse> patch(
    String path, {
    Object? body,
    Map<String, String>? headers,
    Map<String, dynamic>? query,
  }) =>
      request('PATCH', path, body: body, headers: headers, query: query);

  /// Sends an in-memory `DELETE` request.
  Future<FlintTestResponse> delete(
    String path, {
    Object? body,
    Map<String, String>? headers,
    Map<String, dynamic>? query,
  }) =>
      request('DELETE', path, body: body, headers: headers, query: query);

  /// Dispatches an in-memory HTTP [method] request through [app].
  Future<FlintTestResponse> request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? headers,
    Map<String, dynamic>? query,
  }) async {
    final uri = _buildUri(path, query);
    final reqHeaders = _TestHttpHeaders();

    defaultHeaders.forEach(reqHeaders.set);
    headers?.forEach(reqHeaders.set);

    if (persistCookies && _cookies.isNotEmpty) {
      final existing = reqHeaders.value(HttpHeaders.cookieHeader);
      final cookieString =
          _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
      reqHeaders.set(
        HttpHeaders.cookieHeader,
        existing == null || existing.isEmpty
            ? cookieString
            : '$existing; $cookieString',
      );
    }

    final bodyBytes = _encodeBody(body, reqHeaders);
    final rawReq = _TestHttpRequest(
      method: method.toUpperCase(),
      uri: uri,
      headers: reqHeaders,
      bodyBytes: bodyBytes,
    );

    await app.handleRequest(rawReq);

    final rawRes = rawReq._response;
    final parsedCookies =
        _parseSetCookies(rawRes.headers._headers['set-cookie']);
    if (persistCookies && parsedCookies.isNotEmpty) {
      _cookies.addAll(parsedCookies);
    }

    return FlintTestResponse(
      statusCode: rawRes.statusCode,
      bodyBytes: List<int>.unmodifiable(rawRes.bodyBytes),
      headers: {
        for (final entry in rawRes.headers._headers.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      },
      cookies: Map<String, String>.unmodifiable(parsedCookies),
    );
  }

  Uri _buildUri(String path, Map<String, dynamic>? query) {
    final parsed = Uri.parse(path);
    if (query == null || query.isEmpty) return parsed;
    final mergedQuery = <String, dynamic>{
      ...parsed.queryParametersAll,
      for (final entry in query.entries) entry.key: entry.value?.toString(),
    };
    return parsed.replace(queryParameters: mergedQuery);
  }

  List<int> _encodeBody(Object? body, _TestHttpHeaders headers) {
    if (body == null) return const [];
    if (body is List<int>) return body;
    if (body is String) {
      headers.contentType ??= ContentType.text;
      return utf8.encode(body);
    }
    if (body is Map || body is List) {
      final mime = headers.contentType?.mimeType.toLowerCase();
      if (body is Map && mime == 'application/x-www-form-urlencoded') {
        final encoded = body.entries
            .map((e) =>
                '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value?.toString() ?? '')}')
            .join('&');
        return utf8.encode(encoded);
      }
      headers.contentType ??= ContentType.json;
      return utf8.encode(jsonEncode(body));
    }
    return utf8.encode(body.toString());
  }

  Map<String, String> _parseSetCookies(List<String>? setCookieHeaders) {
    if (setCookieHeaders == null || setCookieHeaders.isEmpty) return const {};
    final parsed = <String, String>{};
    for (final header in setCookieHeaders) {
      final firstPair = header.split(';').first;
      final eq = firstPair.indexOf('=');
      if (eq <= 0) continue;
      final name = firstPair.substring(0, eq).trim();
      final value = firstPair.substring(eq + 1).trim();
      parsed[name] = value;
    }
    return parsed;
  }
}

class _TestHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _headers = {};
  ContentType? _contentType;
  int? _contentLength;

  @override
  ContentType? get contentType => _contentType;

  @override
  set contentType(ContentType? value) {
    _contentType = value;
    if (value != null) {
      set(HttpHeaders.contentTypeHeader, value.toString());
    }
  }

  @override
  int get contentLength => _contentLength ?? -1;

  @override
  set contentLength(int value) {
    _contentLength = value;
    set(HttpHeaders.contentLengthHeader, value.toString());
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _headers.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _headers[name.toLowerCase()] = [value.toString()];
  }

  @override
  String? value(String name) {
    final values = _headers[name.toLowerCase()];
    if (values == null || values.isEmpty) return null;
    return values.join(', ');
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _headers.forEach(action);
  }

  @override
  List<String>? operator [](String name) => _headers[name.toLowerCase()];

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestHttpResponse implements HttpResponse {
  @override
  final _TestHttpHeaders headers = _TestHttpHeaders();

  @override
  int statusCode = HttpStatus.ok;

  final List<int> bodyBytes = [];
  bool closed = false;

  @override
  void write(Object? obj) {
    bodyBytes.addAll(utf8.encode(obj.toString()));
  }

  @override
  void add(List<int> data) {
    bodyBytes.addAll(data);
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestHttpConnectionInfo implements HttpConnectionInfo {
  @override
  final InternetAddress remoteAddress = InternetAddress.loopbackIPv4;

  @override
  final int remotePort = 12345;

  @override
  int get localPort => 80;
}

class _TestHttpRequest extends StreamView<Uint8List> implements HttpRequest {
  @override
  final String method;

  @override
  final Uri uri;

  @override
  final _TestHttpHeaders headers;

  final _TestHttpResponse _response = _TestHttpResponse();

  @override
  final HttpConnectionInfo connectionInfo = _TestHttpConnectionInfo();

  _TestHttpRequest({
    required this.method,
    required this.uri,
    required this.headers,
    List<int> bodyBytes = const [],
  }) : super(
          bodyBytes.isEmpty
              ? const Stream<Uint8List>.empty()
              : Stream<Uint8List>.fromIterable([Uint8List.fromList(bodyBytes)]),
        );

  @override
  Uri get requestedUri => uri;

  @override
  HttpResponse get response => _response;

  @override
  int get contentLength => headers.contentLength;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
