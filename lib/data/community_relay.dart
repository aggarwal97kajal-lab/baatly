import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:baatly_link/baatly_link.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';
import 'radio_frame.dart';
import 'relay_policy.dart';

String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
List<int> _bytes(String s) => base64Url.decode(base64Url.normalize(s));

class CommunityRelay extends ChangeNotifier {
  static final instance = CommunityRelay();
  static const _storage = FlutterSecureStorage();
  final _aes = AesGcm.with256bits();
  final _random = Random.secure();
  String? _user, _handle, _secret, _binding, _ack, _request;
  String _mode = 'off';
  bool _offline = false, _foreground = true, _busy = false;
  bool helping = false;
  bool get enabled => _secret != null;
  bool get linked => _binding != null;
  bool get seeking => _mode == 'seek';
  int _epoch = 0;
  DateTime _last = DateTime(0), _started = DateTime(0);
  Future<RadioFrame?> Function()? next;
  Future<bool> Function(RadioFrame)? store;
  void Function(String)? accepted;

  Future<String> _sessionTag() async {
    final hash = await Sha256().hash(utf8.encode(Api.instance.token ?? ''));
    return _b64(hash.bytes);
  }

  Future<void> start(String uid) async {
    if (!Platform.isAndroid) return;
    _user = uid;
    baatlyLink.setMethodCallHandler((call) async {
      if (_mode == 'off') return;
      if (call.method == 'relayConnected') {
        _binding = call.arguments as String;
        _last = DateTime(0);
        notifyListeners();
      } else if (call.method == 'relayStopped') {
        _reset();
      } else if (call.method == 'relayBytes') {
        final data = call.arguments as Map;
        final binding = _binding;
        if (binding == null || binding != data['binding'] || _busy) return;
        final epoch = _epoch;
        _busy = true;
        try {
          final envelope = jsonDecode(utf8.decode(data['bytes'] as Uint8List)) as Map;
          if (_mode == 'help') {
            await _forward(envelope,binding,epoch);
          } else {
            await _reply(envelope,binding,epoch);
          }
        } catch (_) {
          if (_epoch == epoch) _reset();
        } finally { if (_epoch == epoch) _busy = false; }
      }
    });
    try {
      final value = await _storage.read(key:'community_$uid');
      if (uid != _user || value == null) return;
      final cfg = jsonDecode(value);
      final tag = await _sessionTag();
      if (uid != _user || cfg['session'] != tag) return;
      _handle = cfg['handle'] as String?;
      _secret = cfg['secret'] as String?;
      helping = cfg['help'] == true;
      notifyListeners();
    } catch (_) { /* Leave offline outbox available. */ }
  }

  Future<void> configure(bool use, bool help) async {
    final uid = _user;
    if (uid == null || uid != Api.instance.userId) throw StateError('No account');
    String? secret = _secret, handle = _handle;
    if (use && !enabled) {
      final d = await Api.instance.request('POST','/v1/relay/link',{});
      secret = d['secret'] as String;
      handle = d['handle'] as String;
    }
    if (uid != _user || uid != Api.instance.userId) return;
    final revoke = !use && enabled;
    _reset();
    _handle = use ? handle : null;
    _secret = use ? secret : null;
    helping = help;
    notifyListeners();
    await _storage.write(key:'community_$uid',value:jsonEncode({
      'handle':_handle,'secret':_secret,'help':help,'session':await _sessionTag(),
    }));
    if (revoke && uid == _user && !_offline) {
      await Api.instance.request('DELETE','/v1/relay/link');
    }
  }

  void foreground(bool active) {
    _foreground = active;
    if (!active) _reset();
  }

  void stop() {
    _user = _secret = _handle = _ack = null;
    helping = false;
    _offline = false;
    _foreground = true;
    if (Platform.isAndroid) _reset();
  }

  void _reset() {
    _epoch++;
    _busy = false;
    _binding = _request = null;
    final running = _mode != 'off';
    _mode = 'off';
    if (running) {
      unawaited(baatlyLink.invokeMethod<void>('relayMode','off').catchError((Object _) {}));
      notifyListeners();
    }
  }

  Future<void> tick(bool offline) async {
    _offline = offline;
    final target = relayRole(foreground:_foreground,
        signedIn:_user != null && _user == Api.instance.userId,
        offline:offline,enrolled:enabled,volunteer:helping).name;
    final now = DateTime.now();
    if (target != _mode) {
      _reset();
      if (target == 'off') return;
      _mode = target;
      _started = now;
      notifyListeners();
      try { await baatlyLink.invokeMethod<void>('relayMode',target); }
      catch (_) { _reset(); }
      return;
    }
    if (target == 'off' || _busy) return;
    final binding = _binding;
    if (binding == null) {
      if (now.difference(_started).inSeconds > 90) _reset();
      return;
    }
    if (target == 'help') {
      if (now.difference(_started).inSeconds > 120 && _last.isBefore(now.subtract(const Duration(seconds:90)))) _reset();
      return;
    }
    final age = now.difference(_last).inSeconds;
    if (_request != null) {
      if (age > 30) _reset();
      return;
    }
    if (age < 6) return;
    final epoch = _epoch;
    _busy = true;
    try {
      if (await baatlyLink.invokeMethod<bool>('online') != false || _epoch != epoch) return;
      final msg = await next?.call();
      if (epoch != _epoch) return;
      final r = _b64(List<int>.generate(16,(_)=>_random.nextInt(256)));
      final plain = jsonEncode({'r':r,'at':now.millisecondsSinceEpoch,
        if (_ack != null) 'ack':_ack,
        if (msg != null) 'send':{'to':msg.peer,'msgId':msg.id,'body':msg.body},
      });
      final box = await _aes.encrypt(utf8.encode(plain),secretKey:SecretKey(_bytes(_secret!)),
        aad:_aad('request',binding));
      if (epoch != _epoch) return;
      _last = now;
      _request = r;
      // Allow a fast asynchronous reply even before the send future resolves.
      _busy = false;
      await _send(binding,{'handle':_handle,'wire':_b64([...box.nonce,...box.cipherText,...box.mac.bytes])});
    } catch (_) { if (epoch == _epoch) _reset(); }
    finally { if (epoch == _epoch && _request == null) _busy = false; }
  }

  List<int> _aad(String side,String binding) => utf8.encode('baatly-community-v1/$side/$_handle/$binding');

  Future<void> _send(String binding,Map<String,dynamic> envelope) async {
    if (_binding != binding) return;
    final ok = await baatlyLink.invokeMethod<bool>('relaySend',{
      'binding':binding,'bytes':Uint8List.fromList(utf8.encode(jsonEncode(envelope))),
    });
    if (ok != true && binding == _binding) _reset();
  }

  Future<void> _forward(Map env,String binding,int epoch) async {
    if (!helping || _offline || DateTime.now().difference(_last).inSeconds < 3) return;
    final handle = env['handle'], wire = env['wire'];
    if (handle is! String || handle.length != 22 || wire is! String || wire.length > 15000) return;
    if (await baatlyLink.invokeMethod<bool>('online') != true || epoch != _epoch) return;
    _last = DateTime.now();
    final reply = await Api.instance.request('POST','/v1/relay/exchange',
      {'handle':handle,'wire':wire,'binding':binding});
    if (epoch == _epoch && helping) await _send(binding,{'wire':reply['wire']});
  }

  Future<void> _reply(Map env,String binding,int epoch) async {
    if (!_offline || _request == null || !enabled) return;
    final buf = _bytes(env['wire'] as String);
    final plain = await _aes.decrypt(SecretBox(buf.sublist(12,buf.length-16),
      nonce:buf.sublist(0,12),mac:Mac(buf.sublist(buf.length-16))),
      secretKey:SecretKey(_bytes(_secret!)),aad:_aad('reply',binding));
    final data = jsonDecode(utf8.decode(plain));
    if (epoch != _epoch || data['r'] != _request) return;
    _request = _ack = null;
    if (data['accepted'] is String) accepted?.call(data['accepted'] as String);
    final item = data['item'];
    if (item == null) return;
    final stored = await store?.call(RadioFrame(item['peer'] as String,item['id'] as String,item['body'] as String?));
    if (stored == true && epoch == _epoch) _ack = item['event'] as String;
  }
}
