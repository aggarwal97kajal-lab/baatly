import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:baatly_bubble/baatly_bubble.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'media.dart';
import 'models.dart';

/// A file that may be the one they are writing about.
class FoundFile {
  final String name;
  final int size;
  final DateTime at;
  /// On this phone already (from a chat), or in a folder they let BAATLY look in.
  final String? path, uri;
  const FoundFile({required this.name, required this.size, required this.at, this.path, this.uri});
  String get ext => MediaFiles.ext(name).toLowerCase();
}

/// "Kal wali balance sheet bhej raha hoon": finds BalanceSheet_2026.xlsx. All of it happens on this phone.
class FileFinder extends ChangeNotifier {
  FileFinder._();
  static final instance = FileFinder._();

  /// Look in files sent and received in BAATLY.
  bool fromChats = true;
  List<({String uri, String name})> folders = [];
  /// What is in each folder. Null: Android no longer lets us look there.
  final _in = <String, List<FoundFile>?>{};
  final _seen = <String, DateTime>{};
  bool _loaded = false;
  Future<void>? _looking;

  int? count(String uri) => _in[uri]?.length;
  bool lost(String uri) => _in.containsKey(uri) && _in[uri] == null;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      fromChats = p.getBool('ff_chats') ?? true;
      folders = [for (final x in (jsonDecode(p.getString('ff_folders') ?? '[]') as List)) (uri: '${(x as Map)['u']}', name: '${x['n']}')];
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ff_chats', fromChats);
    await p.setString('ff_folders', jsonEncode([for (final f in folders) {'u': f.uri, 'n': f.name}]));
  }

  Future<void> setFromChats(bool on) async {
    fromChats = on;
    notifyListeners();
    await _save();
  }

  /// False: nothing chosen.
  Future<bool> addFolder() async {
    final f = await PickedFolders.pick();
    if (f == null) return false;
    if (!folders.any((x) => x.uri == f.uri)) folders = [...folders, f];
    notifyListeners();
    await _save();
    await look(force: true);
    return true;
  }

  Future<void> removeFolder(String uri) async {
    folders = [for (final f in folders) if (f.uri != uri) f];
    _in.remove(uri);
    notifyListeners();
    await _save();
    await PickedFolders.forget(uri);
  }

  /// Reads the names in the folders again, at most every few minutes.
  Future<void> look({bool force = false}) => _looking ??= _look(force).whenComplete(() => _looking = null);

  Future<void> _look(bool force) async {
    await load();
    for (final f in folders) {
      final last = _seen[f.uri];
      if (!force && last != null && DateTime.now().difference(last) < const Duration(minutes: 5)) continue;
      final l = await PickedFolders.list(f.uri);
      _seen[f.uri] = DateTime.now();
      _in[f.uri] = l == null ? null : [for (final x in l) FoundFile(name: x.name, size: x.size, at: DateTime.fromMillisecondsSinceEpoch(x.at), uri: x.uri)];
      notifyListeners();
    }
  }

  /// Files from chats. Never from what is private there: locked, vanishing or "stop sharing" chats, seen once, disappearing.
  static List<FoundFile> inChats(List<Chat> chats) => [
        for (final c in chats)
          if (!c.locked && c.vanishKeep == null && !c.noShareTheirs)
            for (final m in c.messages)
              if (m.kind == MsgKind.doc && !m.deleted && m.media?['once'] != true && m.expiresAt == null && m.mediaPath != null && m.media?['audio'] != true && '${m.media?['name'] ?? ''}'.isNotEmpty)
                FoundFile(name: '${m.media!['name']}', size: (m.media?['size'] as num?)?.toInt() ?? 0, at: m.time, path: m.mediaPath),
      ];

  Future<List<FoundFile>> find(String text) async {
    await load();
    if (!fromChats && folders.isEmpty) return const [];
    unawaited(look());
    final best = rank(text, [if (fromChats) ...inChats(AppState.instance.chats), for (final f in folders) ...?_in[f.uri]], DateTime.now());
    final out = <FoundFile>[];
    for (final f in best) {
      if (f.path != null && !await File(f.path!).exists()) continue;
      out.add(f);
      if (out.length == 3) break;
    }
    return out;
  }

  // ------------------------------------------------------------------ matching
  /// Says that something is being sent.
  static const _sends = {
    'send', 'sending', 'sent', 'attach', 'attached', 'attaching', 'attachment', 'share', 'sharing', 'file', 'files', 'document', 'documents', 'doc', 'pdf', 'excel', 'xlsx', 'word', 'here', 'enclosed',
    'bhej', 'bhejta', 'bhejti', 'bhejo', 'bhejna', 'bheja', 'bheji', 'bhejunga', 'bhejungi', 'bhejdo', 'bhejdiya', 'dekho', 'dekh', 'dekhlo', 'lo', 'le', 'yeh', 'ye', 'yahi', 'rahi', 'raha',
  };
  static const _small = {
    ..._sends, 'the', 'a', 'an', 'is', 'are', 'was', 'of', 'for', 'to', 'in', 'on', 'at', 'it', 'and', 'or', 'my', 'your', 'our', 'me', 'you', 'we', 'i', 'am', 'this', 'that', 'with', 'from', 'please', 'pls', 'new', 'old', 'final', 'copy', 'image', 'img', 'scan',
    'hai', 'hain', 'ho', 'hoon', 'hu', 'hun', 'tha', 'thi', 'the', 'ka', 'ki', 'ke', 'ko', 'se', 'mein', 'me', 'par', 'pe', 'aur', 'bhi', 'to', 'toh', 'kya', 'kal', 'aaj', 'wali', 'wala', 'wale', 'main', 'mai', 'mujhe', 'tum', 'aap', 'kar', 'karo', 'diya', 'dena', 'dunga', 'dungi', 'de', 'do', 'yesterday', 'today',
  };

  static List<String> words(String s) => s
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAllMapped(RegExp(r'([A-Za-z])(\d)|(\d)([A-Za-z])'), (m) => m[1] != null ? '${m[1]} ${m[2]}' : '${m[3]} ${m[4]}')
      .toLowerCase()
      .split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true))
      .where((w) => w.isNotEmpty)
      .toList();

  /// "salary" and "salaries", "report" and "reports".
  static String _stem(String w) => w.length > 4 && w.endsWith('ies') ? '${w.substring(0, w.length - 3)}y' : w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.substring(0, w.length - 1) : w;

  /// Best first. Only what is clearly meant: two words of its name, or one long one and a word like "send".
  static List<FoundFile> rank(String text, List<FoundFile> files, DateTime now) {
    final said = words(text);
    if (said.length < 2 || text.length > 1000) return const [];
    final sends = said.any(_sends.contains);
    final want = {for (final w in said) if (w.length > 1 && !_small.contains(w)) _stem(w)};
    if (want.isEmpty) return const [];
    final all = said.toSet();
    final day = DateTime(now.year, now.month, now.day);
    final scored = <(double, FoundFile)>[];
    for (final f in files) {
      final dot = f.name.lastIndexOf('.');
      final base = dot > 0 ? f.name.substring(0, dot) : f.name;
      final has = {for (final w in words(base)) _stem(w)};
      // "balancesheet": two words written as one.
      final glued = has.where((w) => w.length > 6).toList();
      var hits = 0, letters = 0, plain = 0;
      for (final w in want) {
        final number = int.tryParse(w) != null;
        if (has.contains(w) || (!number && w.length > 3 && glued.any((g) => g.startsWith(w) || g.endsWith(w)))) {
          hits++;
          if (!number) {
            plain++;
            letters += w.length;
          }
        }
      }
      if (plain == 0 || !(plain >= 2 || (sends && letters >= 4))) continue;
      final useful = has.where((w) => !_small.contains(w) && int.tryParse(w) == null).length;
      var score = hits * 10.0 + 8 * plain / (useful == 0 ? 1 : useful);
      final age = day.difference(DateTime(f.at.year, f.at.month, f.at.day)).inDays;
      if ((all.contains('kal') || all.contains('yesterday')) && age == 1) score += 6;
      if ((all.contains('aaj') || all.contains('today')) && age == 0) score += 6;
      if (all.contains(MediaFiles.ext(f.name).toLowerCase()) || (all.contains('excel') && MediaFiles.ext(f.name).toLowerCase().startsWith('xls')) || (all.contains('word') && MediaFiles.ext(f.name).toLowerCase().startsWith('doc'))) score += 5;
      score += age <= 0 ? 3 : 3 / (1 + age / 30); // newer first
      scored.add((score, f));
    }
    scored.sort((a, b) => b.$1 != a.$1 ? b.$1.compareTo(a.$1) : b.$2.at.compareTo(a.$2.at));
    final out = <FoundFile>[];
    final names = <String>{};
    for (final (s, f) in scored) {
      if (s < scored.first.$1 - 9) break; // far behind the best one
      if (names.add('${f.name.toLowerCase()}|${f.size}')) out.add(f);
    }
    return out;
  }

  // ------------------------------------------------------------------ the file itself
  /// A copy that BAATLY can read: for a look, or to send.
  Future<String?> bring(FoundFile f, {required bool toSend}) async {
    final safe = f.name.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    final dir = toSend ? await MediaFiles.dir() : Directory('${(await getApplicationCacheDirectory()).path}/look');
    final to = '${dir.path}/${toSend ? '${DateTime.now().millisecondsSinceEpoch}_' : ''}$safe';
    try {
      if (f.path != null) {
        if (!toSend) return f.path;
        await File(f.path!).copy(to);
        return to;
      }
      return await PickedFolders.copy(f.uri!, to);
    } catch (_) {
      return null;
    }
  }
}

/// The first rows of a table file, for a look at it. Null: can't be read.
List<List<String>>? tableRows(String path, {int rows = 12, int cols = 6}) {
  try {
    if (path.toLowerCase().endsWith('.csv')) {
      final text = utf8.decode(File(path).openSync().readSync(64 * 1024), allowMalformed: true).replaceFirst('\uFEFF', '');
      return [for (final l in const LineSplitter().convert(text).take(rows)) _csv(l).take(cols).toList()];
    }
    if (File(path).lengthSync() > 15 * 1024 * 1024) return null;
    final zip = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
    String? part(String n) {
      for (final f in zip.files) {
        if (f.name == n) return utf8.decode(f.content as List<int>, allowMalformed: true);
      }
      return null;
    }

    final shared = [for (final m in RegExp(r'<si\b[^>]*?>(.*?)</si>|<si\s*/>', dotAll: true).allMatches(part('xl/sharedStrings.xml') ?? '')) _text(m[1] ?? '')];
    final names = [for (final f in zip.files) if (RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(f.name)) f.name]..sort((a, b) => a.length != b.length ? a.length.compareTo(b.length) : a.compareTo(b));
    if (names.isEmpty) return null;
    final out = <List<String>>[];
    for (final r in RegExp(r'<row\b[^>]*?>(.*?)</row>', dotAll: true).allMatches(part(names.first)!)) {
      final row = List.filled(cols, '');
      var next = 0;
      for (final c in RegExp(r'<c\b([^>]*?)(?:/>|>(.*?)</c>)', dotAll: true).allMatches(r[1]!)) {
        final ref = RegExp(r'\br="([A-Z]+)').firstMatch(c[1]!)?[1];
        final i = ref == null ? next : ref.codeUnits.fold<int>(0, (a, u) => a * 26 + u - 64) - 1;
        next = i + 1;
        if (i >= cols) continue;
        final v = RegExp(r'<v>(.*?)</v>', dotAll: true).firstMatch(c[2] ?? '')?[1];
        if (c[1]!.contains('t="s"')) {
          final n = int.tryParse(v ?? '');
          row[i] = n != null && n < shared.length ? shared[n] : '';
        } else if (c[1]!.contains('t="inlineStr"')) {
          row[i] = _text(c[2] ?? '');
        } else {
          row[i] = _number(_plain(v ?? ''));
        }
      }
      if (row.any((x) => x.isNotEmpty)) out.add(row);
      if (out.length == rows) break;
    }
    // Columns with nothing in them at the end.
    var width = cols;
    while (width > 1 && out.every((r) => r[width - 1].isEmpty)) {
      width--;
    }
    return out.isEmpty ? null : [for (final r in out) r.sublist(0, width)];
  } catch (_) {
    return null;
  }
}

String _plain(String s) => s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&amp;', '&');
String _text(String xml) => _plain([for (final m in RegExp(r'<t\b[^>]*?>(.*?)</t>', dotAll: true).allMatches(xml)) m[1]!].join()).trim();
/// 0.30000000000000004 is not what they see in the sheet.
String _number(String s) {
  final n = double.tryParse(s);
  if (n == null || !s.contains('.')) return s;
  return n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

List<String> _csv(String l) {
  final out = <String>[], b = StringBuffer();
  var quoted = false;
  for (var i = 0; i < l.length; i++) {
    final c = l[i];
    if (c == '"') {
      if (quoted && i + 1 < l.length && l[i + 1] == '"') {
        b.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if ((c == ',' || c == ';' || c == '\t') && !quoted) {
      out.add(b.toString().trim());
      b.clear();
    } else {
      b.write(c);
    }
  }
  return out..add(b.toString().trim());
}
