import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'repository.dart';

/// Public registration for the device authorization grant. No client secret.
const clientId = 'Ov23li0X62cSSKmrJ96d';
final verificationUri = Uri.https('github.com', '/login/device');

class DeviceCode {
  final String code;
  final String _device;
  final DateTime expires;
  final Duration interval;
  DeviceCode(this.code, this._device, this.expires, this.interval);
}

class Access {
  final String token;
  final String? refresh;
  final DateTime? expires;
  Access(this.token, {this.refresh, this.expires});
  factory Access.read(Json data) => Access(
    data['token'],
    refresh: data['refresh'],
    expires: DateTime.tryParse(data['expires'] ?? ''),
  );
  Json toJson() => {
    'token': token,
    if (refresh != null) 'refresh': refresh,
    if (expires != null) 'expires': expires!.toUtc().toIso8601String(),
  };
}

/// One object per login attempt or active account.
class OAuth {
  final http.Client _client;
  final Future<void> Function(Duration) _wait;
  final DateTime Function() _now;
  bool _closed = false;
  OAuth({
    http.Client? transport,
    Future<void> Function(Duration)? wait,
    DateTime Function()? now,
  }) : _client = transport ?? http.Client(),
       _wait = wait ?? Future<void>.delayed,
       _now = now ?? DateTime.now;

  void close() {
    _closed = true;
    _client.close();
  }

  Future<Json> _post(String path, Map<String, String> params) async {
    if (_closed) throw Problem('Вход отменён');
    final request =
        http.Request('POST', Uri.https('github.com', '/login/$path'))
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'User-Agent': 'Quillbase',
          })
          ..bodyFields = {'client_id': clientId, ...params};
    final res = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
    if (_closed) throw Problem('Вход отменён');
    if (![200, 400, 403, 429].contains(res.statusCode)) {
      throw Problem('GitHub не отвечает. Повторите вход позже.');
    }
    final result = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    switch (result['error']) {
      case 'access_denied':
        throw Problem('Вы отклонили вход в GitHub.');
      case 'expired_token':
        throw Problem('Срок действия кода истёк. Запросите новый.');
      case 'bad_refresh_token':
        throw Problem('Сеанс истёк. Войдите в GitHub заново.');
      case 'device_flow_disabled':
        throw Problem('В настройках приложения GitHub выключен Device Flow.');
      case 'authorization_pending':
      case 'slow_down':
      case null:
        return result;
      default:
        throw Problem('GitHub не подтвердил вход. Повторите попытку.');
    }
  }

  Future<DeviceCode> start({bool privateRepos = false}) async {
    final data = await _post('device/code', {
      'scope': privateRepos ? 'repo' : 'public_repo',
    });
    if (data['verification_uri'] != verificationUri.toString() ||
        data['user_code'] is! String ||
        data['device_code'] is! String) {
      throw Problem('GitHub вернул некорректный адрес подтверждения.');
    }
    return DeviceCode(
      data['user_code'],
      data['device_code'],
      _now().add(Duration(seconds: data['expires_in'] as int)),
      Duration(seconds: max(1, (data['interval'] as int?) ?? 5)),
    );
  }

  Access _access(Json data) {
    final token = data['access_token'];
    if (token is! String || token.isEmpty) {
      throw Problem('Войдите в GitHub заново.');
    }
    final ttl = data['expires_in'] as int?;
    return Access(
      token,
      refresh: data['refresh_token'],
      expires: ttl == null ? null : _now().add(Duration(seconds: ttl)),
    );
  }

  Future<Access> authorize(DeviceCode code) async {
    var delay = code.interval;
    while (!_closed && _now().isBefore(code.expires)) {
      await _wait(delay);
      if (_closed || !_now().isBefore(code.expires)) break;
      final data = await _post('oauth/access_token', {
        'device_code': code._device,
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      });
      if (data['error'] == 'slow_down') {
        delay = Duration(
          seconds: max(delay.inSeconds + 5, (data['interval'] as int?) ?? 0),
        );
      } else if (data['error'] != 'authorization_pending') {
        return _access(data);
      }
    }
    throw Problem(
      _closed ? 'Вход отменён' : 'Срок действия кода истёк. Запросите новый.',
    );
  }

  Future<Access> rotate(String refresh) async => _access(
    await _post('oauth/access_token', {
      'grant_type': 'refresh_token',
      'refresh_token': refresh,
    }),
  );
}

/// Concurrent requests share a refresh, since GitHub rotates the refresh token.
class Session {
  Access _access;
  final Future<void> Function(Access) persist;
  final OAuth _oauth;
  Future<String>? _renewing;
  bool _closed = false;
  Session(this._access, this.persist, {OAuth? oauth})
    : _oauth = oauth ?? OAuth();

  Future<String> token() async {
    if (_closed) throw Problem('Сеанс завершён.');
    final expiry = _access.expires;
    if (expiry == null ||
        DateTime.now().add(const Duration(minutes: 2)).isBefore(expiry)) {
      return _access.token;
    }
    final refresh = _access.refresh;
    if (refresh == null) throw Problem('Сеанс истёк. Войдите в GitHub заново.');
    return _renewing ??= _renew(refresh).whenComplete(() => _renewing = null);
  }

  Future<String> _renew(String value) async {
    final next = await _oauth.rotate(value);
    if (_closed) throw Problem('Сеанс завершён.');
    _access = next;
    await persist(next);
    return next.token;
  }

  Future<void> close() async {
    _closed = true;
    _oauth.close();
    try {
      await _renewing;
    } catch (_) {}
  }
}
