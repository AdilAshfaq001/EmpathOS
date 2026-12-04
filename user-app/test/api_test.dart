import 'dart:async';
import 'dart:convert';

import 'package:empathos_app/data/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Api _reply(int status, Object? body, {String? token = 'tok'}) => Api(
      baseUrl: 'http://api.test',
      token: () async => token,
      client: MockClient((_) async => http.Response(body == null ? '' : jsonEncode(body), status)),
    );

TypeMatcher<ApiError> _apiError(int status, Object message) => isA<ApiError>()
    .having((e) => e.status, 'status', status)
    .having((e) => e.message, 'message', message);

void main() {
  test('sends the Firebase ID token and a JSON body, and returns the reply', () async {
    late http.Request seen;
    final api = Api(
      baseUrl: 'http://api.test',
      token: () async => 'tok123',
      client: MockClient((r) async {
        seen = r;
        return http.Response(jsonEncode({'appointmentId': 'a1'}), 200);
      }),
    );
    expect(await api.post('/appointments', {'slotId': 's1'}), {'appointmentId': 'a1'});
    expect(seen.method, 'POST');
    expect(seen.url.toString(), 'http://api.test/appointments');
    expect(seen.headers['Authorization'], 'Bearer tok123');
    expect(seen.headers['Content-Type'], startsWith('application/json'));
    expect(jsonDecode(seen.body), {'slotId': 's1'});
  });

  test('without a token there is no Authorization header', () async {
    late http.Request seen;
    final api = Api(
      baseUrl: 'http://api.test',
      token: () async => null,
      client: MockClient((r) async {
        seen = r;
        return http.Response('', 200);
      }),
    );
    expect(await api.post('/x'), isEmpty);
    expect(seen.headers.containsKey('Authorization'), isFalse);
    expect(jsonDecode(seen.body), isEmpty);
  });

  test("a refusal carries the backend's sentence (409 conflict)", () async {
    const msg = 'That time was just booked by someone else. Please pick another.';
    final call = _reply(409, {'detail': msg}).post('/appointments');
    await expectLater(call, throwsA(_apiError(409, msg).having((e) => e.isConflict, 'isConflict', true)));
  });

  test('validation errors show the first field message', () {
    expect(
      Api.messageFor(422, {
        'detail': [
          {'loc': ['body', 'note'], 'msg': 'Value error, Keep the note under 300 characters'},
        ],
      }),
      'Keep the note under 300 characters',
    );
  });

  test('without a detail, a plain message for the status', () {
    expect(Api.messageFor(401, {}), 'Please sign in again.');
    expect(Api.messageFor(403, null), "You don't have access to this.");
    expect(Api.messageFor(404, 'html'), contains("couldn't be found"));
    expect(Api.messageFor(503, null), contains('on our side'));
    expect(Api.messageFor(400, {'detail': '  '}), 'Something went wrong. Please try again.');
  });

  test('a server error with a body that is not JSON', () async {
    final api = Api(
      baseUrl: 'http://api.test',
      token: () async => null,
      client: MockClient((_) async => http.Response('<html>Bad gateway</html>', 502)),
    );
    await expectLater(api.post('/x'), throwsA(_apiError(502, contains('on our side'))));
  });

  test("an unreachable server says so (status 0)", () async {
    final api = Api(
      baseUrl: 'http://api.test',
      token: () async => null,
      client: MockClient((_) async => throw http.ClientException('Connection refused')),
    );
    await expectLater(
      api.post('/x'),
      throwsA(_apiError(0, contains("Can't reach EmpathOS")).having((e) => e.unreachable, 'unreachable', true)),
    );
  });

  test('a request that takes too long times out', () async {
    final api = Api(
      baseUrl: 'http://api.test',
      token: () async => null,
      timeout: const Duration(milliseconds: 20),
      client: MockClient((_) => Completer<http.Response>().future),
    );
    await expectLater(api.post('/x'), throwsA(_apiError(0, contains("didn't answer in time"))));
  });
}
