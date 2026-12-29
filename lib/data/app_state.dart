import 'assistant.dart';
import '../widgets/dust.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../theme/palettes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'messenger.dart';
import 'web_link.dart';
import 'status_service.dart';
import 'models.dart';

enum Wallpaper { mittiDots, desi, baatcheet, mausam, raat, plain, custom }

extension WallpaperInfo on Wallpaper {
  String get label => switch (this) {
        Wallpaper.mittiDots => 'Dots',
        Wallpaper.desi => 'Desi',
        Wallpaper.baatcheet => 'Baatcheet',
        Wallpaper.mausam => 'Mausam',
        Wallpaper.raat => 'Raat',
        Wallpaper.plain => 'Plain',
        Wallpaper.custom => 'My photo',
      };

  String? get asset => switch (this) {
        Wallpaper.desi => 'assets/wallpapers/desi.jpg',
        Wallpaper.baatcheet => 'assets/wallpapers/baatcheet.jpg',
        Wallpaper.mausam => 'assets/wallpapers/mausam.jpg',
        Wallpaper.raat => 'assets/wallpapers/raat.jpg',
        _ => null,
      };
}

/// Simple in-memory app state for the UI demo build (Milestone 1).
/// No backend yet: messages live only on this phone and are lost on restart.
class AppState extends ChangeNotifier {
  AppState._() {
    _seed();
  }
  static final AppState instance = AppState._();

  ThemeMode themeMode = ThemeMode.light;
  /// Index into [palettes] (0 = Mitti).
  int palette = 0;
  /// My chat lists (filters on the chat list), in order.
  List<String> chatLists = [];
  Wallpaper wallpaper = Wallpaper.plain;
  /// Gallery photo used by [Wallpaper.custom].
  String? customWallpaper;
  bool reduceMotion = false;
  bool readReceipts = true;
  bool appLock = false;

  String name = '';
  String about = 'Let\'s talk!';
  String username = '';
  String phone = '';
  bool onboarded = false;
  /// Last number that logged in on this phone (kept after logout, for passkey login).
  String lastPhone = '';
  bool hasPasskey = false;

  // Status privacy (who can see my status).
  int statusAudience = 0; // 0 my contacts, 1 except…, 2 only share with…, 3 close friends
  Set<String> statusExcept = {};
  Set<String> statusOnly = {};
  Set<String> closeFriends = {};
  bool statusAllowSharing = true;

  // Privacy (enforced by the server). Rule: m 0 everyone, 1 my contacts,
  // 2 my contacts except x, 3 nobody.
  PrivacyRule lastSeenRule = PrivacyRule(0);
  int onlineRule = 0; // 0 everyone, 1 same as last seen
  /// People can find me by my username.
  bool findable = true;
  PrivacyRule photoRule = PrivacyRule(0);
  PrivacyRule aboutRule = PrivacyRule(0);
  /// Disappearing messages for new chats, in seconds (0 = off).
  int defaultTimer = 0;
  /// My profile photo on this phone.
  String? myPhoto;
  /// The wide picture behind it.
  String? myCover;
  /// Archived chats stay archived when new messages arrive.
  bool keepArchived = true;
  /// Seconds in which a sent message can be taken back before it goes out (0 = off).
  int undoSeconds = 0;
  /// Little scenes for "Good night" and the like.
  bool livingMessages = true;
  /// Emoji sent on their own move.
  bool movingEmoji = true;
  /// Notification style of every chat that has none of its own.
  NotifStyle? notifAll;
  // Notifications
  bool notifMessages = true;
  bool notifGroups = true;
  bool notifPreview = true;
  /// New messages also float over other apps (needs Android's permission).
  bool bubbles = true;
  // Security
  bool securityNotices = true;
  // Storage and data: auto-download per kind: 0 never, 1 Wi-Fi only, 2 Wi-Fi + mobile data
  int autoPhotos = 2, autoAudio = 2, autoVideos = 1, autoDocs = 0;
  bool hdPhotos = false;
  /// People whose statuses I've hidden (user ids).
  Set<String> hiddenStatus = {};

  // Quick replies: type "/" in a chat. Each {'k': shortcut, 't': text}.
  List<Map<String, String>> quickReplies = [];
  // Screenshot block (view-once is always blocked).
  bool shotBlockLocked = true;
  bool shotBlockAll = false;
  /// Privacy Shield when leaving the app: 0 off, 1 blur, 2 nothing in recent apps.
  int shield = 1;
  // Busy mode (auto-reply). Times are minutes after midnight.
  bool busyOn = false;
  String busyText = "I'm busy right now. I'll get back to you soon.";
  bool busySchedule = false;
  int busyFrom = 22 * 60, busyTo = 7 * 60;
  bool busyGroups = false;
  /// Last auto-reply per person (ms), so one person gets it at most every 3 hours.
  Map<String, int> busySent = {};
  // Birthdays. My date of birth 'YYYY-MM-DD' (asked once, required).
  String myDob = '';
  /// Who sees my birthday (day + month only): 0 everyone, 1 my contacts, 3 nobody.
  int birthdayShare = 1;
  bool birthdayReminders = true;
  /// Birthdays I added myself: user id (or chat id) -> 'MM-DD'.
  Map<String, String> manualBirthdays = {};
  /// From the server / phone contacts: user id -> 'MM-DD'.
  Map<String, String> knownBirthdays = {};
  /// Birthday cards I closed today ('YYYY-MM-DD:id').
  Set<String> birthdayCardsHidden = {};

  /// Is busy mode answering right now?
  bool get busyNow {
    if (!busyOn) return false;
    if (!busySchedule) return true;
    final n = DateTime.now();
    final m = n.hour * 60 + n.minute;
    return busyFrom <= busyTo ? (m >= busyFrom && m < busyTo) : (m >= busyFrom || m < busyTo);
  }

  /// 'MM-DD' birthday for a person (manual beats shared).
  String? birthdayOf(String id) => manualBirthdays[id] ?? knownBirthdays[id];

  Map<String, dynamic> _extrasJson() => {
        'qr': quickReplies,
        'sbl': shotBlockLocked,
        'sba': shotBlockAll,
        'shd': shield,
        'bo': busyOn,
        'bt': busyText,
        'bs': busySchedule,
        'bf': busyFrom,
        'bto': busyTo,
        'bg': busyGroups,
        'bsent': busySent,
        'dob': myDob,
        'shb': birthdayShare,
        'bdr': birthdayReminders,
        'mb': manualBirthdays,
        'kb': knownBirthdays,
        'bch': birthdayCardsHidden.toList(),
      };

  void _applyExtras(Map<String, dynamic> j) {
    quickReplies = [
      for (final x in (j['qr'] as List? ?? []))
        if (x is Map) {'k': '${x['k'] ?? ''}', 't': '${x['t'] ?? ''}'}
    ];
    shotBlockLocked = j['sbl'] != false;
    shotBlockAll = j['sba'] == true;
    shield = ((j['shd'] as int?) ?? 1).clamp(0, 2);
    busyOn = j['bo'] == true;
    busyText = (j['bt'] as String?) ?? busyText;
    busySchedule = j['bs'] == true;
    busyFrom = (j['bf'] as int?) ?? busyFrom;
    busyTo = (j['bto'] as int?) ?? busyTo;
    busyGroups = j['bg'] == true;
    busySent = {for (final e in ((j['bsent'] as Map?) ?? {}).entries) '${e.key}': (e.value as num).toInt()};
    myDob = (j['dob'] as String?) ?? '';
    birthdayShare = j['shb'] is int ? j['shb'] as int : 1;
    birthdayReminders = j['bdr'] != false;
    manualBirthdays = {for (final e in ((j['mb'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'};
    knownBirthdays = {for (final e in ((j['kb'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'};
    birthdayCardsHidden = {for (final x in (j['bch'] as List? ?? [])) '$x'};
  }

  Map<String, dynamic> privacyJson() => {
        'lastSeen': lastSeenRule.toJson(),
        'online': onlineRule,
        'photo': photoRule.toJson(),
        'about': aboutRule.toJson(),
        'find': findable ? 1 : 0,
      };

  void applyPrivacyJson(Map<String, dynamic> j) {
    lastSeenRule = PrivacyRule.fromJson(j['lastSeen']);
    onlineRule = j['online'] == 1 ? 1 : 0;
    photoRule = PrivacyRule.fromJson(j['photo']);
    aboutRule = PrivacyRule.fromJson(j['about']);
    findable = j['find'] != 0;
    _save();
    notifyListeners();
  }

  final List<Chat> chats = [];
  /// True once real (server) chats replaced the demo chats.
  bool realChats = false;

  void useRealChats(List<Chat> list) {
    chats
      ..clear()
      ..addAll(list);
    realChats = true;
    notifyListeners();
  }

  bool realStatuses = false;

  void useRealStatuses(List<StatusItem> others, List<StatusSlide> mine) {
    statuses
      ..clear()
      ..addAll(others);
    myStatuses
      ..clear()
      ..addAll(mine);
    realStatuses = true;
    notifyListeners();
  }

  /// Lets the messenger refresh the UI.
  void changed() => notifyListeners();
  final List<CallLog> calls = [];
  final List<StatusItem> statuses = [];
  final List<StatusSlide> myStatuses = [];

  final _rnd = Random();

  // ------------------------------------------------------------- persistence
  // Profile + settings survive app restarts, so onboarding and the splash
  // animation only run once. Chats are still demo data (no backend yet).
  SharedPreferences? _prefs;

  Future<void> load() async {
    // The demo content is only for builds without a server (and widget tests,
    // which don't call load). A real app starts empty, then shows saved chats.
    if (kHasBackend) {
      chats.clear();
      calls.clear();
      statuses.clear();
      myStatuses.clear();
    }
    try {
      final p = _prefs = await SharedPreferences.getInstance();
      onboarded = p.getBool('onboarded') ?? false;
      name = p.getString('name') ?? '';
      username = p.getString('username') ?? '';
      about = p.getString('about') ?? about;
      phone = p.getString('phone') ?? '';
      lastPhone = p.getString('lastPhone') ?? '';
      hasPasskey = p.getBool('hasPasskey') ?? false;
      themeMode = ThemeMode.values[(p.getInt('theme') ?? ThemeMode.light.index).clamp(0, ThemeMode.values.length - 1)];
      wallpaper = Wallpaper.values[(p.getInt('wallpaper') ?? Wallpaper.plain.index).clamp(0, Wallpaper.values.length - 1)];
      palette = p.getInt('palette') ?? 0;
      customWallpaper = p.getString('customWallpaper');
      if (p.getInt('look') != 3) {
        // Cream and terracotta arrive once, for everyone. Your own wallpaper photo stays.
        themeMode = ThemeMode.light;
        palette = 0;
        if (wallpaper != Wallpaper.custom) wallpaper = Wallpaper.plain;
        await p.setInt('look', 3);
        await p.setInt('theme', themeMode.index);
        await p.setInt('palette', palette);
        await p.setInt('wallpaper', wallpaper.index);
      }
      chatLists = p.getStringList('chatLists') ?? [];
      brandColor = paletteAt(palette).dark;
      reduceMotion = p.getBool('reduceMotion') ?? false;
      readReceipts = p.getBool('readReceipts') ?? true;
      appLock = p.getBool('appLock') ?? false;
      statusAudience = (p.getInt('statusAudience') ?? 0).clamp(0, 3);
      statusExcept = (p.getStringList('statusExcept') ?? []).toSet();
      statusOnly = (p.getStringList('statusOnly') ?? []).toSet();
      closeFriends = (p.getStringList('closeFriends') ?? []).toSet();
      statusAllowSharing = p.getBool('statusAllowSharing') ?? true;
      try {
        final pj = p.getString('privacy');
        if (pj != null) {
          final j = jsonDecode(pj) as Map<String, dynamic>;
          lastSeenRule = PrivacyRule.fromJson(j['lastSeen']);
          onlineRule = j['online'] == 1 ? 1 : 0;
          photoRule = PrivacyRule.fromJson(j['photo']);
          aboutRule = PrivacyRule.fromJson(j['about']);
          findable = j['find'] != 0;
        }
      } catch (_) {}
      defaultTimer = p.getInt('defaultTimer') ?? 0;
      myPhoto = p.getString('myPhoto');
      myCover = p.getString('myCover');
      hiddenStatus = (p.getStringList('hiddenStatus') ?? []).toSet();
      keepArchived = p.getBool('keepArchived') ?? true;
      undoSeconds = p.getInt('undoSeconds') ?? 0;
      livingMessages = p.getBool('livingMessages') ?? true;
      movingEmoji = p.getBool('movingEmoji') ?? true;
      notifAll = NotifStyle.decode(p.getString('notif_style_all'));
      notifMessages = p.getBool('n_msgs') ?? true;
      notifGroups = p.getBool('n_groups') ?? true;
      notifPreview = p.getBool('n_preview') ?? true;
      bubbles = p.getBool('bubbles') ?? true;
      securityNotices = p.getBool('securityNotices') ?? true;
      autoPhotos = p.getInt('autoPhotos') ?? 2;
      autoAudio = p.getInt('autoAudio') ?? 2;
      autoVideos = p.getInt('autoVideos') ?? 1;
      autoDocs = p.getInt('autoDocs') ?? 0;
      hdPhotos = p.getBool('hdPhotos') ?? false;
      try {
        final xj = p.getString('extras');
        _applyExtras(xj == null ? <String, dynamic>{} : jsonDecode(xj) as Map<String, dynamic>);
      } catch (_) {}
    } catch (_) {
      // Storage unavailable (e.g. tests): fall back to defaults.
    }
  }

  void _save() {
    final p = _prefs;
    if (p == null) return;
    p.setBool('onboarded', onboarded);
    p.setString('name', name);
    p.setString('username', username);
    p.setString('about', about);
    p.setString('phone', phone);
    if (phone.isNotEmpty) lastPhone = phone;
    p.setString('lastPhone', lastPhone);
    p.setBool('hasPasskey', hasPasskey);
    p.setInt('theme', themeMode.index);
    p.setInt('palette', palette);
    p.setStringList('chatLists', chatLists);
    p.setInt('wallpaper', wallpaper.index);
    if (customWallpaper != null) p.setString('customWallpaper', customWallpaper!);
    p.setBool('reduceMotion', reduceMotion);
    p.setBool('readReceipts', readReceipts);
    p.setBool('appLock', appLock);
    p.setInt('statusAudience', statusAudience);
    p.setStringList('statusExcept', statusExcept.toList());
    p.setStringList('statusOnly', statusOnly.toList());
    p.setStringList('closeFriends', closeFriends.toList());
    p.setBool('statusAllowSharing', statusAllowSharing);
    p.setString('privacy', jsonEncode(privacyJson()));
    p.setInt('defaultTimer', defaultTimer);
    p.setStringList('hiddenStatus', hiddenStatus.toList());
    p.setBool('keepArchived', keepArchived);
    p.setInt('undoSeconds', undoSeconds);
    p.setBool('livingMessages', livingMessages);
    p.setBool('movingEmoji', movingEmoji);
    notifAll == null ? p.remove('notif_style_all') : p.setString('notif_style_all', jsonEncode(notifAll!.toJson()));
    p.setBool('n_msgs', notifMessages);
    p.setBool('n_groups', notifGroups);
    p.setBool('n_preview', notifPreview);
    p.setBool('bubbles', bubbles);
    p.setBool('securityNotices', securityNotices);
    p.setInt('autoPhotos', autoPhotos);
    p.setInt('autoAudio', autoAudio);
    p.setInt('autoVideos', autoVideos);
    p.setInt('autoDocs', autoDocs);
    p.setBool('hdPhotos', hdPhotos);
    p.setString('extras', jsonEncode(_extrasJson()));
    if (myPhoto == null) {
      p.remove('myPhoto');
    } else {
      p.setString('myPhoto', myPhoto!);
    }
    if (myCover == null) {
      p.remove('myCover');
    } else {
      p.setString('myCover', myCover!);
    }
  }

  /// Demo helper: forget the profile and show onboarding again.
  Future<void> resetDemo() async {
    await Messenger.instance.stop();
    final keepPhone = lastPhone.isNotEmpty ? lastPhone : phone;
    final keepPasskey = hasPasskey;
    final tourDone = _prefs?.getBool('tour_done') ?? false;
    await _prefs?.clear();
    customWallpaper = null;
    myCover = null;
    await _prefs?.setBool('tour_done', tourDone);
    lastPhone = keepPhone;
    hasPasskey = keepPasskey;
    await _prefs?.setString('lastPhone', lastPhone);
    await _prefs?.setBool('hasPasskey', hasPasskey);
    onboarded = false;
    name = '';
    username = '';
    phone = '';
    notifyListeners();
  }

  void setPasskey(bool v) {
    hasPasskey = v;
    _save();
    notifyListeners();
  }

  /// Creates or renames a list and sets which chats are in it.
  void saveList(String? oldName, String name, Set<String> chatIds) {
    name = name.trim();
    if (name.isEmpty) return;
    if (oldName != null && oldName != name) {
      final i = chatLists.indexOf(oldName);
      if (i >= 0) chatLists[i] = name;
    } else if (!chatLists.contains(name)) {
      chatLists.add(name);
    }
    for (final c in chats) {
      c.lists.remove(oldName ?? name);
      if (chatIds.contains(c.id)) c.lists.add(name);
    }
    _save();
    notifyListeners();
  }

  void deleteList(String name) {
    chatLists.remove(name);
    for (final c in chats) {
      c.lists.remove(name);
    }
    _save();
    notifyListeners();
  }

  void setPalette(int i) {
    palette = i;
    brandColor = paletteAt(i).dark;
    _save();
    notifyListeners();
  }

  void setTheme(ThemeMode m) {
    themeMode = m;
    _save();
    notifyListeners();
  }

  void setWallpaper(Wallpaper w) {
    wallpaper = w;
    _save();
    notifyListeners();
  }

  void toggle(void Function() f) {
    f();
    _save();
    notifyListeners();
  }

  void finishOnboarding({required String name, required String username, required String about}) {
    this.name = name.trim().isEmpty ? 'You' : name.trim();
    this.username = username.trim();
    this.about = about.trim().isEmpty ? 'Let\'s talk!' : about.trim();
    onboarded = true;
    _save();
    notifyListeners();
  }

  /// Chat currently on screen, so incoming messages there don't count as unread.
  String? activeChatId;

  void openChat(Chat c) {
    c.unread = c.branchUnread;
    notifyListeners();
  }

  void _receive(Chat chat, String text) {
    chat.typing = false;
    chat.messages.add(Message(
      id: '${DateTime.now().microsecondsSinceEpoch}r',
      text: text,
      fromMe: false,
      time: DateTime.now(),
    ));
    if (activeChatId != chat.id) chat.unread++;
    notifyListeners();
  }

  bool _demoStarted = false;

  /// Demo only: a contact starts typing a few seconds after the app opens,
  /// so the "typing…" state can be seen from the chat list too.
  void startDemoActivity() {
    if (_demoStarted || realChats || chats.isEmpty) return;
    _demoStarted = true;
    final riya = chats.firstWhere((c) => c.id == 'riya', orElse: () => chats.first);
    Timer(const Duration(seconds: 5), () {
      riya.typing = true;
      notifyListeners();
    });
    Timer(const Duration(seconds: 9), () => _receive(riya, 'Aur haan, cake bhi le aana 🎂'));
  }

  /// Sends a message locally and simulates delivery/read and a reply,
  /// so the UI flow can be felt before the real backend exists.
  void send(Chat chat, String text, {Map<String, dynamic>? lp, String? topic}) {
    if (chat.isReal) {
      Messenger.instance.send(chat, text, lp: lp, topic: topic);
      return;
    }
    final m = Message(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      text: text,
      fromMe: true,
      time: DateTime.now(),
      status: MsgStatus.sending,
    );
    chat.messages.add(m);
    notifyListeners();
    Timer(const Duration(milliseconds: 400), () {
      m.status = MsgStatus.sent;
      notifyListeners();
    });
    Timer(const Duration(milliseconds: 900), () {
      m.status = MsgStatus.delivered;
      notifyListeners();
    });
    if (chat.isGroup) return;
    Timer(const Duration(milliseconds: 1600), () {
      m.status = MsgStatus.read;
      chat.typing = true;
      notifyListeners();
    });
    Timer(const Duration(milliseconds: 3600), () {
      const replies = [
        'Haan bilkul 😊',
        'Theek hai, milte hain!',
        'Haha sahi hai',
        'Ek min, call karti hoon',
        'Done 👍',
        'Achha idea hai!',
      ];
      _receive(chat, replies[_rnd.nextInt(replies.length)]);
    });
  }

  void react(Message m, String emoji) {
    m.reaction = m.reaction == emoji ? null : emoji;
    notifyListeners();
    unawaited(Messenger.instance.sendReaction(m));
  }

  /// Removes a chat (and its messages) from this phone.
  void deleteChat(Chat c) {
    if (!Dust.burst('chat:${c.id}')) {
      chats.remove(c);
      notifyListeners();
      return;
    }
    c.leaving = true;
    notifyListeners();
    Timer(Dust.gone, () {
      chats.remove(c);
      notifyListeners();
    });
  }

  void deleteMessage(Chat c, Message m) => dissolve(c, [m]);

  /// Takes messages out of a chat; the ones on screen fall to dust.
  void dissolve(Chat c, List<Message> ms) {
    final seen = <Message>{for (final m in ms) if (!m.leaving && Dust.burst(m.id)) m};
    final now = {for (final m in ms) if (!seen.contains(m) && !m.leaving) m};
    // What is gone shouldn't ring.
    if (c.isNotes) {
      for (final m in ms) {
        if (Messenger.instance.reminders.containsKey(m.id)) unawaited(Messenger.instance.clearReminder(m));
      }
      if (ms.any((m) => m.media?['tk'] == 1)) Timer(Dust.gone, () => unawaited(Assistant.planNudge()));
    }
    c.messages.removeWhere(now.contains);
    for (final m in seen) {
      m.leaving = true;
    }
    notifyListeners();
    if (seen.isEmpty) return;
    Timer(Dust.gone, () {
      c.messages.removeWhere(seen.contains);
      notifyListeners();
    });
  }

  void addMyStatus(StatusSlide s) {
    myStatuses.add(s);
    notifyListeners();
    if (Messenger.instance.active) StatusService.instance.post(s);
  }

  void deleteMyStatus(StatusSlide s) {
    myStatuses.remove(s);
    notifyListeners();
    if (s.remoteId != null) StatusService.instance.delete(s);
  }

  /// [until] null = unmute.
  void muteChat(Chat c, DateTime? until) {
    c.mutedUntil = until;
    notifyListeners();
    if (c.isReal) Messenger.instance.syncMute(c);
  }

  void toggleStar(Message m) {
    m.starred = !m.starred;
    notifyListeners();
    WebLink.instance.starred(m);
  }

  void setStatusHidden(String userId, bool hidden) {
    hidden ? hiddenStatus.add(userId) : hiddenStatus.remove(userId);
    _save();
    notifyListeners();
  }

  // ---------------------------------------------------------------- seed data
  void _seed() {
    final now = DateTime.now();
    DateTime ago(int mins) => now.subtract(Duration(minutes: mins));

    chats.addAll([
      Chat(id: 'riya', name: 'Riya Sharma', initials: 'RS', colorIndex: 0, online: true, pinned: true, unread: 2, about: 'Chai > coffee', messages: [
        Message(id: 'r1', text: 'Hey! Kal ka plan final?', fromMe: false, time: ago(70)),
        Message(id: 'r2', text: 'Haan bilkul. 7 baje Cafe Mocha?', fromMe: true, time: ago(69)),
        Message(id: 'r3', text: 'Perfect\nMain table book kar deti hoon', fromMe: false, time: ago(66), reaction: '❤️'),
        Message(id: 'r4', text: '', fromMe: true, time: ago(64), kind: MsgKind.voice, voiceSeconds: 42),
        Message(id: 'r5', text: 'Done! Table for 2\nWindow wali seat mili 😄', fromMe: false, time: ago(3)),
        Message(id: 'r6', text: 'Kal 7 baje pakka? Table book ho gayi', fromMe: false, time: ago(2)),
      ]),
      Chat(id: 'ghar', name: 'Ghar Wale', initials: 'GW', colorIndex: 1, isGroup: true, pinned: true, unread: 5, about: 'Papa, Mummy, Riya, Aap', messages: [
        Message(id: 'g1', text: 'Papa: Sunday ko sab aa rahe ho?', fromMe: false, time: ago(30)),
        Message(id: 'g2', text: 'Haan Papa, 11 baje tak!', fromMe: true, time: ago(26)),
        Message(id: 'g3', text: 'Mummy: Lunch mein chole bhature 😋', fromMe: false, time: ago(25)),
      ]),
      Chat(id: 'aman', name: 'Aman Verma', initials: 'AV', colorIndex: 2, about: 'Busy hoon, baad mein call karta', messages: [
        Message(id: 'a1', text: 'Bhai Goa trip ka kya hua?', fromMe: true, time: ago(200)),
        Message(id: 'a2', text: '', fromMe: false, time: ago(195), kind: MsgKind.voice, voiceSeconds: 42),
      ]),
      Chat(id: 'office', name: 'Office — Finance', initials: 'OF', colorIndex: 3, isGroup: true, muted: true, about: 'Neha, Rohit, Aap', messages: [
        Message(id: 'o1', text: 'Neha: Invoice sheet update kar di hai', fromMe: false, time: ago(60 * 20)),
      ]),
      Chat(id: 'kabir', name: 'Kabir', initials: 'K', colorIndex: 4, about: 'Jo hoga dekha jayega', messages: [
        Message(id: 'k1', text: 'Kal milte hain?', fromMe: false, time: ago(60 * 22)),
        Message(id: 'k2', text: 'Haha theek hai bhai, kal milte', fromMe: true, time: ago(60 * 21)),
      ]),
      Chat(id: 'priya', name: 'Priya Nair', initials: 'PN', colorIndex: 5, about: 'Let\'s talk!', messages: [
        Message(id: 'p1', text: '📷 Photo', fromMe: false, time: ago(60 * 48)),
      ]),
      Chat(id: 'old', name: 'Loan Offers', initials: 'LO', colorIndex: 6, archived: true, messages: [
        Message(id: 'l1', text: 'Pre-approved loan ₹5,00,000!', fromMe: false, time: ago(60 * 72)),
      ]),
    ]);

    calls.addAll([
      CallLog('Riya Sharma', 'RS', 0, CallKind.incoming, true, 'Today, 9:20 · 12 min'),
      CallLog('Ghar Wale', 'GW', 1, CallKind.incoming, true, 'Today, 8:02 · Group'),
      CallLog('Aman Verma', 'AV', 2, CallKind.missed, false, 'Missed · Today, 7:41 (2)'),
      CallLog('Kabir', 'K', 4, CallKind.outgoing, false, 'Yesterday, 10:15 PM · 3 min'),
      CallLog('Office — Finance', 'OF', 3, CallKind.outgoing, true, 'Yesterday, 4:30 PM · 41 min'),
      CallLog('Priya Nair', 'PN', 5, CallKind.missed, false, 'Missed · Mon, 6:12 PM'),
    ]);

    statuses.addAll([
      StatusItem('Riya', 'RS', 0, '42 min ago', [StatusSlide.text('Aaj ki chai, purane dost ke saath ☕', 0xFFC8553D), StatusSlide.text('Cafe Mocha vibes', 0xFFB5651D)]),
      StatusItem('Ghar Wale', 'GW', 1, '1 hour ago', [StatusSlide.text('Sunday lunch 🍛', 0xFF2E3A59)]),
      StatusItem('Aman', 'AV', 2, '3 hours ago', [StatusSlide.text('Goa cancel 😭', 0xFF7A5BA6), StatusSlide.text('Next time pakka', 0xFF3E7C5A)]),
      StatusItem('Kabir', 'K', 4, 'Yesterday', [StatusSlide.text('Match day 🏏', 0xFF3E7C5A)]),
      StatusItem('Priya Nair', 'PN', 5, 'Today, 7:12 AM', [StatusSlide.text('Good morning ☀️', 0xFFB5651D)], seen: true),
    ]);
  }
}

String hhmm(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

String chatTime(DateTime t) {
  final now = DateTime.now();
  final diff = now.difference(t);
  if (diff.inHours < 24 && now.day == t.day) return hhmm(t);
  if (diff.inDays < 2) return 'Yesterday';
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return days[t.weekday - 1];
}


/// Who can see something: m 0 everyone, 1 my contacts, 2 my contacts except [x], 3 nobody.
class PrivacyRule {
  final int m;
  final Set<String> x;
  PrivacyRule(this.m, [Set<String>? x]) : x = x ?? {};
  Map<String, dynamic> toJson() => {'m': m, 'x': x.toList()};
  factory PrivacyRule.fromJson(dynamic j) {
    if (j is! Map) return PrivacyRule(0);
    final m = (j['m'] as num?)?.toInt() ?? 0;
    return PrivacyRule(m.clamp(0, 3), {for (final e in (j['x'] as List? ?? [])) e.toString()});
  }
  String label() => switch (m) {
        1 => 'My contacts',
        2 => x.isEmpty ? 'My contacts except…' : '${x.length} contact${x.length == 1 ? '' : 's'} excluded',
        3 => 'Nobody',
        _ => 'Everyone',
      };
}
