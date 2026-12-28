import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stickers.dart';

/// The stickers that come with the app, and which ones I use and like. They are part of the
/// APK, so nothing is downloaded for them.
class StickerPack {
  final String name;
  final StickerSet set;
  final List<String> files, labels;
  const StickerPack(this.name, this.set, this.files, this.labels);
}

/// The three kinds that come with BAATLY.
enum StickerSet {
  still('Stickers', 'assets/baatly_stickers/', 'packs.json'),
  motion('Animated', 'assets/baatly_motion/', 'motion.json'),
  duo('Baatu & Lyra', 'assets/baatly_duo/', 'duo.json');

  final String title, folder, list;
  const StickerSet(this.title, this.folder, this.list);
}

/// One sticker in the panel. [id] says where it is: 'a:' in the app, 'm:' one of mine, 'b:' an emoji sticker.
class Stk {
  final String id, label;
  const Stk(this.id, this.label);
  bool get inApp => id.startsWith('a:');
  bool get mine => id.startsWith('m:');
  String get name => id.substring(2);
  String get asset => StickerPacks.assetOf(name);
}

class StickerPacks extends ChangeNotifier {
  StickerPacks._();
  static final instance = StickerPacks._();

  static const _maxRecent = 40;
  static String assetOf(String file) => '${instance._where[file]?.folder ?? StickerSet.still.folder}$file';
  bool moves(Stk s) => s.inApp && _where[s.name] != StickerSet.still;

  List<StickerPack> packs = [];
  List<String> recent = [], favourite = [];
  final _labels = <String, String>{};
  final _where = <String, StickerSet>{};
  Future<void>? _loading;

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    try {
      final all = <StickerPack>[];
      for (final set in StickerSet.values) {
        final raw = jsonDecode(await rootBundle.loadString('${set.folder}${set.list}')) as List;
        all.addAll([for (final p in raw.cast<Map>()) StickerPack('${p['name']}', set, [for (final f in p['files'] as List) '$f'], [for (final l in p['labels'] as List) '$l'])]);
      }
      packs = all;
      for (final p in packs) {
        for (var i = 0; i < p.files.length; i++) {
          _where[p.files[i]] = p.set;
          _labels[p.files[i]] = i < p.labels.length ? p.labels[i] : p.name;
        }
      }
      final prefs = await SharedPreferences.getInstance();
      recent = prefs.getStringList('stk_recent') ?? [];
      favourite = prefs.getStringList('stk_fav') ?? [];
    } catch (_) {
      _loading = null; // the next time the panel opens
    }
    notifyListeners();
  }

  /// Is this one of the app's own? Someone else's phone says so in a message, so it is checked.
  static String? known(Object? file) => file is String && instance._where.containsKey(file) ? file : null;

  Stk _stk(String id) => Stk(id, id.startsWith('a:') ? _labels[id.substring(2)] ?? 'Sticker' : 'Sticker');
  List<StickerPack> packsOf(StickerSet set) => [for (final p in packs) if (p.set == set) p];
  List<Stk> of(StickerPack p) => [for (final f in p.files) _stk('a:$f')];
  List<Stk> get mine => [for (final p in StickerStore.instance.mine) Stk('m:${p.split('/').last}', 'My sticker')];
  List<Stk> get emoji => [for (final p in StickerStore.instance.builtIn) Stk('b:${p.split('/').last}', 'Emoji sticker')];

  /// The file of a sticker on this phone; null for one in the app, or one that was removed.
  String? pathOf(Stk s) => s.inApp ? null : (s.mine ? StickerStore.instance.mine : StickerStore.instance.builtIn).where((p) => p.split('/').last == s.name).firstOrNull;
  bool _there(Stk s) => s.inApp ? _labels.containsKey(s.name) : pathOf(s) != null;
  List<Stk> get recents => [for (final id in recent) _stk(id)].where(_there).toList();
  List<Stk> get favourites => [for (final id in favourite) _stk(id)].where(_there).toList();
  bool liked(Stk s) => favourite.contains(s.id);

  Future<void> like(Stk s, bool on) async {
    favourite.remove(s.id);
    if (on) favourite.insert(0, s.id);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList('stk_fav', favourite);
  }

  Future<void> used(Stk s) async {
    recent
      ..remove(s.id)
      ..insert(0, s.id);
    if (recent.length > _maxRecent) recent.length = _maxRecent;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList('stk_recent', recent);
  }

  /// A file to send. The artwork goes out exactly as it is in the app: WebP, see-through, and still moving if it does.
  Future<String?> fileOf(Stk s) async {
    if (!s.inApp) return pathOf(s);
    final f = File('${(await getApplicationDocumentsDirectory()).path}/stickers/baatly_v1/${s.name}');
    if (await f.exists() && await f.length() > 0) return f.path;
    await f.parent.create(recursive: true);
    final b = await rootBundle.load(s.asset);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes), flush: true);
    await tmp.rename(f.path);
    return f.path;
  }
}
