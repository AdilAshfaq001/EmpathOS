import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// A refusal or failure from the EmpathOS API, with a message for people.
class ApiError implements Exception {
  const ApiError(this.status, this.message);

  /// HTTP status; 0 when the server couldn't be reached.
  final int status;
  final String message;

  bool get isConflict => status == 409;
  bool get unreachable => status == 0;

  @override
  String toString() => message;
}

typedef TokenGetter = Future<String?> Function();

/// The FastAPI backend (api/). Every call carries the Firebase ID token; the
/// backend checks it and the role claim on each request.
class Api {
  Api({required this.baseUrl, required this.token, http.Client? client, this.timeout = const Duration(seconds: 25)})
      : _http = client ?? http.Client();

  final String baseUrl;
  final TokenGetter token;
  final Duration timeout;
  final http.Client _http;

  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? body]) => _send(
        (headers) => _http.post(Uri.parse('$baseUrl$path'), headers: headers, body: jsonEncode(body ?? const {})),
      );

  Future<Map<String, dynamic>> get(String path, [Map<String, String>? query]) => _send(
        (headers) => _http.get(Uri.parse('$baseUrl$path').replace(queryParameters: query), headers: headers),
      );

  Future<Map<String, dynamic>> _send(Future<http.Response> Function(Map<String, String> headers) request) async {
    final tok = await token();
    final http.Response r;
    try {
      r = await request({
        'Content-Type': 'application/json',
        if (tok != null) 'Authorization': 'Bearer $tok',
      }).timeout(timeout);
    } on TimeoutException {
      throw const ApiError(0, "EmpathOS didn't answer in time. Check your connection and try again.");
    } on Exception {
      throw const ApiError(0, "Can't reach EmpathOS. Check your connection and try again.");
    }
    Object? data;
    try {
      data = r.body.isEmpty ? const <String, dynamic>{} : jsonDecode(r.body);
    } on FormatException {
      data = null;
    }
    if (r.statusCode >= 200 && r.statusCode < 300) {
      return data is Map ? data.cast<String, dynamic>() : <String, dynamic>{};
    }
    throw ApiError(r.statusCode, messageFor(r.statusCode, data));
  }

  /// FastAPI puts the reason in `detail`: a sentence for refusals, a list of
  /// field errors for validation (422).
  static String messageFor(int status, Object? data) {
    final detail = data is Map ? data['detail'] : null;
    if (detail is String && detail.trim().isNotEmpty) return detail.trim();
    if (detail is List && detail.isNotEmpty) {
      final first = detail.first;
      final msg = first is Map ? first['msg'] : null;
      if (msg is String && msg.isNotEmpty) return msg.replaceFirst('Value error, ', '');
    }
    return switch (status) {
      401 => 'Please sign in again.',
      403 => "You don't have access to this.",
      404 => "That couldn't be found. It may have been removed.",
      >= 500 => 'Something went wrong on our side. Please try again in a moment.',
      _ => 'Something went wrong. Please try again.',
    };
  }
}
