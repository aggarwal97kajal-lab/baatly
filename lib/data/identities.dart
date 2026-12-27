import 'media.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'api.dart';
import 'contacts.dart';
import 'messenger.dart';
import 'models.dart';

/// How I look to one circle.
class Identity {
  final String kind;
  final String name;
  final String about;
  final int ver;
  String? photo;
  final int coverVer;
  String? cover;
  Identity(this.kind, this.name, this.about, this.ver, this.photo, [this.coverVer = 0, this.cover]);
}

/// Split Identity: one number, a different name, photo and about for each
/// circle. The server decides what each person gets, so nobody's phone ever
/// receives an identity that isn't meant for them.
class Identities extends ChangeNotifier {
  Identities._();
  static final instance = Identities._();

  static const circles = ['family', 'friends', 'office'];
  static const unknown = 'unknown';
  static const kinds = [...circles, unknown];

  static String label(String? kind) => switch (kind) {
        'family' => 'Family',
        'friends' => 'Friends',
        'office' => 'Office',
        'unknown' => 'Unknown numbers',
        _ => 'Main profile',
      };

  final Map<String, Identity> mine = {};
  /// Person -> circle.
  final Map<String, String> people = {};
  /// Group -> how I appear there ('main' or a circle).
  final Map<String, String> groups = {};
  Set<String> _hidden = {};
  String? _uid;

  bool get isOn => mine.isNotEmpty;

  String get _key => 'identities_$_uid';

  /// Loads what this phone knows, then what the server says.
  Future<void> start(String uid) async {
    if (_uid != uid) {
      _uid = uid;
      mine.clear();
      people.clear();
      groups.clear();
      try {
        final p = await SharedPreferences.getInstance();
        _hidden = (p.getStringList('${_key}_hidden') ?? const <String>[]).toSet();
        final s = p.getString(_key);
        if (s != null && _uid == uid) _read(jsonDecode(s) as Map<String, dynamic>, keepPhotos: false);
      } catch (_) {}
      notifyListeners();
    }
    await refresh();
  }

  Future<void> refresh() async {
    if (!kHasBackend || !Api.instance.loggedIn || _uid == null) return;
    try {
      await _take(await Api.instance.request('GET', '/v1/me/identities'));
    } catch (_) {}
  }

  void _read(Map<String, dynamic> d, {bool keepPhotos = true}) {
    final old = {...mine};
    mine.clear();
    for (final x in (d['identities'] as List? ?? [])) {
      final m = (x as Map).cast<String, dynamic>();
      final kind = m['kind'] as String;
      final ver = (m['photo_ver'] as num?)?.toInt() ?? 0;
      final known = keepPhotos && old[kind]?.ver == ver ? old[kind]?.photo : m['photo'] as String?;
      final cv = (m['cover_ver'] as num?)?.toInt() ?? 0;
      final cover = keepPhotos && old[kind]?.coverVer == cv ? old[kind]?.cover : m['cover'] as String?;
      String? have(int v, String? path) => v > 0 && path != null && File(path).existsSync() ? path : null;
      mine[kind] = Identity(kind, m['name'] as String? ?? '', m['about'] as String? ?? '', ver, have(ver, known), cv, have(cv, cover));
    }
    people
      ..clear()
      ..addAll((d['people'] as Map? ?? {}).map((k, v) => MapEntry('$k', '$v')));
    groups
      ..clear()
      ..addAll((d['groups'] as Map? ?? {}).map((k, v) => MapEntry('$k', '$v')));
  }

  Future<void> _take(Map<String, dynamic> d) async {
    final uid = _uid;
    _read(d);
    notifyListeners();
    await _save();
    for (final i in mine.values.toList()) {
      Future<String?> get(String what, int ver) async {
        try {
          final r = await Api.instance.request('GET', '/v1/me/identities/${i.kind}/$what');
          final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
          await dir.create(recursive: true);
          final f = File('${dir.path}/id_${uid}_${i.kind}_${what == 'cover' ? 'cover_' : ''}$ver.jpg');
          await f.writeAsBytes(base64Decode(r['photo'] as String), flush: true);
          return f.path;
        } catch (_) {
          return null;
        }
      }

      if (i.ver > 0) i.photo ??= await get('photo', i.ver);
      if (i.coverVer > 0) i.cover ??= await get('cover', i.coverVer);
    }
    if (_uid != uid) return; // switched account meanwhile
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
          _key,
          jsonEncode({
            'identities': [
              for (final i in mine.values) {'kind': i.kind, 'name': i.name, 'about': i.about, 'photo_ver': i.ver, 'photo': i.photo, 'cover_ver': i.coverVer, 'cover': i.cover}
            ],
            'people': people,
            'groups': groups,
          }));
    } catch (_) {}
  }

  /// Saves one identity. [photo] and [cover]: a new picture's path, '' = no picture, null = unchanged.
  Future<void> put(String kind, {required String name, required String about, String? photo, String? cover, Set<String>? members}) async {
    await _take(await Api.instance.request('PUT', '/v1/me/identities/$kind', {
      'name': name,
      'about': about,
      if (photo != null) 'photo': photo.isEmpty ? null : base64Encode(await MediaFiles.photoBytes(photo)),
      if (members != null) 'people': members.toList(),
    }));
    if (cover == null) return;
    await _take(await Api.instance.request('PUT', '/v1/me/identities/$kind/cover', {'photo': cover.isEmpty ? null : base64Encode(await File(cover).readAsBytes())}));
  }

  Future<void> remove(String kind) async => _take(await Api.instance.request('DELETE', '/v1/me/identities/$kind'));

  /// Puts someone in a circle; null takes them out.
  Future<void> setPerson(String id, String? kind) async => _take(await Api.instance.request('PUT', '/v1/me/identities/person', {'id': id, 'kind': kind}));

  /// How I appear in a group; null = each person sees the one meant for them.
  Future<void> setGroup(String gid, String? kind) async {
    await Api.instance.request('PUT', '/v1/groups/$gid/identity', {'kind': kind});
    kind == null ? groups.remove(gid) : groups[gid] = kind;
    notifyListeners();
    await _save();
  }

  /// What this person sees: a circle, 'unknown', or null for the main profile.
  String? kindFor(Chat c) {
    final k = people[c.peerId];
    if (k != null && mine.containsKey(k)) return k;
    return mine.containsKey(unknown) && isUnsaved(c) ? unknown : null;
  }

  static bool isUnsaved(Chat c) => c.phone != null && ContactBook.instance.names.isNotEmpty && !ContactBook.instance.names.containsKey(c.phone);

  /// Names of the circles the members of this group are in.
  Set<String> circlesIn(Chat g) => {
        for (final u in g.members)
          if (u != Messenger.instance.myId && mine.containsKey(people[u])) label(people[u])
      };

  // ------------------------------------------------------------------ the strip on top of a chat
  bool showsStrip(Chat c) {
    if (!isOn || _hidden.contains(c.id) || c.isNotes || c.isBroadcast || c.left) return false;
    if (c.isRealGroup) return groups[c.groupId] == null && circlesIn(c).length > 1;
    return c.peerId != null && kindFor(c) != null;
  }

  Future<void> hideStrip(Chat c) async {
    _hidden.add(c.id);
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setStringList('${_key}_hidden', _hidden.toList());
  }
}
