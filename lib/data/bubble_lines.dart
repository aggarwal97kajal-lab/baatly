import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import '../theme/topic_colors.dart';
import 'app_state.dart' show hhmm;
import 'models.dart';
import 'stickers.dart' show isBigEmoji;

/// What the chat bubble (drawn by Android) needs to show a message the way the chat does.
/// [j]: a message as saved in the chats file. [topics]: that chat's topics by id.
/// [storyPath]: a story's own picture on this phone, if it is still there.
Map<String, Object?> bubbleLine(
  Map<String, dynamic> j, {
  String who = '',
  String whoId = '',
  Map<String, Topic> topics = const {},
  bool dark = false,
  String prefix = '',
  String? Function(String id)? storyPath,
}) {
  final me = j['me'] == true;
  final at = DateTime.fromMillisecondsSinceEpoch(((j['at'] ?? j['ts']) as num?)?.toInt() ?? 0);
  final md = (j['md'] as Map?)?.cast<String, dynamic>() ?? const {};
  var kind = MsgKind.values[((j['k'] as int?) ?? 0).clamp(0, MsgKind.values.length - 1)];
  // Contacts shared before 26 Dec 2026 came without their type.
  if (kind == MsgKind.text && '${j['t'] ?? ''}'.isEmpty && md['phone'] is String && md['name'] is String) kind = MsgKind.contact;
  final reactions = [if (j['r'] is String) '${j['r']}', for (final e in ((j['rx'] as Map?) ?? const {}).values) '$e'];
  final o = <String, Object?>{
    'id': j['id'],
    'me': me,
    'ts': at.millisecondsSinceEpoch,
    'time': hhmm(at),
    if (me) 'tick': ((j['s'] as int?) ?? 1).clamp(0, 3),
    if (md['ed'] == true) 'edited': true,
  };
  if (kind == MsgKind.system) return o..['pill'] = j['t'];
  if (!me && who.isNotEmpty) {
    o['who'] = who;
    o['whoColor'] = Mitti.avatarColors[whoId.length % Mitti.avatarColors.length].toARGB32();
  }
  if (j['dl'] == true) return o..addAll({'text': me ? 'You deleted this message' : 'This message was deleted', 'faint': true});

  final tp = topics[j['tpc']] ?? Topic.fromJson(j['tp']);
  if (tp != null && !tp.gone) {
    o['topic'] = tp.name;
    o['topicColor'] = topicInk(tp.color, dark).toARGB32();
  }
  if (reactions.isNotEmpty) o['react'] = '${reactions.toSet().take(3).join()}${reactions.length > 1 ? ' ${reactions.length}' : ''}';
  if (md['fw'] == true) o['tag'] = 'Forwarded';
  if (md['auto'] == true) o['tag'] = 'Auto-reply';

  void picture(Map<String, Object?> to, Map<String, dynamic> from, String thumb) {
    final id = from['id'];
    final path = id is String ? storyPath?.call(id) : null;
    if (path != null) to['path'] = path;
    if (from[thumb] is String) {
      try {
        to['pic'] = base64Decode(from[thumb] as String);
      } catch (_) {}
    }
    if (from['bg'] is int) to['bg'] = from['bg'];
  }

  void card(IconData icon, String title, [String sub = '']) => o['card'] = <String, Object?>{'icon': icon.codePoint, 'title': title, 'sub': sub};
  String s(String k, String or) => (md[k] as String?)?.trim().isNotEmpty == true ? (md[k] as String).trim() : or;

  var text = ((j['t'] ?? j['text']) as String? ?? '').trim(); // 'text': kept by an older BAATLY
  switch (kind) {
    case MsgKind.image || MsgKind.video:
      if (md['once'] == true) {
        card(Icons.looks_one_outlined, kind == MsgKind.video ? 'Video' : 'Photo', 'View once. Open it in BAATLY');
        break;
      }
      if (!me && md['sp'] == true && md['shown'] != true) {
        card(Icons.blur_on_rounded, kind == MsgKind.video ? 'Video' : 'Photo', 'Spoiler. Open it in BAATLY');
        break;
      }
      final rot = (md['rot'] as int?) ?? 0;
      var w = (md['w'] as num?)?.toDouble() ?? 4, h = (md['h'] as num?)?.toDouble() ?? 3;
      if (rot.isOdd) (w, h) = (h, w);
      final path = j['mp'] as String?;
      final p = <String, Object?>{'ratio': w <= 0 || h <= 0 ? 1.33 : (w / h).clamp(0.8, 1.9), 'rot': rot};
      picture(p, md, 'thumb');
      p.remove('path');
      if (kind == MsgKind.image && path != null && File(path).existsSync()) p['path'] = path;
      if (kind == MsgKind.video) p['video'] = true;
      if (md['stk'] == true) o['sticker'] = true;
      o['photo'] = p;
    case MsgKind.voice:
      final secs = (j['vs'] as int?) ?? (md['dur'] as int?) ?? 0;
      final path = j['mp'] as String?;
      if (md['once'] == true) {
        card(Icons.looks_one_outlined, 'Voice message', 'Plays once. Open it in BAATLY');
      } else if (md['audio'] == true) {
        card(Icons.headphones_rounded, s('name', 'Audio'));
      } else {
        o['voice'] = {'secs': secs, if (path != null && File(path).existsSync()) 'path': path};
      }
    case MsgKind.doc:
      card(Icons.insert_drive_file_rounded, s('name', 'Document'));
    case MsgKind.poll:
      card(Icons.poll_rounded, s('q', 'Poll'), 'Poll');
    case MsgKind.location:
      card(Icons.location_on_rounded, md['live'] == true ? 'Live location' : 'Location');
    case MsgKind.contact:
      card(Icons.person_rounded, s('name', 'Contact'), 'Contact');
    case MsgKind.event:
      card(Icons.event_rounded, s('title', 'Event'), 'Event');
    case MsgKind.checklist:
      card(Icons.checklist_rounded, s('title', 'Checklist'), 'Checklist');
    case MsgKind.ledger:
      card(Icons.currency_rupee_rounded, s('title', 'Hisaab'), 'Hisaab');
    case MsgKind.capsule:
      card(Icons.lock_clock_rounded, s('title', 'Capsule'), 'Capsule');
    case MsgKind.screen:
      card(Icons.screen_share_rounded, 'Screen share');
    case MsgKind.call:
      final video = md['v'] == true, missed = md['missed'] == true, secs = (md['dur'] as int?) ?? 0;
      final word = video ? 'video call' : 'voice call';
      card(video ? Icons.videocam_rounded : Icons.call_rounded, !me && missed ? 'Missed $word' : '${word[0].toUpperCase()}${word.substring(1)}',
          !me && missed ? '' : (missed || secs == 0 ? 'No answer' : (secs >= 60 ? '${secs ~/ 60} min' : '$secs sec')));
      if (!me && missed) (o['card'] as Map)['warn'] = true;
      text = ''; // the card says it
    case MsgKind.text || MsgKind.system:
      final lines = text.split('\n');
      if (lines.first.startsWith('↪ ')) {
        o['quote'] = {'text': lines.first.substring(2)};
        text = lines.skip(1).join('\n');
      }
      if (md['sr'] is Map) {
        final sr = (md['sr'] as Map).cast<String, dynamic>();
        final q = <String, Object?>{'title': '${me ? (sr['n'] ?? 'Story') : 'You'} · Story', 'text': sr['t'] ?? '', 'open': '${prefix}story:${sr['id']}'};
        picture(q, sr, 'th');
        o['quote'] = q;
      }
      if (md['mention'] is Map) {
        final mn = (md['mention'] as Map).cast<String, dynamic>();
        final m = <String, Object?>{'title': me ? 'You mentioned them in your story' : 'Mentioned you in their story', 'text': mn['t'] ?? '', if ('${mn['id'] ?? ''}'.isNotEmpty) 'open': '${prefix}story:${mn['id']}'};
        picture(m, mn, 'th');
        o['mention'] = m;
      }
      if (md['lp'] is Map) {
        final lp = (md['lp'] as Map).cast<String, dynamic>();
        final l = <String, Object?>{'title': lp['ti'] ?? '', 'text': lp['de'] ?? '', 'site': lp['s'] ?? '', 'wide': lp['wide'] == true, 'url': lp['u'] ?? ''};
        picture(l, {'im': lp['im']}, 'im');
        o['link'] = l;
      }
      if (o['quote'] == null && o['mention'] == null && isBigEmoji(text)) o['big'] = true;
  }
  if (text.isNotEmpty) o['text'] = text;
  // From a newer BAATLY, perhaps. Never an empty shape with only a time in it.
  if (!const ['text', 'quote', 'mention', 'link', 'card', 'voice', 'photo'].any(o.containsKey)) o.addAll({'text': 'Open BAATLY to see this message', 'faint': true});
  return o;
}

/// Made by the sender's phone, and used in file names on this one: letters, digits, - and _ only.
bool safeId(Object? id) => id is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id);

/// Nothing in it that could be shown: an instruction this version doesn't know.
/// What phones tell each other without showing it. A new one belongs here, or the other phone ignores it.
const controlKeys = ['del', 'opened', 'vote', 'pin', 'unpin', 'live', 'edit', 'cl', 'hs', 'vz', 'nsh', 'rx', 'ss'];

bool emptyMessage(Map<String, dynamic> j) =>
    ((j['k'] as int?) ?? 0) == 0 && '${j['t'] ?? j['text'] ?? ''}'.trim().isEmpty && ((j['md'] as Map?) ?? const {}).isEmpty && j['dl'] != true && j['rx'] is! Map;

/// Says which day it was, above the first message of each day. Not for today alone.
List<Map<String, Object?>> bubbleDays(List<Map<String, Object?>> lines, DateTime now) {
  final out = <Map<String, Object?>>[];
  DateTime? last;
  final today = DateTime(now.year, now.month, now.day);
  for (final l in lines) {
    final at = DateTime.fromMillisecondsSinceEpoch(l['ts'] as int);
    final d = DateTime(at.year, at.month, at.day);
    if (d != last && (last != null || d != today)) {
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      out.add({
        'id': 'day-${d.year}-${d.month}-${d.day}',
        'ts': (l['ts'] as int) - 1,
        'pill': d == today ? 'Today' : (d == DateTime(now.year, now.month, now.day - 1) ? 'Yesterday' : '${d.day} ${months[d.month - 1]}${d.year == now.year ? '' : ' ${d.year}'}'),
      });
    }
    last = d;
    out.add(l);
  }
  return out;
}

/// A decrypted push in the shape of a saved message, so it looks the same before BAATLY has saved it.
Map<String, Object?> pushedMessage(Map<String, dynamic> plain, String id, String from, int now) {
  if (plain['rx'] is Map) return {'rx': plain['rx'], 'f': from, 'at': now};
  if (plain['vm'] == 1) return {'id': id, 't': 'New message', 'me': false, 'at': now, 'f': from}; // vanish mode
  final md = plain['md'] as Map?;
  final kind = MsgKind.values.asNameMap()['${md?['type'] ?? 'text'}'] ?? MsgKind.text;
  return {
    'id': id,
    't': plain['t'] ?? '',
    'me': false,
    'at': plain['ts'] is int ? plain['ts'] : now,
    'f': from,
    if (kind != MsgKind.text) 'k': kind.index,
    if (md != null) 'md': md,
    if (plain['tp'] != null) 'tp': plain['tp'],
  };
}

/// The ticks of my messages in [msgs] (1 sent, 2 delivered, 3 seen), with the receipts that still wait on the server.
/// [others]: the other members, for a group. [seen]: read receipts are on.
Map<String, int> bubbleTicks(List<Map<String, dynamic>> msgs, List<dynamic> receipts, {Set<String>? others, bool seen = true}) {
  final got = <String, Set<String>>{}, read = <String, Set<String>>{};
  for (final x in receipts) {
    final r = (x as Map).cast<String, dynamic>();
    for (final id in (r['msgIds'] as List? ?? const [])) {
      got.putIfAbsent('$id', () => {}).add('${r['from']}');
      if (r['status'] == 'read') read.putIfAbsent('$id', () => {}).add('${r['from']}');
    }
  }
  final out = <String, int>{};
  // One to one: who saw a message saw those before it. Newest first.
  final sawLater = <String?>{};
  for (final m in msgs.reversed) {
    if (m['me'] != true) continue;
    final id = '${m['id']}';
    var tick = ((m['s'] as int?) ?? 1).clamp(0, 3);
    bool all(Map<String, Set<String>> by, String saved) {
      final who = {...?by[id], for (final x in (m[saved] as List? ?? const [])) '$x'};
      return others == null ? (by[id] ?? const {}).isNotEmpty : others.isNotEmpty && others.every(who.contains);
    }

    if (tick < 2 && all(got, 'db')) tick = 2;
    if (seen && tick < 3 && all(read, 'rb')) tick = 3;
    if (others == null && seen && tick > 0) {
      final tp = '${m['tpc'] ?? (m['tp'] as Map?)?['i'] ?? ''}';
      if (tick < 3 && sawLater.contains(tp)) tick = 3;
      if (tick == 3) sawLater.add(tp);
    }
    out[id] = tick;
  }
  return out;
}

/// What stays of a message that was deleted for everyone.
Map<String, dynamic> goneMessage(Map<String, dynamic> m) =>
    {'id': m['id'], 'at': m['at'] ?? m['ts'], 'f': m['f'], 'who': m['who'], 'me': false, 'dl': true}..removeWhere((_, v) => v == null);

/// The messages of one chat: what the chats file has ([saved]) and what came since ([pushed]), oldest first.
List<Map<String, dynamic>> bubbleMessages(List<dynamic> saved, List<Map<String, dynamic>> pushed, {int most = 30, Set<String> gone = const {}, String peer = ''}) {
  final out = <String, Map<String, dynamic>>{};
  for (final x in saved) {
    final j = Map<String, dynamic>.of((x as Map).cast<String, dynamic>());
    out['${j['id']}'] = j;
  }
  for (final j in pushed) {
    if (j['id'] != null) out.putIfAbsent('${j['id']}', () => Map.of(j));
  }
  // Reactions belong on their message, not in a line of their own.
  for (final j in pushed) {
    final rx = j['id'] == null ? j['rx'] : null;
    final m = rx is Map ? out['${rx['m']}'] : null;
    if (m == null) continue;
    final all = Map<String, dynamic>.of(((m['rx'] as Map?) ?? const {}).cast<String, dynamic>());
    final e = '${(rx as Map)['e'] ?? ''}';
    e.isEmpty ? all.remove('${j['f']}') : all['${j['f']}'] = e;
    m['rx'] = all;
  }
  // Deleted for everyone while BAATLY was closed: its own file doesn't know yet.
  // [gone]: "who sent it|its id", so nobody can hide someone else's message.
  if (gone.isNotEmpty) {
    for (final e in out.entries.toList()) {
      if (e.value['me'] != true && gone.contains('${e.value['f'] ?? peer}|${e.key}')) out[e.key] = goneMessage(e.value);
    }
  }
  int at(Map<String, dynamic> j) => ((j['at'] ?? j['ts']) as num?)?.toInt() ?? 0;
  final all = [for (final j in out.values) if (!emptyMessage(j)) j]..sort((a, b) => at(a).compareTo(at(b)));
  return all.length > most ? all.sublist(all.length - most) : all;
}
