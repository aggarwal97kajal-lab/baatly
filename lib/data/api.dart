import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:cryptography/cryptography.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:http/http.dart' as http;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

import '../config.dart';

/// The user tapped ✕ on a file that was sending / downloading.
class TransferCancelled implements Exception {}

class ApiException implements Exception {
  final int status;
  final String code;
  final String message;
  ApiException(this.status, this.code, this.message);
  @override
  String toString() => message;
}

class ApiUser {
  final String id, phone, name, about;
  final String? username;
  ApiUser.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        phone = j['phone'] as String,
        name = (j['name'] as String?) ?? '',
        about = (j['about'] as String?) ?? '',
        username = j['username'] as String?;
}

/// The SMS code was right but this account has a two-step PIN.
class PinRequired implements Exception {
  final String ticket;
  final DateTime? resetAt;
  PinRequired(this.ticket, this.resetAt);
}

class AuthResult {
  final ApiUser user;
  final bool isNew;
  final bool hasPasskey;
  /// The name Truecaller knows, for a new account.
  final String suggestedName;
  AuthResult(this.user, this.isNew, this.hasPasskey, [this.suggestedName = '']);
}

class OtpRequest {
  final String requestId;
  final String phone;
  final bool demo;
  OtpRequest(this.requestId, this.phone, this.demo);
}

/// Talks to the BAATLY Cloudflare backend. The session token lives only in
/// Android Keystore-backed secure storage, never in plain preferences.
class Api {
  Api._();
  static final Api instance = Api._();

  static const _storage = FlutterSecureStorage();
  static const _tokenKey = 'session_token';
  static String _device = 'Android phone';
  static String get deviceName => _device;

  /// "OnePlus CPH2609" etc., shown in Linked devices.
  static Future<void> _loadDeviceName() async {
    try {
      final a = await DeviceInfoPlugin().androidInfo;
      final brand = a.manufacturer.isEmpty ? '' : '${a.manufacturer[0].toUpperCase()}${a.manufacturer.substring(1)} ';
      _device = '$brand${a.model}'.trim();
    } catch (_) {}
  }

  /// Media bytes sent / received on this phone (Storage and data → Network usage).
  static Future<void> addUsage({int sent = 0, int received = 0}) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (sent > 0) p.setInt('net_sent', (p.getInt('net_sent') ?? 0) + sent);
      if (received > 0) p.setInt('net_recv', (p.getInt('net_recv') ?? 0) + received);
    } catch (_) {}
  }

  String? _token;
  String? _userId;
  static const _userIdKey = 'user_id';

  /// BAATLY id of the logged-in user (null when logged out).
  String? get userId => _token == null ? null : _userId;
  String? get token => _token;

  Future<void> rememberUserId(String id) async {
    _userId = id;
    try {
      await _storage.write(key: _userIdKey, value: id);
    } catch (_) {}
  }

  /// Uploads encrypted bytes (with real network progress 0..1); returns the media id.
  Future<String> upload(List<int> bytes, {void Function(double)? onProgress, bool Function()? cancelled}) async {
    final client = _uploader;
    try {
      final req = await client.postUrl(Uri.parse('$kApiBase/v1/media'));
      req.headers.set('content-type', 'application/octet-stream');
      if (_token != null) req.headers.set('authorization', 'Bearer $_token');
      req.contentLength = bytes.length;
      const chunk = 64 * 1024;
      for (var i = 0; i < bytes.length; i += chunk) {
        final end = i + chunk > bytes.length ? bytes.length : i + chunk;
        if (cancelled?.call() == true) {
          req.abort();
          throw TransferCancelled();
        }
        req.add(bytes.sublist(i, end));
        await req.flush(); // waits until it's actually sent
        onProgress?.call(end / bytes.length);
      }
      final res = await req.close().timeout(const Duration(minutes: 2));
      final body = await res.transform(utf8.decoder).join();
      Map<String, dynamic> d = {};
      try {
        d = jsonDecode(body) as Map<String, dynamic>;
      } catch (_) {}
      if (res.statusCode >= 400) throw ApiException(res.statusCode, (d['error'] as String?) ?? 'ERROR', _friendly(d));
      unawaited(addUsage(sent: bytes.length));
      return d['id'] as String;
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'NETWORK', "Couldn't upload. Check your internet.");
    }
  }

  // One shared connection pool: reusing the TLS connection saves a
  // full handshake (often 300-800 ms on mobile) on every request.
  static final http.Client _http = http.Client();
  static final HttpClient _uploader = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 60);

  /// Downloads encrypted media bytes (with progress 0..1).
  Future<List<int>> download(String id, {void Function(double)? onProgress, bool Function()? cancelled}) async {
    final req = http.Request('GET', Uri.parse('$kApiBase/v1/media/$id'));
    if (_token != null) req.headers['authorization'] = 'Bearer $_token';
    http.StreamedResponse r;
    try {
      r = await _http.send(req).timeout(const Duration(minutes: 1));
    } catch (_) {
      throw ApiException(0, 'NETWORK', "Couldn't download. Check your internet.");
    }
    if (r.statusCode >= 400) {
      final body = await r.stream.bytesToString();
      Map<String, dynamic> d = {};
      try {
        d = jsonDecode(body) as Map<String, dynamic>;
      } catch (_) {}
      throw ApiException(r.statusCode, (d['error'] as String?) ?? 'ERROR', _friendly(d));
    }
    final total = r.contentLength ?? 0;
    final out = <int>[];
    try {
      await for (final c in r.stream.timeout(const Duration(minutes: 2))) {
        if (cancelled?.call() == true) throw TransferCancelled();
        out.addAll(c);
        if (total > 0) onProgress?.call(out.length / total);
      }
    } on TransferCancelled {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'NETWORK', "Couldn't download. Check your internet.");
    }
    unawaited(addUsage(received: out.length));
    return out;
  }

  /// Big files: one encrypted part of a multipart upload. Returns the part's etag.
  Future<String> putPart(String id, String upload, int n, List<int> bytes) async {
    final req = http.Request('PUT', Uri.parse('$kApiBase/v1/media/big/$id/$n?u=${Uri.encodeQueryComponent(upload)}'))
      ..headers['content-type'] = 'application/octet-stream'
      ..bodyBytes = bytes;
    if (_token != null) req.headers['authorization'] = 'Bearer $_token';
    http.Response r;
    try {
      r = await _http.send(req).then(http.Response.fromStream).timeout(const Duration(minutes: 4));
    } catch (_) {
      throw ApiException(0, 'NETWORK', "Couldn't upload. Check your internet.");
    }
    Map<String, dynamic> d = {};
    try {
      d = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {}
    if (r.statusCode >= 400) throw ApiException(r.statusCode, (d['error'] as String?) ?? 'ERROR', _friendly(d));
    unawaited(addUsage(sent: bytes.length));
    return d['etag'] as String;
  }

  /// Same as [putPart], streamed in 64 KB slices so progress moves smoothly.
  Future<String> putPartStreamed(String id, String upload, int n, List<int> bytes, void Function(int sent) onSent, {bool Function()? cancelled}) async {
    try {
      final req = await _uploader.putUrl(Uri.parse('$kApiBase/v1/media/big/$id/$n?u=${Uri.encodeQueryComponent(upload)}'));
      req.headers.set('content-type', 'application/octet-stream');
      if (_token != null) req.headers.set('authorization', 'Bearer $_token');
      req.contentLength = bytes.length;
      const slice = 64 * 1024;
      for (var i = 0; i < bytes.length; i += slice) {
        final end = i + slice > bytes.length ? bytes.length : i + slice;
        if (cancelled?.call() == true) {
          req.abort();
          throw TransferCancelled();
        }
        req.add(bytes.sublist(i, end));
        await req.flush().timeout(const Duration(minutes: 2));
        onSent(end);
      }
      final res = await req.close().timeout(const Duration(minutes: 2));
      final body = await res.transform(utf8.decoder).join();
      Map<String, dynamic> d = {};
      try {
        d = jsonDecode(body) as Map<String, dynamic>;
      } catch (_) {}
      if (res.statusCode >= 400) throw ApiException(res.statusCode, (d['error'] as String?) ?? 'ERROR', _friendly(d));
      unawaited(addUsage(sent: bytes.length));
      return d['etag'] as String;
    } on ApiException {
      rethrow;
    } on TransferCancelled {
      rethrow;
    } catch (_) {
      if (cancelled?.call() == true) throw TransferCancelled();
      onSent(0);
      throw ApiException(0, 'NETWORK', "Couldn't upload. Check your internet.");
    }
  }

  static int _came = 0;
  static final HttpClient _downloader = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 30)
    ..autoUncompress = false;

  /// Bytes [offset, offset+length) of a stored file, as they arrive.
  Future<Stream<List<int>>> openRange(String id, int offset, int length) async {
    final HttpClientResponse r;
    try {
      final req = await _downloader.getUrl(Uri.parse('$kApiBase/v1/media/$id'));
      req.headers.set('range', 'bytes=$offset-${offset + length - 1}');
      if (_token != null) req.headers.set('authorization', 'Bearer $_token');
      r = await req.close().timeout(const Duration(seconds: 15));
    } catch (_) {
      throw ApiException(0, 'NETWORK', "Couldn't download. Check your internet.");
    }
    if (r.statusCode != 206) {
      Map<String, dynamic> d = {};
      try {
        d = jsonDecode(await r.transform(utf8.decoder).join()) as Map<String, dynamic>;
      } catch (_) {}
      throw ApiException(r.statusCode < 400 ? 502 : r.statusCode, (d['error'] as String?) ?? 'ERROR', _friendly(d));
    }
    return r.map((c) {
      _came += c.length;
      if (_came > 1 << 20) {
        unawaited(addUsage(received: _came));
        _came = 0;
      }
      return c;
    });
  }

  /// Same as [getRange], reporting bytes as they arrive.
  Future<List<int>> getRangeStreamed(String id, int offset, int length, void Function(int got) onGot, {bool Function()? cancelled}) async {
    final req = http.Request('GET', Uri.parse('$kApiBase/v1/media/$id'))..headers['range'] = 'bytes=$offset-${offset + length - 1}';
    if (_token != null) req.headers['authorization'] = 'Bearer $_token';
    try {
      final r = await _http.send(req).timeout(const Duration(minutes: 2));
      if (r.statusCode >= 400) {
        final body = await r.stream.bytesToString();
        Map<String, dynamic> d = {};
        try {
          d = jsonDecode(body) as Map<String, dynamic>;
        } catch (_) {}
        throw ApiException(r.statusCode, (d['error'] as String?) ?? 'ERROR', _friendly(d));
      }
      final out = BytesBuilder(copy: false);
      await for (final c in r.stream.timeout(const Duration(minutes: 2))) {
        if (cancelled?.call() == true) throw TransferCancelled();
        out.add(c);
        onGot(out.length);
      }
      unawaited(addUsage(received: out.length));
      return out.takeBytes();
    } on ApiException {
      rethrow;
    } on TransferCancelled {
      rethrow;
    } catch (_) {
      onGot(0);
      throw ApiException(0, 'NETWORK', "Couldn't download. Check your internet.");
    }
  }

  /// Big files: bytes [offset, offset+length) of a stored file.
  Future<List<int>> getRange(String id, int offset, int length) async {
    final req = http.Request('GET', Uri.parse('$kApiBase/v1/media/$id'))..headers['range'] = 'bytes=$offset-${offset + length - 1}';
    if (_token != null) req.headers['authorization'] = 'Bearer $_token';
    http.Response r;
    try {
      r = await _http.send(req).then(http.Response.fromStream).timeout(const Duration(minutes: 4));
    } catch (_) {
      throw ApiException(0, 'NETWORK', "Couldn't download. Check your internet.");
    }
    if (r.statusCode >= 400) {
      Map<String, dynamic> d = {};
      try {
        d = jsonDecode(r.body) as Map<String, dynamic>;
      } catch (_) {}
      throw ApiException(r.statusCode, (d['error'] as String?) ?? 'ERROR', _friendly(d));
    }
    unawaited(addUsage(received: r.bodyBytes.length));
    return r.bodyBytes;
  }

  /// Authenticated JSON call, used by the messenger.
  /// Raw bytes to our own server.
  Future<Map<String, dynamic>> putBytes(String path, List<int> bytes) async {
    final r = await _http.put(Uri.parse('$kApiBase$path'), headers: {'authorization': 'Bearer $_token', 'content-type': 'application/octet-stream'}, body: bytes).timeout(const Duration(minutes: 3));
    final d = jsonDecode(r.body.isEmpty ? '{}' : r.body) as Map<String, dynamic>;
    if (r.statusCode >= 400) throw ApiException(r.statusCode, d['error'] as String? ?? 'ERROR', d['message'] as String? ?? 'Something went wrong');
    return d;
  }

  Future<Map<String, dynamic>> request(String method, String path, [Object? body]) => _call(method, path, body);

  /// A call made as another account kept on this phone (two numbers in one app).
  Future<Map<String, dynamic>> requestAs(String token, String method, String path, [Object? body]) async {
    final req = http.Request(method, Uri.parse('$kApiBase$path'))
      ..headers.addAll({'content-type': 'application/json', 'authorization': 'Bearer $token'});
    if (body != null) req.body = jsonEncode(body);
    http.Response r;
    try {
      r = await _http.send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException(0, 'NETWORK', "Can't reach the server. Check your internet and try again.");
    }
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {}
    if (r.statusCode >= 400) throw ApiException(r.statusCode, (data['error'] as String?) ?? 'ERROR', _friendly(data));
    return data;
  }
  final _auth = PasskeyAuthenticator();

  static const _dkIdKey = 'device_key_id';
  static const _dkSeedKey = 'device_key_seed';
  String? _deviceKeyId;
  final _localAuth = LocalAuthentication();

  DateTime _loaded = DateTime(0);

  /// [fresh]: what was read less than this long ago will do.
  Future<void> load({Duration? fresh}) async {
    if (fresh != null && _token != null && DateTime.now().difference(_loaded) < fresh) return;
    await _loadDeviceName();
    try {
      _token = await _storage.read(key: _tokenKey);
      _userId = await _storage.read(key: _userIdKey);
      _deviceKeyId = await _storage.read(key: _dkIdKey);
      _loaded = DateTime.now();
    } catch (_) {
      _token = null;
    }
  }

  /// True when fingerprint login is set up on this phone.
  bool get hasFingerprint => _deviceKeyId != null;

  bool get loggedIn => _token != null;

  Future<void> _setToken(String? t) async {
    _token = t;
    if (t == null) {
      await _storage.delete(key: _tokenKey);
    } else {
      await _storage.write(key: _tokenKey, value: t);
    }
  }

  /// This login no longer counts: logged in on another phone, or logged out from there.
  void Function()? onSignedOut;
  bool _leaving = false; // logging out here, on purpose

  Future<void> _ended(String used) async {
    if (_token != used) return; // another account, or a new login, meanwhile
    try {
      // This may run beside the app (a notification) and know an old login only: leave a newer one alone.
      if (await _storage.read(key: _tokenKey) == used) await _storage.delete(key: _tokenKey);
    } catch (_) {}
    if (_token != used) return;
    _token = null;
    if (!_leaving) onSignedOut?.call();
  }

  Future<Map<String, dynamic>> _call(String method, String path, [Object? body]) async {
    final used = _token;
    final uri = Uri.parse('$kApiBase$path');
    final headers = {
      'content-type': 'application/json',
      if (_token != null) 'authorization': 'Bearer $_token',
    };
    http.Response r;
    try {
      final req = http.Request(method, uri)..headers.addAll(headers);
      if (body != null) req.body = jsonEncode(body);
      r = await _http.send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException(0, 'NETWORK', 'Can\'t reach the server. Check your internet and try again.');
    }
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {}
    if (r.statusCode >= 400) {
      if (r.statusCode == 401 && used != null && data['error'] == 'UNAUTHENTICATED') await _ended(used);
      throw ApiException(r.statusCode, (data['error'] as String?) ?? 'ERROR', _friendly(data));
    }
    return data;
  }

  String _friendly(Map<String, dynamic> d) {
    final code = d['error'] as String? ?? '';
    final msg = d['message'] as String? ?? '';
    if (msg.isNotEmpty && msg != code) return msg;
    return switch (code) {
      'INVALID_PHONE' => 'Enter a valid mobile number',
      'TOO_MANY_OTP' || 'OTP_LIMIT_REACHED' => 'Too many codes requested. Please try again later.',
      'OTP_ALREADY_SENT' => 'A code was already sent. Please check your SMS.',
      'WRONG_OTP' => 'Incorrect code',
      'OTP_EXPIRED' => 'Code expired. Request a new one.',
      'USERNAME_TAKEN' => 'This username is already taken',
      'OTP_NOT_CONFIGURED' => 'OTP service is not set up yet',
      'OTP_PROVIDER_AUTH_FAILED' || 'OTP_SEND_FAILED' || 'OTP_CHECK_FAILED' =>
        "We couldn't send the SMS right now. Please try again in a few minutes. ($code)",
      'SERVER_ERROR' => 'Something went wrong on our side. Please try again. ($code)',
      _ => 'Something went wrong. Please try again.',
    };
  }

  // ------------------------------------------------------------ OTP
  Future<OtpRequest> sendOtp(String countryCode, String number) async {
    final d = await _call('POST', '/v1/auth/otp/send', {'countryCode': countryCode.replaceAll('+', ''), 'number': number});
    return OtpRequest(d['requestId'] as String, d['phone'] as String, d['demo'] == true);
  }

  /// Change number: the code goes to the new one.
  Future<OtpRequest> sendNumberCode(String countryCode, String number, {String? pin}) async {
    final d = await _call('POST', '/v1/me/number/send', {'countryCode': countryCode, 'number': number, if (pin != null) 'pin': pin});
    return OtpRequest(d['requestId'] as String, d['phone'] as String, d['demo'] == true);
  }

  /// Fingerprint or screen lock before something that can't be taken back. A phone without a lock has nothing to ask.
  Future<void> confirmMe(String reason) async {
    try {
      await _askFingerprint(reason);
    } on ApiException catch (e) {
      if (e.code != 'NO_LOCK') rethrow;
    }
  }

  Future<AuthResult> verifyOtp(String requestId, String code) async =>
      _pinOrSession(await _call('POST', '/v1/auth/otp/verify', {'requestId': requestId, 'code': code, 'device': _device}));

  /// The server asks Truecaller itself whose number this is.
  Future<AuthResult> loginWithTruecaller(String code, String codeVerifier) async =>
      _pinOrSession(await _call('POST', '/v1/auth/truecaller', {'code': code, 'codeVerifier': codeVerifier, 'device': _device}));

  Future<AuthResult> _pinOrSession(Map<String, dynamic> d) async {
    if (d['needPin'] == true) {
      throw PinRequired(d['ticket'] as String, d['resetAt'] is int ? DateTime.fromMillisecondsSinceEpoch(d['resetAt'] as int) : null);
    }
    return _session(d);
  }

  Future<AuthResult> verifyPin(String ticket, String pin) async => _session(await _call('POST', '/v1/auth/pin', {'ticket': ticket, 'pin': pin}));

  /// "Forgot PIN": you can log in without it after 7 days.
  Future<DateTime?> forgotPin(String ticket) async {
    final d = await _call('POST', '/v1/auth/pin/reset', {'ticket': ticket});
    return d['resetAt'] is int ? DateTime.fromMillisecondsSinceEpoch(d['resetAt'] as int) : null;
  }

  Future<bool> twoStepEnabled() async => (await _call('GET', '/v1/me/two-step'))['enabled'] == true;
  Future<void> setTwoStep(String pin) async => _call('PUT', '/v1/me/two-step', {'pin': pin});
  Future<void> offTwoStep() async => _call('DELETE', '/v1/me/two-step');

  Future<AuthResult> _session(Map<String, dynamic> d) async {
    await _setToken(d['token'] as String);
    final user = ApiUser.fromJson(d['user'] as Map<String, dynamic>);
    _userId = user.id;
    try {
      await _storage.write(key: _userIdKey, value: user.id);
    } catch (_) {}
    return AuthResult(user, d['isNew'] == true, d['hasPasskey'] == true, d['suggestedName'] is String ? d['suggestedName'] as String : '');
  }

  // ------------------------------------------------------------ profile
  Future<ApiUser> updateProfile({required String name, required String username, required String about}) async {
    final d = await _call('PATCH', '/v1/me', {'name': name, 'username': username, 'about': about});
    return ApiUser.fromJson(d['user'] as Map<String, dynamic>);
  }

  Future<bool> usernameAvailable(String u) async {
    final d = await _call('GET', '/v1/username/available?u=${Uri.encodeQueryComponent(u)}');
    return d['available'] == true;
  }

  /// Two accounts on one phone: make a saved session the active one.
  Future<void> adoptSession(String token, String userId) async {
    await _setToken(token);
    await rememberUserId(userId);
  }

  /// Leave this session logged in on the server (it's kept for switching back)
  /// but drop it from this phone's active slot.
  Future<void> dropLocalSession() async {
    await _setToken(null);
    _userId = null;
    try {
      await _storage.delete(key: _userIdKey);
    } catch (_) {}
  }

  Future<void> logout() async {
    _leaving = true;
    try {
      if (_token != null) await _call('POST', '/v1/auth/logout');
    } catch (_) {}
    await _setToken(null);
    _leaving = false;
  }

  /// Removes this account's passkeys from the server so a fresh one can be created.
  Future<void> resetPasskeys() async {
    await _call('DELETE', '/v1/me/passkeys');
  }

  Future<void> deleteAccount() async {
    _leaving = true;
    try {
      await _call('DELETE', '/v1/me');
      await _setToken(null);
    } finally {
      _leaving = false;
    }
    await _clearDeviceKey();
  }

  // ------------------------------------------------------------ fingerprint (device key)
  // A private key is created on this phone and stays in Android Keystore-backed
  // storage. The server only keeps the public key. Logging in = fingerprint /
  // screen lock check, then signing a one-time challenge from the server.

  Future<void> _askFingerprint(String reason) async {
    bool ok;
    try {
      if (!await _localAuth.isDeviceSupported()) {
        throw ApiException(-1, 'NO_LOCK', 'Set a fingerprint or screen lock on this phone first (phone Settings → Security).');
      }
      ok = await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(biometricOnly: false, stickyAuth: true),
      );
    } on PlatformException catch (e) {
      throw ApiException(-1, 'FINGERPRINT', "Fingerprint didn't work. [${e.code}] ${e.message ?? ''}".trim());
    }
    if (!ok) throw ApiException(-1, 'CANCELLED', 'Cancelled');
  }

  /// Turns on fingerprint login for the logged-in user on this phone.
  Future<void> enableFingerprint() async {
    await _askFingerprint('Confirm to turn on fingerprint login');
    final algo = crypto.Ed25519();
    final kp = await algo.newKeyPair();
    final seed = await kp.extractPrivateKeyBytes();
    final pub = (await kp.extractPublicKey()).bytes;
    final d = await _call('POST', '/v1/auth/device/register', {'publicKey': _b64url(pub), 'device': _device});
    final id = d['keyId'] as String;
    await _storage.write(key: _dkSeedKey, value: base64Encode(seed));
    await _storage.write(key: _dkIdKey, value: id);
    _deviceKeyId = id;
  }

  /// Logs in with the key saved on this phone after a fingerprint check.
  Future<AuthResult> loginWithFingerprint() async {
    final id = _deviceKeyId;
    final seedB64 = await _storage.read(key: _dkSeedKey);
    if (id == null || seedB64 == null) {
      await _clearDeviceKey();
      throw ApiException(-1, 'NO_KEY', 'Fingerprint login is not set up on this phone. Log in with OTP.');
    }
    await _askFingerprint('Confirm it\'s you to log in to BAATLY');
    final Map<String, dynamic> ch;
    try {
      ch = await _call('POST', '/v1/auth/device/challenge', {'keyId': id});
    } on ApiException catch (e) {
      if (e.code == 'DEVICE_KEY_NOT_FOUND') await _clearDeviceKey();
      rethrow;
    }
    final kp = await crypto.Ed25519().newKeyPairFromSeed(base64Decode(seedB64));
    final sig = await crypto.Ed25519().sign(utf8.encode(ch['challenge'] as String), keyPair: kp);
    try {
      final d = await _call('POST', '/v1/auth/device/verify',
          {'flowId': ch['flowId'], 'keyId': id, 'signature': _b64url(sig.bytes), 'device': _device});
      return _session(d);
    } on ApiException catch (e) {
      if (e.code == 'DEVICE_KEY_NOT_FOUND' || e.code == 'BAD_SIGNATURE') await _clearDeviceKey();
      rethrow;
    }
  }

  /// Turns fingerprint login off for this phone.
  Future<void> disableFingerprint() async {
    final id = _deviceKeyId;
    if (id != null && _token != null) {
      try {
        await _call('DELETE', '/v1/me/device-keys/$id');
      } catch (_) {}
    }
    await _clearDeviceKey();
  }

  Future<void> _clearDeviceKey() async {
    _deviceKeyId = null;
    try {
      await _storage.delete(key: _dkIdKey);
      await _storage.delete(key: _dkSeedKey);
    } catch (_) {}
  }

  static String _b64url(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  // ------------------------------------------------------------ passkeys
  /// Creates a passkey for the logged-in user (fingerprint / screen lock).
  Future<void> createPasskey() async {
    final o = await _call('POST', '/v1/auth/passkey/register/options');
    final req = RegisterRequestType.fromJson(o['options'] as Map<String, dynamic>);
    final RegisterResponseType res;
    try {
      res = await _auth.register(req);
    } on AuthenticatorException catch (e) {
      throw _passkeyError(e);
    }
    await _call('POST', '/v1/auth/passkey/register/verify', {'flowId': o['flowId'], 'response': res.toJson(), 'device': _device});
  }

  /// Signs in with a passkey saved on this phone / Google account.
  Future<AuthResult> loginWithPasskey({String? countryCode, String? number}) async {
    final o = await _call('POST', '/v1/auth/passkey/login/options',
        number != null && number.length >= 6 ? {'countryCode': countryCode?.replaceAll('+', ''), 'number': number} : <String, dynamic>{});
    final req = AuthenticateRequestType.fromJson(o['options'] as Map<String, dynamic>, preferImmediatelyAvailableCredentials: false);
    final AuthenticateResponseType res;
    try {
      res = await _auth.authenticate(req);
    } on AuthenticatorException catch (e) {
      throw _passkeyError(e);
    }
    final d = await _call('POST', '/v1/auth/passkey/login/verify', {'flowId': o['flowId'], 'response': res.toJson(), 'device': _device});
    return _session(d);
  }

  ApiException _passkeyError(AuthenticatorException e) {
    final msg = switch (e) {
      PasskeyAuthCancelledException() => 'Cancelled',
      NoCredentialsAvailableException() => 'No BAATLY passkey found. Type your phone number above and tap "Log in with passkey" again, or log in with OTP.',
      DeviceNotSupportedException() || PasskeyUnsupportedException() => "This phone doesn't support passkeys. Log in with OTP.",
      DomainNotAssociatedException(:final message) => 'Passkey setup is incomplete (app not linked to domain). [domain] ${message ?? ''}',
      NoCreateOptionException(:final message) =>
        'No passkey provider is on. Open phone Settings → Passwords & accounts (or Autofill) and turn on Google Password Manager. [no-create-option] ${message ?? ''}',
      MissingGoogleSignInException() => 'Sign in to a Google account on this phone to save passkeys. [missing-google-sign-in]',
      SyncAccountNotAvailableException() => 'Your Google account needs to sync passwords. Check Google Password Manager settings. [sync-account]',
      ExcludeCredentialsCanNotBeRegisteredException() => 'ALREADY_EXISTS',
      TimeoutException() => 'Passkey request timed out. Please try again. [timeout]',
      UnhandledAuthenticatorException(:final code, :final message) => "Passkey didn't work. [$code] ${message ?? ''}",
      _ => "Passkey didn't work. [${e.runtimeType}]",
    };
    final code = switch (e) {
      PasskeyAuthCancelledException() => 'CANCELLED',
      ExcludeCredentialsCanNotBeRegisteredException() => 'ALREADY_EXISTS',
      _ => 'PASSKEY',
    };
    return ApiException(-1, code, msg.trim());
  }
}
