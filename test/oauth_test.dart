import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quillbase/oauth.dart';
import 'package:quillbase/repository.dart';
import 'package:quillbase/updates.dart';

http.Response reply(Json data, [int status = 200]) =>
    http.Response(jsonEncode(data), status);
final device = {
  'user_code': 'TEST-CODE',
  'device_code': 'device',
  'expires_in': 900,
  'interval': 5,
  'verification_uri': verificationUri.toString(),
};

void main() {
  test('request public access by default and respect GitHub backoff', () async {
    final delays = <int>[];
    var step = 0;
    final flow = OAuth(
      wait: (delay) async {
        delays.add(delay.inSeconds);
      },
      transport: MockClient((r) async {
        expect(r.url.host, 'github.com');
        expect(r.followRedirects, isFalse);
        expect(r.bodyFields['client_id'], clientId);
        expect(r.bodyFields.containsKey('client_secret'), isFalse);
        if (r.url.path == '/login/device/code') {
          expect(r.bodyFields['scope'], 'public_repo');
          return reply(device);
        }
        expect(r.url.path, '/login/oauth/access_token');
        expect(r.bodyFields['device_code'], 'device');
        if (step++ == 0) return reply({'error': 'authorization_pending'}, 400);
        if (step == 2) {
          return reply({'error': 'slow_down', 'interval': 11}, 400);
        }
        return reply({
          'access_token': 'ok',
          'refresh_token': 'refresh',
          'expires_in': 28800,
        });
      }),
    );
    final access = await flow.authorize(await flow.start());
    expect(delays, [5, 5, 11]);
    expect(access.token, 'ok');
    expect(Access.read(access.toJson()).refresh, 'refresh');
    flow.close();
  });
  test('private access is opt-in and denial ends polling', () async {
    final flow = OAuth(
      wait: (_) async {},
      transport: MockClient((request) async {
        if (request.url.path.endsWith('/code')) {
          expect(request.bodyFields['scope'], 'repo');
          return reply(device);
        }
        return reply({'error': 'access_denied'}, 400);
      }),
    );
    await expectLater(
      flow.authorize(await flow.start(privateRepos: true)),
      throwsA(isA<Problem>()),
    );
    flow.close();
  });
  test('do not follow an unexpected verification URI', () async {
    final flow = OAuth(
      transport: MockClient(
        (_) async =>
            reply({...device, 'verification_uri': 'https://elsewhere.test/'}),
      ),
    );
    await expectLater(flow.start(), throwsA(isA<Problem>()));
    flow.close();
  });
  test('cancel before next poll', () async {
    late OAuth flow;
    flow = OAuth(
      wait: (_) async {
        flow.close();
      },
      transport: MockClient((r) async {
        expect(r.url.path, '/login/device/code');
        return reply(device);
      }),
    );
    await expectLater(
      flow.authorize(await flow.start()),
      throwsA(isA<Problem>()),
    );
  });
  test('simultaneous requests rotate and store a token once', () async {
    var calls = 0;
    final oauth = OAuth(
      transport: MockClient((r) async {
        calls++;
        expect(r.bodyFields['grant_type'], 'refresh_token');
        expect(r.bodyFields['refresh_token'], 'old');
        return reply({
          'access_token': 'new',
          'refresh_token': 'next',
          'expires_in': 28800,
        });
      }),
    );
    final saved = <Access>[];
    final session = Session(
      Access('expired', refresh: 'old', expires: DateTime.utc(2000)),
      (a) async {
        saved.add(a);
      },
      oauth: oauth,
    );
    expect(await Future.wait([session.token(), session.token()]), [
      'new',
      'new',
    ]);
    expect(calls, 1);
    expect(saved.single.refresh, 'next');
    await session.close();
  });
  test('only offer newer stable releases', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $appVersion+'),
    );
    expect(newerVersion('v0.10.0', '0.9.9'), true);
    for (final candidate in [
      'v0.1.0',
      '0.2.0',
      '0.3.0-beta',
      '../../3.1.2',
      '1.2.3;exit',
    ]) {
      expect(newerVersion(candidate, '0.2.0'), false);
    }
  });
}
