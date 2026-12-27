import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'app_state.dart';
import 'messenger.dart';
import 'models.dart';

/// Baatu (reminders, tasks) and Lyra (documents) in Saved Messages.
/// Plain rules on this phone: nothing written there is sent anywhere. The server only gets
/// the time to ring at.
class Assistant {
  Assistant._();

  // ------------------------------------------------------------------ Lyra
  /// Folder id → name, and words in a file's name that belong to it.
  static const folders = <String, (String, List<String>)>{
    'bills': ('Bills', ['bill', 'bills', 'invoice', 'receipt', 'recharge', 'electricity', 'bijli', 'rent', 'challan', 'gst', 'emi', 'payment', 'raseed', 'rasid']),
    'ids': ('ID cards', ['aadhaar', 'aadhar', 'adhar', 'adhaar', 'pan', 'pancard', 'passport', 'licence', 'license', 'voter', 'epic', 'dl', 'rc', 'id', 'idcard', 'ration', 'visa']),
    'tickets': ('Tickets', ['ticket', 'tickets', 'boarding', 'pnr', 'irctc', 'flight', 'train', 'bus', 'booking', 'hotel', 'eticket', 'itinerary']),
    'medical': ('Medical', ['medical', 'prescription', 'medicine', 'lab', 'blood', 'xray', 'mri', 'scan', 'hospital', 'doctor', 'health', 'vaccine', 'vaccination', 'parcha', 'dawai']),
    'money': ('Bank and tax', ['bank', 'statement', 'passbook', 'salary', 'payslip', 'itr', 'tax', 'loan', 'insurance', 'policy', 'cheque', 'form16', 'lic']),
    'work': ('Study and work', ['resume', 'cv', 'marksheet', 'certificate', 'degree', 'result', 'admit', 'syllabus', 'notes', 'assignment', 'offer', 'letter', 'project', 'exam', 'contract', 'agreement']),
    'other': ('Other', []),
  };

  /// Whole words only: "panchayat.pdf" isn't a PAN card.
  static String? guess(String name) {
    final words = name.replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}').toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toList();
    final all = {...words, for (final w in words) w.replaceAll(RegExp(r'\d+$'), '')};
    // The first word of the name that says something decides: "Hotel bill.pdf" has two.
    String? best;
    for (final e in folders.entries) {
      if (e.value.$2.any(all.contains)) {
        if (e.key == 'bills') return 'bills'; // whatever it is for, a bill is a bill
        best ??= e.key;
      }
    }
    return best;
  }

  /// The folder of a saved file. Null: Lyra can't tell.
  static String? folderOf(Message m) {
    final chosen = m.media?['fd'];
    if (chosen is String && folders.containsKey(chosen)) return chosen;
    return guess(m.kind == MsgKind.doc ? '${m.media?['name'] ?? ''} ${m.text}' : m.text);
  }

  /// Files, and photos that were named or put in a folder.
  static bool isDocument(Message m) => !m.deleted && !m.leaving && (m.kind == MsgKind.doc || (m.kind == MsgKind.image && m.media?['stk'] != true && m.media?['gif'] != true && folderOf(m) != null));

  static void setFolder(Message m, String id) {
    (m.media ??= <String, dynamic>{})['fd'] = id;
    AppState.instance.changed();
  }

  // ------------------------------------------------------------------ Baatu
  static bool isTask(Message m) => !m.deleted && !m.leaving && m.media?['tk'] == 1;
  static bool isDone(Message m) => m.media?['dn'] == 1;
  static Map? reminderOf(Message m) => m.deleted || m.leaving ? null : m.media?['as'] as Map?;
  static DateTime? timeOf(Message m) {
    final at = reminderOf(m)?['at'];
    return at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null;
  }

  static String titleOf(Message m) => (reminderOf(m)?['t'] ?? m.media?['tt'] ?? m.text) as String;

  /// The tab that is open: what is written under Tasks is a task.
  static String tab = 'all';

  /// Something was just written in Saved Messages.
  static void onNote(Chat chat, Message m) {
    if (tab == 'important') m.starred = true;
    if (m.kind != MsgKind.text || m.media?['fw'] == true || m.text.startsWith('↪ ')) return;
    final p = parse(m.text, DateTime.now(), force: tab == 'reminders');
    if (p != null) {
      final md = m.media ??= <String, dynamic>{};
      md['as'] = {'t': p.title, if (p.at != null) 'at': p.at!.millisecondsSinceEpoch, if (p.repeats) 'rep': true};
      AppState.instance.changed();
      if (p.at != null) unawaited(_ring(chat, m, p.at!));
      if (tab == 'tasks') setTask(m, true, title: p.title);
      return;
    }
    final t = tab == 'tasks' ? m.text.trim() : taskIn(m.text);
    if (t != null && t.isNotEmpty) setTask(m, true, title: t);
  }

  static void setTask(Message m, bool on, {String? title}) {
    final md = m.media ??= <String, dynamic>{};
    if (on) {
      md['tk'] = 1;
      if (title != null) md['tt'] = title;
    } else {
      md.removeWhere((k, _) => k == 'tk' || k == 'tt' || k == 'dn');
    }
    AppState.instance.changed();
    unawaited(planNudge());
  }

  static void setDone(Message m, bool done) {
    final md = m.media ??= <String, dynamic>{};
    done ? md['dn'] = 1 : md.remove('dn');
    AppState.instance.changed();
    unawaited(planNudge());
  }

  /// New time. False: no internet, so nothing would ring; it is tried again later.
  static Future<bool> setTime(Chat chat, Message m, DateTime at) {
    (m.media ??= <String, dynamic>{})['as'] = {'t': titleOf(m), 'at': at.millisecondsSinceEpoch};
    AppState.instance.changed();
    return _ring(chat, m, at);
  }

  static Future<void> removeReminder(Message m) => Messenger.instance.clearReminder(m);

  static Future<bool> _ring(Chat chat, Message m, DateTime at) async {
    try {
      await Messenger.instance.setReminder(chat, m, at);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Will it ring? False while the time couldn't be given to the server.
  static bool willRing(Message m) => Messenger.instance.reminders[m.id] == reminderOf(m)?['at'];

  static Chat? get _notes {
    for (final c in AppState.instance.chats) {
      if (c.isNotes) return c;
    }
    return null;
  }

  /// Online again: what couldn't be set then is set now.
  static Future<void> catchUp() async {
    final c = _notes;
    if (c == null) return;
    for (final m in c.messages.toList()) {
      final at = timeOf(m);
      if (at != null && at.isAfter(DateTime.now()) && !willRing(m)) {
        if (!await _ring(c, m, at)) return;
        AppState.instance.changed();
      }
    }
    await planNudge();
  }

  static List<Message> get openTasks => [for (final m in _notes?.messages ?? const <Message>[]) if (isTask(m) && !isDone(m)) m];

  static String nudgeTitle(int n) => n == 1 ? '1 task pending' : '$n tasks pending';

  /// "2 tasks pending" at 7 in the evening, once, while there is something to do.
  static Future<void> planNudge() async {
    try {
      final p = await SharedPreferences.getInstance();
      final key = 'nudge_${Messenger.instance.myId}';
      final had = p.getInt(key) ?? 0;
      final now = DateTime.now();
      if (openTasks.isEmpty || p.getBool('nudge_off') == true) {
        if (had == 0) return;
        await Api.instance.request('DELETE', '/v1/reminders/baatu-tasks');
        await p.remove(key);
        return;
      }
      var at = DateTime(now.year, now.month, now.day, 19);
      if (!at.isAfter(now)) at = DateTime(now.year, now.month, now.day + 1, 19);
      if (had == at.millisecondsSinceEpoch) return;
      await Api.instance.request('POST', '/v1/reminders', {'id': 'baatu-tasks', 'at': at.millisecondsSinceEpoch, 'chat': 'notes', 'msgId': 'baatu-tasks'});
      await p.setInt(key, at.millisecondsSinceEpoch);
    } catch (_) {} // the next time
  }

  // ------------------------------------------------------------------ understanding what was written
  static final _task = RegExp(r'^\s*(?:to[ -]?do|task|kaam)\s*[:\-]\s*(.+)$', caseSensitive: false, dotAll: true);
  static String? taskIn(String text) => _task.firstMatch(text)?.group(1)?.trim();

  static const _hindi = {
    'याद दिलाना': 'yaad dilana', 'याद दिला देना': 'yaad dilana', 'याद दिलाओ': 'yaad dilana', 'याद दिला दो': 'yaad dilana', 'याद दिला': 'yaad dila', 'याद': 'yaad',
    'परसों': 'parso', 'कल': 'kal', 'आज': 'aaj', 'सुबह': 'subah', 'दोपहर': 'dopahar', 'शाम': 'shaam', 'रात': 'raat', 'बजे': 'baje', 'मिनट': 'minute', 'घंटे': 'ghante', 'घंटा': 'ghanta', 'बाद': 'baad',
  };

  static final _ask = [
    RegExp(r'\b(?:please\s+|pls\s+)?remind\s+(?:me|us)\b(?:\s+(?:to|about|that|of|for)\b)?', caseSensitive: false),
    RegExp(r'^\s*(?:set\s+(?:a\s+)?)?reminder\b\s*(?:(?:to|for|about)\b|:|-)?', caseSensitive: false),
    RegExp(r'\b(?:mujhe\s+|muje\s+|mujhko\s+)?(?:ye\s+|yeh\s+|ki\s+)?(?:yaad|yad)\s+(?:dila|dilaa|dilw?a)(?:na|o|do|dena)?\b(?:\s+(?:dena|do|dijiye|ki))?', caseSensitive: false),
    RegExp(r'\b(?:mujhe\s+)?(?:yaad|yad)\s+(?:karwana|karana|karwa\s+dena|kara\s+dena)\b', caseSensitive: false),
  ];

  static const _days = {'monday': 1, 'mon': 1, 'somvar': 1, 'somwar': 1, 'tuesday': 2, 'tue': 2, 'mangalvar': 2, 'mangalwar': 2, 'wednesday': 3, 'wed': 3, 'budhvar': 3, 'budhwar': 3, 'thursday': 4, 'thu': 4, 'guruvar': 4, 'guruwar': 4, 'friday': 5, 'fri': 5, 'shukravar': 5, 'shukrawar': 5, 'saturday': 6, 'shanivar': 6, 'shaniwar': 6, 'sunday': 7, 'ravivar': 7, 'raviwar': 7, 'itvar': 7, 'itwar': 7};
  static const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

  /// "Remind me to pay the rent tomorrow at 10", "kal subah 9 baje rent dena yaad dilana".
  /// Null: not a reminder. No time in it: [at] is null, and Baatu asks.
  static ({String title, DateTime? at, bool repeats})? parse(String text, DateTime now, {bool force = false}) {
    var s = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (s.length > 400) return null;
    s = s.replaceAllMapped(RegExp('[०-९]'), (m) => '${m[0]!.codeUnitAt(0) - 0x966}');
    _hindi.forEach((h, l) => s = s.replaceAllMapped(RegExp('(^|[\\s,.:])$h(?=\$|[\\s,.:।])'), (m) => '${m[1]}$l'));
    var asked = force;
    for (final r in _ask) {
      if (r.hasMatch(s)) {
        s = s.replaceFirst(r, ' ');
        asked = true;
        break;
      }
    }
    if (!asked) return null;

    /// Takes the first match out of the sentence.
    RegExpMatch? take(String p) {
      final r = RegExp(p, caseSensitive: false), m = r.firstMatch(s);
      if (m != null) s = s.replaceRange(m.start, m.end, ' ');
      return m;
    }

    final repeats = take(r'\b(?:every\s*day|daily|every\s+(?:morning|evening|night|week|month)|roz(?:ana)?|har\s+(?:din|roz|hafte|mahine))\b') != null;
    DateTime? at;
    // In 10 minutes, 2 ghante baad.
    final n = r'(\d{1,3}|an?|one|ek|half\s+an|aadhe)';
    final u = r'(minutes?|mins?|hours?|hrs?|ghant[ea]|days?|din|weeks?|hafte)';
    final rel = take('\\b(?:in|after)\\s+$n\\s*$u\\b') ?? take('\\b$n\\s*$u\\s+(?:baad|bad|mein|me|later)\\b(?:\\s+mein\\b)?');
    if (rel != null) {
      final a = rel[1]!.toLowerCase(), b = rel[2]!.toLowerCase();
      final half = a.startsWith('half') || a == 'aadhe';
      final k = int.tryParse(a) ?? 1;
      final one = b.startsWith('min') ? 1 : b.startsWith('h') && b != 'hafte' || b.startsWith('ghant') ? 60 : b.startsWith('w') || b == 'hafte' ? 10080 : 1440;
      at = now.add(Duration(minutes: half ? one ~/ 2 : one * k));
      if (one < 1440) return (title: _clean(s), at: at, repeats: repeats);
    }
    // The day.
    DateTime? day = at == null ? null : DateTime(at.year, at.month, at.day);
    DateTime plus(int d) => DateTime(now.year, now.month, now.day + d);
    if (day == null) {
      if (take(r'\b(?:day after tomorrow|parso|parson)\b') != null) {
        day = plus(2);
      } else if (take(r'\b(?:tomorrow|tomm?or?row|tmrw|tmr|kal)\b') != null) {
        day = plus(1);
      } else if (take(r'\b(?:today|aaj)\b') != null) {
        day = plus(0);
      } else {
        final mon = '(${_months.join('|')})[a-z]*';
        final a = take('\\b(?:on\\s+)?(\\d{1,2})(?:st|nd|rd|th)?\\s+$mon\\b(?:\\s+ko\\b)?'), b = a == null ? take('\\b(?:on\\s+)?$mon\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b(?!\\s*(?:am|pm|baje|:))') : null;
        final w = a == null && b == null ? take('\\b(?:on\\s+|next\\s+|this\\s+)*(${_days.keys.join('|')})\\b(?:\\s+ko\\b)?') : null;
        final num = a == null && b == null && w == null ? take(r'\bon\s+(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)\b|\b(\d{1,2})\s+(?:tareekh|tarikh)\b(?:\s+ko\b)?') : null;
        DateTime? date(int d, int m) {
          for (var y = now.year; y <= now.year + 1; y++) {
            final x = DateTime(y, m, d);
            if (x.day == d && !x.isBefore(plus(0))) return x;
          }
          return null;
        }

        if (a != null) day = date(int.parse(a[1]!), _months.indexOf(a[2]!.toLowerCase()) + 1);
        if (b != null) day = date(int.parse(b[2]!), _months.indexOf(b[1]!.toLowerCase()) + 1);
        if (w != null) {
          final d = (_days[w[1]!.toLowerCase()]! - now.weekday + 7) % 7;
          day = plus(d == 0 ? 7 : d);
        }
        if (num != null) {
          final d = int.parse(num[1] ?? num[2]!);
          for (var k = 0; k < 3 && day == null && d >= 1 && d <= 31; k++) {
            final x = DateTime(now.year, now.month + k, d);
            if (x.day == d && !x.isBefore(plus(0))) day = x;
          }
        }
      }
    }
    // The hour.
    const part = r'(subah|savere|morning|dopahar|dopaher|afternoon|sha+m|evening|raat|rat|night|tonight)';
    int? h, min;
    String? p;
    var said = false; // am or pm was clear
    if (take(r'\b(?:at\s+)?(?:noon|midday)\b') != null) {
      (h, min, said) = (12, 0, true);
    } else if (take(r'\bat\s+midnight\b') != null) {
      (h, min, said) = (0, 0, true);
      if (day != null) day = DateTime(day.year, day.month, day.day + 1);
    } else {
      final pm = take('\\b(?:in\\s+the\\s+|this\\s+|at\\s+)?$part\\b(?:\\s+(?:ko|mein|me)\\b)?');
      p = pm?[1]?.toLowerCase();
      if (p == 'tonight') day ??= plus(0);
      final t = take(r'(?:\b(?:at|by|@)\s*|\b)(\d{1,2})(?:[:.](\d{2}))?\s*(a\.?m\b\.?|p\.?m\b\.?|baje\b|bje\b|o.?clock\b)(?:\s+(?:tak|ko)\b)?') ??
          take(r'(?:\b(?:at|by)\s+|@\s*)(\d{1,2})(?:[:.](\d{2}))?\b()') ??
          take(r'\b(\d{1,2}):(\d{2})\b()') ??
          (p != null ? take(r'\b(\d{1,2})\s*()()$') : null);
      final x = t == null ? null : int.tryParse(t[1]!), y = t == null ? null : int.tryParse(t[2] ?? '') ?? 0;
      if (x != null && x <= 23 && y! <= 59) {
        final ap = t![3]!.toLowerCase();
        h = x;
        min = y;
        if (ap.startsWith('a') || ap.startsWith('p')) {
          said = true;
          h = x % 12 + (ap.startsWith('p') ? 12 : 0);
        } else if (x > 12 || x == 0) {
          said = true;
        } else if (p != null) {
          said = true;
          final morning = p == 'subah' || p == 'savere' || p == 'morning';
          final night = p == 'raat' || p == 'rat' || p == 'night' || p == 'tonight';
          // "Raat 12 baje" and "raat 2 baje" are after midnight.
          h = morning ? x % 12 : night && (x == 12 || x < 5) ? x % 12 : x % 12 + 12;
          if (night && (x == 12 || x < 5)) day = day == null ? null : DateTime(day.year, day.month, day.day + 1);
        }
      } else if (p != null) {
        said = true;
        (h, min) = switch (p) {
          'subah' || 'savere' || 'morning' => (9, 0),
          'dopahar' || 'dopaher' || 'afternoon' => (13, 0),
          'raat' || 'rat' || 'night' || 'tonight' => (21, 0),
          _ => (18, 0),
        };
      }
    }
    if (h != null) {
      final d = day ?? plus(0);
      var x = DateTime(d.year, d.month, d.day, h, min!);
      if (!said) {
        // Only "10": the next one if it is today, otherwise the usual one (7 to 11 in the morning, 12 to 6 later).
        final am = DateTime(d.year, d.month, d.day, h % 12, min), pm = DateTime(d.year, d.month, d.day, h % 12 + 12, min);
        final today = d == plus(0);
        x = today ? (am.isAfter(now) ? am : pm) : (h >= 7 && h <= 11 ? am : pm);
        if (today && !x.isAfter(now)) x = day == null ? DateTime(d.year, d.month, d.day + 1, h % 12 + (h >= 7 && h <= 11 ? 0 : 12), min) : x;
      }
      if (!x.isAfter(now) && day == null) x = DateTime(x.year, x.month, x.day + 1, x.hour, x.minute);
      at = x;
    } else if (day != null) {
      at = at ?? DateTime(day.year, day.month, day.day, 9);
    }
    // Already over ("today at 8" said at 9), or too far: better to ask than to ring at the wrong time.
    if (at != null && (!at.isAfter(now) || at.difference(now).inDays > 364)) at = null;
    return (title: _clean(s), at: at, repeats: repeats);
  }

  static String _clean(String s) {
    var t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    t = t.replaceAll(RegExp(r'^(?:[,.:;\-।]|(?:to|that|about|ki|ko|for|at|on|please|pls|and|mujhe|muje|mujhko)\b)+\s*', caseSensitive: false), '').replaceAll(RegExp(r'\s*(?:[,.:;\-।]|\b(?:ko|ki|at|on|by|please|pls)\b)+$', caseSensitive: false), '').trim();
    if (t.isEmpty) return 'Reminder';
    return t[0].toUpperCase() + t.substring(1);
  }
}
