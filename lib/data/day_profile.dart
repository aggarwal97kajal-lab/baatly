import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'media.dart';
import 'messenger.dart';

class DaySlot {
  final String name;
  int from, to; // minutes from midnight
  String? photo; // on this phone
  DaySlot(this.name, this.from, this.to, [this.photo]);

  bool holds(int m) => from < to ? m >= from && m < to : m >= from || m < to;
}

/// Dynamic profile: another photo at another time of day. The server changes it, so it works with this phone off.
class DayProfile extends ChangeNotifier {
  DayProfile._();
  static final instance = DayProfile._();
  @visibleForTesting
  DayProfile.test();

  static List<DaySlot> _fresh() => [DaySlot('Morning', 360, 540), DaySlot('Professional', 540, 1080), DaySlot('Casual', 1080, 1320), DaySlot('Sleeping Baatu and Lyra', 1320, 360)];

  bool on = false;
  List<DaySlot> slots = _fresh();
  int _offset = 0;
  String? _of;

  static int get _now => DateTime.now().timeZoneOffset.inMinutes;
  String get _key => 'day_profile_${Messenger.instance.myId}';

  /// Whose turn it is. Null: my usual photo.
  DaySlot? get current {
    if (!on) return null;
    final t = DateTime.now(), m = t.hour * 60 + t.minute;
    for (final s in slots) {
      if (s.photo != null && s.holds(m)) return s;
    }
    return null;
  }

  Future<void> load() async {
    final me = Messenger.instance.myId;
    if (_of == me) return;
    final p = await SharedPreferences.getInstance();
    _of = me;
    slots = _fresh();
    on = false;
    final raw = p.getString(_key);
    if (raw != null) {
      final j = jsonDecode(raw) as Map;
      on = j['on'] == true;
      _offset = (j['off'] as num?)?.toInt() ?? 0;
      for (final (i, x) in (j['s'] as List).indexed) {
        if (i >= slots.length) break;
        slots[i]
          ..from = (x as Map)['f'] as int
          ..to = x['t'] as int
          ..photo = x['p'] is String && File(x['p'] as String).existsSync() ? x['p'] as String : null;
      }
    }
    notifyListeners();
  }

  Future<void> _save() async {
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode({
      'on': on,
      'off': _offset,
      's': [for (final s in slots) {'f': s.from, 't': s.to, 'p': s.photo}],
    }));
  }

  /// A new phone: what the server has. Also after a journey: the time zone here.
  Future<void> sync() async {
    try {
      await load();
      final had = (await SharedPreferences.getInstance()).containsKey(_key);
      if (had && (!on || _offset == _now)) return;
      if (had) {
        await setOn(true);
        return;
      }
      final d = await Api.instance.request('GET', '/v1/me/day');
      if (d['on'] != true && (d['slots'] as List? ?? []).isEmpty) return;
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
      await dir.create(recursive: true);
      for (final x in d['slots'] as List) {
        final i = ((x as Map)['slot'] as num).toInt();
        if (i >= slots.length) continue;
        slots[i]
          ..from = (x['from'] as num).toInt()
          ..to = (x['to'] as num).toInt();
        if (x['has'] != 1) continue;
        final f = File('${dir.path}/day_${i}_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await f.writeAsBytes(base64Decode((await Api.instance.request('GET', '/v1/me/day/$i/photo'))['photo'] as String), flush: true);
        slots[i].photo = f.path;
      }
      on = d['on'] == true;
      _offset = on ? _now : _offset;
      await _save();
    } catch (_) {} // the next time
  }

  Future<void> setOn(bool v) async {
    if (v && slots.last.photo == null) await setPhoto(slots.last, await _sleeping());
    await Api.instance.request('PUT', '/v1/me/day', {'on': v, 'offset': _now});
    on = v;
    _offset = _now;
    await _save();
  }

  Future<String> _sleeping() async {
    final b = await rootBundle.load('assets/brand/sleeping.webp');
    final f = File('${(await getApplicationDocumentsDirectory()).path}/photos/day_sleeping.webp');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes), flush: true);
    return f.path;
  }

  Future<void> setPhoto(DaySlot s, String path) async {
    final bytes = await MediaFiles.photoBytes(path);
    await Api.instance.request('PUT', '/v1/me/day/${slots.indexOf(s)}', {'from': s.from, 'to': s.to, 'photo': base64Encode(bytes)});
    s.photo = path;
    await _save();
  }

  Future<void> setTimes(DaySlot s, int from, int to) async {
    if (s.photo != null) await Api.instance.request('PUT', '/v1/me/day/${slots.indexOf(s)}', {'from': from, 'to': to});
    s
      ..from = from
      ..to = to;
    await _save();
  }

  /// My usual photo in this part of the day.
  Future<void> removePhoto(DaySlot s) async {
    await Api.instance.request('DELETE', '/v1/me/day/${slots.indexOf(s)}');
    s.photo = null;
    await _save();
  }
}
