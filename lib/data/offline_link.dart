import 'community_relay.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:baatly_link/baatly_link.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'radio_frame.dart';

class OfflineLink extends ChangeNotifier {
  static final instance = OfflineLink();
  static const _storage = FlutterSecureStorage();
  bool offline = false;
  bool connected = false;
  String? _uid, _device, _secret;
  int _gateway = 0, _epoch = 0;
  Timer? _timer;
  StreamSubscription<ConnectionStateUpdate>? _sub;
  late final _ble = FlutterReactiveBle();
  bool _busy = false;
  DateTime _lastHello = DateTime(0);
  Future<RadioFrame?> Function(RadioFrame)? receive;
  Future<RadioFrame?> Function()? next;
  String get label => connected ? 'Offline · Text only · Radio connected'
      : _device == null ? 'Offline · Text only · Waiting for internet'
      : 'Offline · Text only · Waiting for radio';
  bool get enrolled => _device != null;

  Future<void> start(String uid) async {
    stop();
    _uid = uid;
    if (!Platform.isAndroid) return;
    final epoch = _epoch;
    await CommunityRelay.instance.start(uid);
    if (epoch != _epoch) return;
    try {
      final data = await _storage.read(key:'radio_$uid');
      if (epoch != _epoch) return;
      if (data != null) {
        final link = jsonDecode(data);
        _gateway = int.parse(link['gateway'] as String,radix:16);
        _secret = link['secret'] as String;
        _device = link['device'] as String;
      }
    } catch (_) { /* The normal outbox remains available. */ }
    if (epoch != _epoch) return;
    _timer = Timer.periodic(const Duration(seconds:3), (_) => unawaited(tick()));
    await tick();
  }

  Future<void> configure(String uid,Map<String,dynamic>? link) async {
    if (link == null) {
      await _storage.delete(key:'radio_$uid');
    } else {
      await _storage.write(key:'radio_$uid',value:jsonEncode(link));
    }
    if (_uid == uid) await start(uid);
  }

  void stop() {
    CommunityRelay.instance.stop();
    _timer?.cancel();
    _epoch++;
    _uid = _device = _secret = null;
    _disconnect();
    offline = false;
  }

  void _disconnect() {
    final sub = _sub;
    _sub = null;
    unawaited(sub?.cancel());
    if (connected) {
      connected = false;
      notifyListeners();
    }
  }

  QualifiedCharacteristic _char(String uuid) => QualifiedCharacteristic(
      serviceId:Uuid.parse('6ba1b218-15a8-461f-9fa8-5dcae273eafd'),
      characteristicId:Uuid.parse(uuid),deviceId:_device!);
  Future<void> _write(List<int> bytes) => _ble.writeCharacteristicWithResponse(
    _char('f75c76d2-129e-4dad-a1dd-7866124401e7'),value:bytes).timeout(const Duration(seconds:5));

  void _connect(int epoch) {
    late StreamSubscription<ConnectionStateUpdate> s;
    void drop() { if (_sub == s) _disconnect(); }
    s = _ble.connectToDevice(id:_device!,connectionTimeout:const Duration(seconds:12)).listen((event) async {
      if (_sub != s || _epoch != epoch) return;
      if (event.connectionState == DeviceConnectionState.disconnected) drop();
      if (event.connectionState != DeviceConnectionState.connected) return;
      try {
        final mtu = await _ble.requestMtu(deviceId:_device!,mtu:512).timeout(const Duration(seconds:6));
        if (_sub != s || !offline) return;
        if (mtu < 247) { drop(); return; }
        await _write([24,1]); // ToRadio.want_config_id
        if (_sub != s || !offline) return;
        _lastHello = DateTime(0);
        connected = true;
        notifyListeners();
      } catch (_) { drop(); }
    },onError:(Object _) => drop(),onDone:drop);
    _sub = s;
  }

  Future<void> tick() async {
    if (!Platform.isAndroid || _uid == null || _busy) return;
    _busy = true;
    final epoch = _epoch;
    bool valid() => epoch == _epoch && offline && connected;
    try {
      final online = await baatlyLink.invokeMethod<bool>('online');
      if (epoch != _epoch || online == null) return;
      final shouldBeOffline = !online;
      if (offline != shouldBeOffline) {
        offline = shouldBeOffline;
        if (online) _disconnect();
        notifyListeners();
      }
      await CommunityRelay.instance.tick(offline);
      if (epoch != _epoch || !offline || _device == null) return;
      if (CommunityRelay.instance.enabled) {
        _disconnect();
        return;
      }
      if (_sub == null) _connect(epoch);
      if (!connected) return;
      if (DateTime.now().difference(_lastHello).inSeconds >= 120) {
        final data = await RadioFrame.hello(_secret!);
        if (!valid()) return;
        await _write(toRadio(_gateway,data));
        _lastHello = DateTime.now();
      }
      for (var i = 0; i < 24 && valid(); i++) {
        final raw = await _ble.readCharacteristic(_char('2c55e69e-4993-11ed-b878-0242ac120002'))
            .timeout(const Duration(seconds:4));
        if (!valid() || raw.isEmpty) break;
        final payload = fromRadio(raw,_gateway);
        if (payload == null) continue;
        final frame = await RadioFrame.downlink(_secret!,payload);
        if (frame == null || !valid()) continue;
        final reply = await receive?.call(frame);
        if (reply != null && valid()) await _send(reply,valid);
        return;
      }
      if (!valid()) return;
      final pending = await next?.call();
      if (pending != null && valid()) await _send(pending,valid);
    } catch (_) {
      if (epoch == _epoch) _disconnect();
    } finally { _busy = false; }
  }

  Future<void> _send(RadioFrame frame,bool Function() valid) async {
    final data = await frame.uplink(_secret!);
    if (data != null && valid() && await baatlyLink.invokeMethod<bool>('online') == false && valid()) {
      await _write(toRadio(_gateway,data));
    }
  }
}
