import 'sticker_packs.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show DartPluginRegistrant, PlatformDispatcher;

import 'package:baatly_bubble/baatly_bubble.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'accounts.dart';
import 'bubble_lines.dart';
import 'call_about.dart';
import 'models.dart';
import 'e2e.dart';
import '../theme/palettes.dart';
import '../widgets/common.dart' show avatarShades;

/// Runs when a push arrives while BAATLY is closed or in the background.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  DartPluginRegistrant.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  await Notifier.instance.showFromPush(message.data);
}

/// Reply / mark-as-read tapped on a notification while the app is closed.
@pragma('vm:entry-point')
Future<void> notificationActionBackground(NotificationResponse r) async {
  DartPluginRegistrant.ensureInitialized();
  await Notifier.instance.handleAction(r);
}

/// Shows message notifications with the real text (decrypted on this phone),
/// plus Reply and Mark as read buttons.
class Notifier {
  Notifier._();
  static final Notifier instance = Notifier._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _init = false;

  /// Set when the user taps a notification; HomeShell opens that chat.
  String? pendingChat;
  void Function(String chatId)? onOpenChat;

  static const _channel = AndroidNotificationChannel(
    'messages',
    'Messages',
    description: 'New messages',
    importance: Importance.high,
  );

  /// Makes the sound but doesn't pop up: the bubble already does.
  static const _quiet = AndroidNotificationChannel(
    'messages_bubble',
    'Messages with a bubble',
    description: 'New messages that also show a chat bubble',
    importance: Importance.defaultImportance,
  );

  /// Android's "Allow notifications?" popup; does nothing once allowed.
  Future<void> askPermission() async {
    try {
      await init();
      await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    } catch (_) {}
  }

  Future<void> init() async {
    if (_init) return;
    _init = true;
    await _plugin.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('ic_stat_baatly')),
      onDidReceiveNotificationResponse: handleAction,
      onDidReceiveBackgroundNotificationResponse: notificationActionBackground,
    );
    await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(_channel);
    unawaited(_oldChannels().then((_) {}, onError: (_) {}));
    unawaited(BaatlyBubble.listen(history: _bubbleHistory, reply: _bubbleReply, read: _bubbleRead, ticks: _bubbleTicks));
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final p = launch?.notificationResponse?.payload;
      if (launch?.didNotificationLaunchApp == true && p != null) {
        final j = jsonDecode(p) as Map;
        pendingChat = j['chat'] as String?;
        pendingCall = j['call'] as String?;
        if (launch?.notificationResponse?.actionId == 'answer_call' && pendingCall != null) {
          answerCall = pendingCall;
          _answered.add(pendingCall!);
        }
        if (j['cb'] != null && launch?.notificationResponse?.actionId == 'call_back') {
          pendingCallBack = (peer: j['chat'] as String, video: j['cb'] == 'v');
          pendingChat = null;
        }
      }
    } catch (_) {}
  }

  /// "Open" or "Call" tapped in a bubble.
  Future<void> _takeBubble() async {
    final o = await BaatlyBubble.takeOpen();
    if (o == null) return;
    final acct = o.chat.startsWith('acct:');
    if (o.call && !acct) {
      pendingCallBack = (peer: o.chat, video: false);
      onCallBack?.call(o.chat, false);
    } else {
      pendingChat = o.chat;
      onOpenChat?.call(o.chat);
    }
  }

  /// BAATLY came back to the front.
  Future<void> resumed() async {
    if (_init) await _takeBubble();
  }

  /// The channels styles had before (build 181 and older).
  Future<void> _oldChannels() async {
    final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    for (final c in await a?.getNotificationChannels() ?? const <AndroidNotificationChannel>[]) {
      if (RegExp(r'^messages(_bubble)?_s\dv\d$').hasMatch(c.id)) await a!.deleteNotificationChannel(c.id);
    }
  }

  static int _idFor(String chat) => chat.hashCode & 0x7fffffff;

  Future<Map<String, dynamic>> _localData(String uid) async {
    try {
      final f = File('${(await getApplicationDocumentsDirectory()).path}/chats_$uid.json');
      if (await f.exists()) return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {}
    return {};
  }

  static String _pretty(String e164) =>
      e164.startsWith('+91') && e164.length == 13 ? '+91 ${e164.substring(3, 8)} ${e164.substring(8)}' : e164;

  /// The sealed message. Long ones (a story's small copy is inside) don't fit in
  /// the push, so they are fetched.
  Future<String> _bodyOf(String? acct, Map<String, dynamic> data) async {
    final body = data['body'] as String? ?? '';
    final id = data['msgId'] as String? ?? '';
    if (body.isNotEmpty || id.isEmpty || id.startsWith('test-')) return body;
    try {
      final d = await _as(acct, 'GET', '/v1/inbox/$id').timeout(const Duration(seconds: 8));
      return (d['event'] as Map)['body'] as String? ?? '';
    } catch (_) {
      return '';
    }
  }

  static String _preview(Map<String, dynamic> plain, {bool mine = false}) {
    if (plain['vm'] == 1) return 'New message'; // vanish mode
    if (plain['rx'] is Map) return 'Reacted ${(plain['rx'] as Map)['e']} to a message';
    if ((plain['md'] as Map?)?['mention'] != null) return mine ? 'Mentioned them in your story' : 'Mentioned you in their story';
    final md = (plain['md'] as Map?)?.cast<String, dynamic>();
    final t = (plain['t'] as String? ?? '').trim();
    if (md?['np'] == 1 && !mine) return 'New message'; // sent without a preview
    if (md?['mr'] is List) return 'Replied to ${(md!['mr'] as List).length} messages';
    if (md?['sr'] is Map) return '${mine ? 'Replied to their story' : 'Replied to your story'}${t.isEmpty ? '' : ': $t'}';
    switch (md?['type']) {
      case 'image':
        if (md?['stk'] == true) return '🙂 Sticker';
        if (md?['gif'] == true) return 'GIF';
        return md?['once'] == true ? '① Photo' : md?['sp'] == true ? '📷 Spoiler' : '📷 ${t.isEmpty ? 'Photo' : t}';
      case 'voice':
        return md?['once'] == true ? '① Voice message' : '🎤 Voice message';
      case 'doc':
        return '📄 ${md?['name'] ?? 'Document'}';
      case 'video':
        return md?['sp'] == true ? '🎥 Spoiler' : '🎥 ${t.isEmpty ? 'Video' : t}';
      case 'poll':
        return '📊 ${md?['q'] ?? 'Poll'}';
      case 'location':
        return '📍 Location';
      case 'contact':
        return '👤 ${md?['name'] ?? 'Contact'}';
      case 'event':
        return '📅 ${md?['title'] ?? 'Event'}';
      case 'checklist':
        return '☑️ ${md?['title'] ?? 'Checklist'}';
      case 'ledger':
        return '₹ ${md?['title'] ?? 'Hisaab'}';
      case 'capsule':
        return '🔒 Capsule: ${md?['title'] ?? ''}';
      case 'screen':
        return '📱 Sharing their screen · tap to watch';
    }
    return t;
  }

  String? pendingCall;

  /// Call whose "Answer" button was tapped: pick it up without asking again.
  String? answerCall;
  void Function(String callId)? onOpenCall;

  /// "Answer" taps already passed on, so each one is handled once.
  final _answered = <String>{};

  /// Android sometimes brings the app up without passing the tap on. The tap is
  /// still in the launch details, so read it from there when the app opens.
  Future<void> recheckAnswer() async {
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final r = launch?.notificationResponse;
      if (launch?.didNotificationLaunchApp != true || r?.actionId != 'answer_call' || r?.payload == null) return;
      final call = (jsonDecode(r!.payload!) as Map)['call'] as String?;
      if (call == null || !_answered.add(call)) return;
      pendingCall = call;
      answerCall = call;
      onOpenCall?.call(call);
    } catch (_) {}
  }

  static const _callChannel = AndroidNotificationChannel(
    'calls_ring', // new id: Android never changes an existing channel's sound
    'Calls',
    description: 'Incoming calls',
    importance: Importance.max,
    sound: UriAndroidNotificationSound('content://settings/system/ringtone'),
    audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
  );

  /// Rings (looping) for an incoming call while the app is open.
  Future<void> ring(String callId, String name, bool video, {bool share = false, String? note, String? from}) =>
      _showCall({'callId': callId, 'title': name, 'video': video ? '1' : '0', if (share) 'share': '1', if (note != null) 'note': note, if (from != null) 'from': from}, knownName: true);

  /// Why they call, from the sealed note. Null: not said, not readable, or not to be shown outside BAATLY.
  Future<CallAbout?> _aboutOf(String? note, String? from) async {
    if (note == null || from == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (prefs.getBool('n_preview') == false) return null;
      await Api.instance.load();
      final uid = Api.instance.userId;
      if (uid == null) return null;
      final key = (((await _localData(uid))['peers'] as Map?)?[from] as Map?)?['key'] as String?;
      if (key == null) return null;
      await E2E.instance.load(uid);
      return CallAbout.fromJson((await E2E.instance.open(note, key))['ca']);
    } catch (_) {
      return null;
    }
  }

  /// The time I said I would call back has come.
  Future<void> showCallBack(String peer, String chat, String name, CallAbout? about, bool video, String msgId) async {
    await init();
    final what = [about?.reason ?? '', about?.howLong ?? ''].where((x) => x.isNotEmpty).join('. ');
    final text = what.isEmpty ? 'You said you would call back now' : what;
    await _plugin.show(
      _idFor('cb_$msgId'),
      'Time to call $name',
      text,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          styleInformation: BigTextStyleInformation(text),
          actions: const [
            AndroidNotificationAction('call_back', 'Call now', showsUserInterface: true),
            AndroidNotificationAction('cb_later', 'In 10 minutes', showsUserInterface: false),
          ],
        ),
      ),
      payload: jsonEncode({'chat': peer, 'from': peer, 'cb': video ? 'v' : 'a', 'nid': 'cb_$msgId', 'rc': chat, 'msg': msgId}),
    );
  }

  /// Missed call: shown once per call (same id replaces), with Call back / Message.
  Future<void> showMissedCall(String callId, String from, String fallbackName, bool video, {CallAbout? about, String? note}) async {
    about ??= await _aboutOf(note, from);
    final reason = about?.reason ?? '';
    await init();
    var name = fallbackName;
    try {
      await Api.instance.load();
      final uid = Api.instance.userId;
      if (uid != null) {
        final peers = ((await _localData(uid))['peers'] as Map?)?.cast<String, dynamic>() ?? {};
        final n = (peers[from] as Map?)?['name'] as String?;
        if (n != null && n.isNotEmpty) name = n;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final seen = prefs.getStringList('missed_shown') ?? <String>[];
      if (seen.contains(callId)) return;
      await prefs.setStringList('missed_shown', [...seen.take(50), callId]);
    } catch (_) {}
    await _plugin.show(
      _idFor('missed_$callId'),
      name.isEmpty ? 'BAATLY' : name,
      '${video ? 'Missed video call' : 'Missed voice call'}${reason.isEmpty ? '' : ': $reason'}',
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          actions: const [
            AndroidNotificationAction('call_back', 'Call back', showsUserInterface: true),
            AndroidNotificationAction('open_msg', 'Message', showsUserInterface: true),
          ],
        ),
      ),
      payload: jsonEncode({'chat': from, 'from': from, 'cb': video ? 'v' : 'a', 'nid': 'missed_$callId'}),
    );
  }

  /// "Remind me" on a message: rings at the chosen time.
  Future<void> showReminder(String chatId, String chatName, String line, String msgId, {String? title}) async {
    await init();
    await _plugin.show(
      _idFor('rem_$msgId'),
      title ?? '⏰ Reminder · $chatName',
      line,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          styleInformation: BigTextStyleInformation(line),
        ),
      ),
      payload: jsonEncode({'chat': chatId}),
    );
  }

  /// The automatic backup stopped, because it would have replaced more chats than this phone has.
  Future<void> showBackupWaits() async {
    await init();
    const text = 'Your Google Drive backup has more chats than this phone. Tap to choose which one to keep.';
    await _plugin.show(
      _idFor('backup'),
      'Automatic backup paused',
      text,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          styleInformation: const BigTextStyleInformation(text),
        ),
      ),
      payload: jsonEncode({'chat': 'backup'}),
    );
  }

  Future<void> showBirthday(String chatId, String name, String uid) async {
    await init();
    await _plugin.show(
      _idFor('bday_$uid'),
      "🎂 It's $name's birthday today",
      'Send them a wish',
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
        ),
      ),
      payload: jsonEncode({'chat': chatId, 'bday': uid}),
    );
  }

  /// "Call back" tapped on a missed-call notification.
  ({String peer, bool video})? pendingCallBack;
  void Function(String peer, bool video)? onCallBack;

  Future<void> stopRing() async {
    try {
      await _plugin.cancel(_idFor('call'));
    } catch (_) {}
  }

  /// My computer has the call: stop, and say so for a moment.
  Future<void> callTaken(bool answered) async {
    await init();
    await stopRing();
    if (!answered) return;
    await _plugin.show(
      _idFor('call_taken'),
      'Answered on your computer',
      null,
      const NotificationDetails(
        android: AndroidNotificationDetails('call_taken', 'Calls answered elsewhere',
            channelDescription: 'When you answer a call on your computer', importance: Importance.low, priority: Priority.low, silent: true, timeoutAfter: 8000),
      ),
    );
  }

  Future<void> _showCall(Map<String, dynamic> data, {bool knownName = false}) async {
    await init();
    await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(_callChannel);
    var name = data['title'] as String? ?? 'BAATLY';
    try {
      await Api.instance.load();
      final uid = Api.instance.userId;
      if (uid != null && !knownName && data['group'] == null) {
        final peers = ((await _localData(uid))['peers'] as Map?)?.cast<String, dynamic>() ?? {};
        final n = (peers[data['from']] as Map?)?['name'] as String?;
        if (n != null && n.isNotEmpty) name = n;
      }
    } catch (_) {}
    final video = data['video'] == '1';
    final about = await _aboutOf(data['note'] as String?, data['from'] as String?);
    await _plugin.show(
      _idFor('call'),
      name,
      data['group'] != null || (data['callId'] as String? ?? '').startsWith('grp-')
          ? (video ? 'Incoming group video call' : 'Incoming group voice call')
          : data['share'] == '1'
              ? 'Wants to show you their screen'
              : '${about == null || about.reason.isEmpty ? '' : '${about.reason}\n'}${video ? 'Incoming video call' : 'Incoming voice call'}${about == null || about.details.isEmpty ? '' : '. ${about.details}'}',
      NotificationDetails(
        android: AndroidNotificationDetails(
          _callChannel.id,
          _callChannel.name,
          channelDescription: _callChannel.description,
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.call,
          styleInformation: about == null ? null : BigTextStyleInformation('${about.reason.isEmpty ? '' : '${about.reason}\n'}${video ? 'Incoming video call' : 'Incoming voice call'}${about.details.isEmpty ? '' : '. ${about.details}'}'),
          sound: _callChannel.sound,
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
          fullScreenIntent: true,
          ongoing: true,
          autoCancel: true,
          timeoutAfter: 45000,
          // FLAG_INSISTENT: keep ringing until answered/declined.
          additionalFlags: Int32List.fromList(const [4]),
          actions: const [
            AndroidNotificationAction('decline_call', 'Decline', showsUserInterface: false),
            AndroidNotificationAction('answer_call', 'Answer', showsUserInterface: true),
          ],
        ),
      ),
      payload: jsonEncode({'call': data['callId']}),
    );
  }

  /// "Liked your story" / "Reshared your story": tapping opens that story.
  Future<void> _showStory(Map<String, dynamic> data) async {
    final id = data['story'] as String? ?? '';
    final from = data['from'] as String? ?? '';
    if (id.isEmpty) return;
    var name = data['title'] as String? ?? 'BAATLY';
    try {
      await Api.instance.load();
      final me = Api.instance.userId;
      if (me != null) {
        final n = (((await _localData(me))['peers'] as Map?)?[from] as Map?)?['name'] as String?;
        if (n != null && n.isNotEmpty) name = n;
      }
    } catch (_) {}
    final pic = (await _storyFiles())(id); // which story it was
    await _plugin.show(
      _idFor('story_${id}_$from'),
      name,
      data['preview'] as String? ?? 'Liked your story',
      NotificationDetails(
        android: AndroidNotificationDetails(_channel.id, _channel.name, channelDescription: _channel.description, importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.social, largeIcon: pic == null ? null : FilePathAndroidBitmap(pic)),
      ),
      payload: jsonEncode({'chat': 'story:$id'}),
    );
  }

  /// "Shivani started a voice chat": there, without a sound. It goes when the chat is opened.
  Future<void> _showVoice(Map<String, dynamic> data) async {
    final chat = data['chat'] as String? ?? '', from = data['from'] as String? ?? '', group = data['group'] != null;
    if (chat.isEmpty) return;
    await init();
    var title = data['title'] as String? ?? 'BAATLY', text = data['preview'] as String? ?? 'Started a voice chat';
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (prefs.getBool(group ? 'n_groups' : 'n_msgs') == false) return;
      await Api.instance.load();
      final local = await _localData(Api.instance.userId ?? '');
      final name = ((local['peers'] as Map?)?[from] as Map?)?['name'] as String? ?? '';
      if (group && name.isNotEmpty) text = '$name started a voice chat';
      if (!group && name.isNotEmpty) title = name;
      for (final c in (local['chats'] as List? ?? [])) {
        if ((c as Map)['peer'] != chat && c['gid'] != chat) continue;
        if (c['lk'] == true) (title, text) = ('BAATLY', 'A voice chat started');
        if (c['lk'] != true && '${c['name'] ?? ''}'.isNotEmpty) title = '${c['name']}';
      }
    } catch (_) {}
    await _plugin.show(
      _idFor('voice_$chat'),
      title,
      text,
      NotificationDetails(
        android: AndroidNotificationDetails(_quiet.id, _quiet.name, channelDescription: _quiet.description, importance: _quiet.importance, priority: Priority.defaultPriority, silent: true, timeoutAfter: 3600000, category: AndroidNotificationCategory.social),
      ),
      payload: jsonEncode({'chat': chat, 'from': from}),
    );
  }

  /// Decrypts the pushed message on this phone and shows it.
  Future<void> showFromPush(Map<String, dynamic> raw) async {
    // The sender's id arrives as "fromId" ("from" is reserved by Firebase).
    final data = <String, dynamic>{...raw};
    if (data['from'] == null && data['fromId'] != null) data['from'] = data['fromId'];
    final acct = data['acct'] as String?;
    // Like WhatsApp: the message reached this phone = double tick for the sender,
    // even if BAATLY isn't open.
    final mid = data['msgId'] as String? ?? '';
    if (data['type'] == 'call_taken') return callTaken(data['how'] == 'answer');
    if (data['type'] == 'gone') return _gone(acct, data['chat'] as String? ?? '', '${data['from'] ?? ''}', mid);
    if (data['type'] == 'msg' && data['from'] is String && mid.isNotEmpty && !mid.startsWith('test-')) {
      try {
        await _as(acct, 'POST', '/v1/receipts', {'to': data['from'], 'msgIds': [mid], 'status': 'delivered', if (data['group'] != null) 'group': data['group']});
      } catch (_) {}
    }
    // A message can arrive both live and as a push (slow ack, parked account): show it once.
    if (data['type'] == 'msg' && mid.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final key = '${acct ?? ''}|${data['from'] ?? ''}|$mid';
        final shown = prefs.getStringList('shown_mids') ?? const <String>[];
        if (shown.contains(key)) return;
        await prefs.setStringList('shown_mids', [...shown.skip(shown.length > 200 ? shown.length - 200 : 0), key]);
      } catch (_) {}
    }
    if (acct != null) {
      try {
        await Api.instance.load();
        final active = Api.instance.userId;
        if (active != null && acct != active) {
          await _showForOtherAccount(acct, data);
          return;
        }
      } catch (_) {}
    }
    if (data['type'] == 'reminder' && (data['msgId'] as String? ?? '').startsWith('bday:')) {
      final uid = (data['msgId'] as String).substring(5);
      var name = 'Someone';
      try {
        await Api.instance.load();
        final me = Api.instance.userId;
        if (me != null) {
          final local = await _localData(me);
          final peer = ((local['peers'] as Map?)?[uid] as Map?)?.cast<String, dynamic>();
          final pn = peer?['name'] as String?;
          if (pn != null && pn.isNotEmpty) name = pn;
          for (final c in (local['chats'] as List? ?? [])) {
            final m = (c as Map).cast<String, dynamic>();
            if (m['peer'] == uid && (m['name'] as String? ?? '').isNotEmpty) name = m['name'] as String;
          }
        }
      } catch (_) {}
      await showBirthday(data['rchat'] as String? ?? '', name, uid);
      return;
    }
    if (data['type'] == 'reminder') {
      var chatName = 'BAATLY';
      var line = 'Tap to see the message';
      String? title;
      final tasks = <String>[];
      final chatId = data['rchat'] as String? ?? '';
      final msgId = data['msgId'] as String? ?? '';
      try {
        await Api.instance.load();
        final uid = Api.instance.userId;
        if (uid != null) {
          for (final c in ((await _localData(uid))['chats'] as List? ?? [])) {
            final m = (c as Map).cast<String, dynamic>();
            if (m['id'] != chatId) continue;
            chatName = m['name'] as String? ?? chatName;
            if (m['lk'] == true) break; // locked chat: don't show the text
            if (chatId == 'notes') title = 'Reminder from Baatu';
            for (final x in (m['msgs'] as List? ?? [])) {
              final mm = (x as Map).cast<String, dynamic>();
              final md = mm['md'] as Map?;
              if (md?['tk'] == 1 && md?['dn'] != 1) tasks.add('${md?['tt'] ?? mm['t'] ?? ''}');
              if (mm['id'] == msgId && md?['cb'] is Map && m['peer'] is String && m['lk'] != true) {
                await showCallBack(m['peer'] as String, chatId, chatName, CallAbout.fromJson(md!['cb']), (md['cb'] as Map)['v'] == true, msgId);
                return;
              }
              if (mm['id'] == msgId) {
                final t = (mm['t'] as String? ?? '').trim();
                line = t.isEmpty ? 'Media message' : t;
                if (md?['as'] is Map) line = '${(md!['as'] as Map)['t'] ?? line}';
                if (mm['k'] == MsgKind.capsule.index) line = 'Your capsule "${(mm['md'] as Map?)?['title'] ?? ''}" can be opened now';
              }
            }
          }
        }
      } catch (_) {}
      if (msgId == 'baatu-tasks') {
        if (tasks.isEmpty) return;
        title = tasks.length == 1 ? '1 task pending' : '${tasks.length} tasks pending';
        line = tasks.join(', ');
      }
      await showReminder(chatId, chatName, line, msgId, title: title);
      return;
    }
    if (data['type'] == 'missed_call') {
      await showMissedCall(data['callId'] as String? ?? '', data['from'] as String? ?? '', data['title'] as String? ?? '', data['video'] == '1', note: data['note'] as String?);
      return;
    }
    if (data['type'] == 'call') {
      final id = data['callId'] as String? ?? '';
      // A call push can arrive late (phone was offline). Ring only if it's still ringing,
      // otherwise it's a missed call. Tell the caller we're ringing ("Ringing…" on their screen).
      if (!id.startsWith('grp-') && data['group'] == null) {
        try {
          await Api.instance.load();
          final d = await Api.instance.request('GET', '/v1/calls/$id');
          final st = (d['call'] as Map?)?['status'];
          if (st != 'ringing') {
            if (st == 'missed') await showMissedCall(id, data['from'] as String? ?? '', data['title'] as String? ?? '', data['video'] == '1');
            return;
          }
          await Api.instance.request('POST', '/v1/calls/$id/signal', {'action': 'ringing'});
        } catch (_) {}
      }
      await _showCall(data);
      return;
    }
    if (data['type'] == 'story') {
      await _showStory(data);
      return;
    }
    if (data['type'] == 'voice') {
      await _showVoice(data);
      return;
    }
    if (data['type'] != 'msg') return;
    final chat = data['chat'] as String? ?? '';
    final from = data['from'] as String? ?? '';
    final group = data['group'] as String?;
    var title = data['title'] as String? ?? 'BAATLY';
    var text = data['preview'] as String? ?? 'New message';
    var showPreview = true;
    var line = 'New message', who = '';
    Object? tag;
    var silent = false;
    Map<String, Object?>? whole;
    var look = const <String, Object?>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (group != null && prefs.getBool('n_groups') == false) return;
      if (group == null && prefs.getBool('n_msgs') == false) return;
      showPreview = prefs.getBool('n_preview') ?? true;
    } catch (_) {}
    try {
      await Api.instance.load();
      final uid = Api.instance.userId;
      final body = await _bodyOf(null, data);
      if (uid != null) {
        final local = await _localData(uid);
        look = await _lookOf(local, chat);
        for (final c in (local['chats'] as List? ?? [])) {
          final m = (c as Map).cast<String, dynamic>();
          if ((m['peer'] == chat || m['gid'] == chat) && m['lk'] == true) {
            await _show(chat, 'BAATLY', 'New message', {'chat': chat, 'from': from, if (group != null) 'group': group, 'msgId': data['msgId'] ?? ''});
            return;
          }
        }
        final peers = (local['peers'] as Map?)?.cast<String, dynamic>() ?? {};
        final peer = (peers[from] as Map?)?.cast<String, dynamic>();
        var key = peer?['key'] as String?;
        if (body.isNotEmpty) await E2E.instance.load(uid);
        if (key == null && body.isNotEmpty) {
          final d = await Api.instance.request('GET', '/v1/users/$from');
          key = (d['user'] as Map)['x25519'] as String?;
        }
        if (key != null && body.isNotEmpty) {
          final plain = await E2E.instance.open(body, key);
          // Delete / view-once / poll votes: nothing to show.
          if (_nothingToShow(plain)) return;
          text = _reacted(local, chat, plain) ?? _inTopic(plain, _preview(plain));
          silent = (plain['md'] as Map?)?['sl'] == 1;
          tag = plain['tp'];
          whole = pushedMessage(plain, data['msgId'] as String? ?? '', from, DateTime.now().millisecondsSinceEpoch);
        }
        final name = (peer?['name'] as String?)?.isNotEmpty == true
            ? peer!['name'] as String
            : (data['sender'] as String? ?? title);
        line = text;
        if (group != null) {
          who = name;
          text = '$name: $text';
        } else {
          title = name.isNotEmpty ? name : _pretty(data['phone'] as String? ?? '');
        }
      }
    } catch (_) {
      // Couldn't decrypt here (e.g. new phone): fall back to "New message".
    }
    if (!showPreview) text = 'New message';
    final test = (data['msgId'] as String? ?? '').startsWith('test-');
    final req = data['req'] == '1'; // found me by my username, not accepted yet
    if (req) text = 'Message request: $text';
    await _show(chat, title, text, {'chat': chat, 'from': from, if (group != null) 'group': group, 'msgId': data['msgId'] ?? '', if (tag != null) 'tp': tag},
        request: req, silent: silent, look: look, bubble: test || req ? null : (line: line, who: who, preview: showPreview, look: look, raw: whole));
  }

  /// Instructions between the phones: nothing to show.
  static bool _nothingToShow(Map<String, dynamic> plain) =>
      controlKeys.any((k) => k != 'rx' && plain.containsKey(k)) || plain.containsKey('tpc') || (plain['vm'] != 1 && emptyMessage(plain));

  /// 'Reacted 🙏 to "See you at 5"'
  static String? _reacted(Map<String, dynamic> local, String chat, Map<String, dynamic> plain) {
    final rx = plain['rx'];
    if (rx is! Map) return null;
    for (final c in (local['chats'] as List? ?? [])) {
      if ((c as Map)['peer'] != chat && c['gid'] != chat) continue;
      for (final x in (c['msgs'] as List? ?? []).reversed) {
        if ((x as Map)['id'] != rx['m']) continue;
        if (x['x'] != null || (c['vk'] is List && !(c['vk'] as List).contains(x['id']))) return null; // disappearing: don't repeat it
        final t = _preview({'t': x['t'], 'md': x['md']}, mine: x['me'] == true).split('\n').last.trim();
        return t.isEmpty ? null : 'Reacted ${rx['e']} to "${t.characters.length > 60 ? '${t.characters.take(60)}…' : t}"';
      }
    }
    return null;
  }

  /// "Goa trip · Booked the hotel"
  static String _inTopic(Map<String, dynamic> plain, String text) {
    final n = Topic.fromJson(plain['tp'])?.name;
    return n == null ? text : '$n · $text';
  }

  /// A push for the account that isn't open on this phone: decrypt with that
  /// account's key, label it, and tapping switches to that account.
  Future<void> _showForOtherAccount(String acct, Map<String, dynamic> data) async {
    final label = await Accounts.labelFor(acct);
    if (label == null) return; // that account isn't on this phone any more
    final type = data['type'] as String?;
    final chat = type == 'story' ? 'story:${data['story'] ?? ''}' : data['chat'] as String? ?? data['rchat'] as String? ?? '';
    var title = data['title'] as String? ?? 'BAATLY';
    String text;
    var line = 'New message', who = '';
    Object? tag;
    var silent = false;
    Map<String, Object?>? whole;
    Map<String, Object?>? look;
    if (type == 'call') {
      text = data['video'] == '1' ? 'Incoming video call · switch account to answer' : 'Incoming voice call · switch account to answer';
    } else if (type == 'missed_call') {
      text = data['video'] == '1' ? 'Missed video call' : 'Missed voice call';
    } else if (type == 'reminder') {
      final isBday = (data['msgId'] as String? ?? '').startsWith('bday:');
      title = isBday ? '🎂 Birthday today' : '⏰ Reminder';
      text = isBday ? 'Send them a wish' : 'Tap to see the message';
    } else if (type == 'story') {
      text = data['preview'] as String? ?? 'Liked your story';
    } else if (type == 'msg') {
      text = data['preview'] as String? ?? 'New message';
      final from = data['from'] as String? ?? '';
      final group = data['group'] as String?;
      try {
        final body = await _bodyOf(acct, data);
        final local = await _localData(acct);
        var locked = false;
        for (final c in (local['chats'] as List? ?? [])) {
          final m = (c as Map).cast<String, dynamic>();
          if ((m['peer'] == chat || m['gid'] == chat) && m['lk'] == true) locked = true;
          if ((m['peer'] == chat || m['gid'] == chat) && ((m['mute'] as num?) ?? 0) > DateTime.now().millisecondsSinceEpoch) return; // muted chat
        }
        final peers = (local['peers'] as Map?)?.cast<String, dynamic>() ?? {};
        final peer = (peers[from] as Map?)?.cast<String, dynamic>();
        look = locked ? null : await _lookOf(local, chat);
        if (locked) {
          title = 'BAATLY';
          text = 'New message';
        } else if (body.isNotEmpty) {
          var key = peer?['key'] as String?;
          if (key == null) {
            final d = await Api.instance.request('GET', '/v1/users/$from');
            key = (d['user'] as Map)['x25519'] as String?;
          }
          if (key != null) {
            final e = E2E.detached();
            await e.load(acct);
            final plain = await e.open(body, key);
            if (_nothingToShow(plain)) return;
            text = _reacted(local, chat, plain) ?? _inTopic(plain, _preview(plain));
            silent = (plain['md'] as Map?)?['sl'] == 1;
            tag = plain['tp'];
            whole = pushedMessage(plain, data['msgId'] as String? ?? '', from, DateTime.now().millisecondsSinceEpoch);
          }
          final name = (peer?['name'] as String?)?.isNotEmpty == true ? peer!['name'] as String : (data['sender'] as String? ?? title);
          line = text;
          if (group != null) {
            who = name;
            text = '$name: $text';
          } else if (name.isNotEmpty) {
            title = name;
          }
        }
      } catch (_) {}
    } else {
      return;
    }
    await Accounts.bumpUnread(acct);
    await _show('acct_${acct}_$chat', title, text,
        {'chat': 'acct:$acct:$chat', 'acct': acct, 'from': data['from'] ?? data['fromId'] ?? '', if (data['group'] != null) 'group': data['group'], 'msgId': data['msgId'] ?? '', if (tag != null) 'tp': tag},
        actions: false, sub: label, silent: silent, look: look, request: data['req'] == '1', bubble: look == null || data['req'] == '1' ? null : (line: line, who: who, preview: true, look: look, raw: whole));
  }

  // One notification at a time: a deletion can come while its message is still being shown.
  static Future<void> _turn = Future.value();
  static Future<void> _oneByOne(Future<void> Function() f) {
    final r = _turn.timeout(const Duration(seconds: 15), onTimeout: () {}).then((_) => f());
    _turn = r.then((_) {}, onError: (_) {});
    return r;
  }

  Future<bool> _inTray(String chat) async {
    try {
      final there = await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.getActiveNotifications();
      return there == null || there.any((n) => n.id == _idFor(chat));
    } catch (_) {
      return true;
    }
  }

  static Future<void> _forget(SharedPreferences prefs, String chat) => Future.wait([for (final k in const ['lines', 'who', 'ids', 'how']) prefs.remove('notif_${k}_$chat')]);

  /// The lines in a chat's notification, each with "who sent it|its id".
  static List<({String line, String of})> _rows(SharedPreferences prefs, String chat) {
    final lines = prefs.getStringList('notif_lines_$chat') ?? const <String>[], of = prefs.getStringList('notif_who_$chat') ?? const <String>[];
    final off = lines.length - of.length; // from before each line knew its message
    return [for (var i = 0; i < lines.length; i++) (line: lines[i], of: i < off ? '' : of[i - off])];
  }

  static Future<void> _keepRows(SharedPreferences prefs, String chat, List<({String line, String of})> rows) =>
      Future.wait([prefs.setStringList('notif_lines_$chat', [for (final r in rows) r.line]), prefs.setStringList('notif_who_$chat', [for (final r in rows) r.of])]);

  /// Deleted for everyone: out of the notification, and out of the bubble. The other messages stay.
  Future<void> _gone(String? acct, String chat, String from, String id) async {
    if (chat.isEmpty || from.isEmpty || id.isEmpty) return;
    await init();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final of = '$from|$id';
    // It may still be on its way here, or being shown.
    await prefs.setStringList('notif_gone', [...(prefs.getStringList('notif_gone') ?? const <String>[]).reversed.take(200).toList().reversed, of]);
    for (final (key, bub) in [(chat, chat), if (acct != null) ('acct_${acct}_$chat', 'acct:$acct:$chat')]) {
      await _oneByOne(() async {
        await prefs.reload();
        final log = prefs.getStringList('notif_bub_$bub');
        if (log != null) {
          await prefs.setStringList('notif_bub_$bub', [
            for (final e in log)
              switch ((jsonDecode(e) as Map).cast<String, dynamic>()) {
                final m when m['id'] == id && m['f'] == from => jsonEncode(goneMessage(m)),
                _ => e,
              },
          ]);
        }
        await BaatlyBubble.gone(bub, id);
        final rows = _rows(prefs, key);
        if (!rows.any((r) => r.of == of)) return;
        rows.removeWhere((r) => r.of == of);
        final ids = [...?prefs.getStringList('notif_ids_$key')]..remove(id);
        final how = prefs.getString('notif_how_$key');
        if (rows.isEmpty || how == null || !await _inTray(key)) {
          await _forget(prefs, key);
          try {
            await _plugin.cancel(_idFor(key));
          } catch (_) {}
          await _noEmptyGroup();
          return;
        }
        await _keepRows(prefs, key, rows);
        await prefs.setStringList('notif_ids_$key', ids);
        final h = (jsonDecode(how) as Map).cast<String, dynamic>();
        (h['payload'] as Map)['msgIds'] = ids;
        await _post(key, h, [for (final r in rows) r.line], silent: true);
      });
    }
  }

  Future<void> _show(String chat, String title, String line, Map<String, dynamic> payload, {bool actions = true, bool request = false, bool silent = false, String? sub, Map<String, Object?>? look, ({String line, String who, bool preview, Map<String, Object?> look, Map<String, Object?>? raw})? bubble}) => _oneByOne(() async {
    await init();
    final style = request ? null : NotifStyle.fromJson(look?['style']);
    if (style?.hideName == true) {
      // Whoever sees the screen learns only that something came.
      title = 'New message';
      line = 'Open BAATLY to see it';
      sub = null;
      bubble = null;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final of = '${payload['from'] ?? ''}|${payload['msgId'] ?? ''}';
    if (prefs.getStringList('notif_gone')?.contains(of) == true) return; // deleted for everyone before it could be shown
    // Marked as read, or swiped away: what was in it doesn't come back with the next message.
    if (!await _inTray(chat)) await _forget(prefs, chat);
    var rows = [..._rows(prefs, chat), (line: line, of: of)];
    if (rows.length > 6) rows = rows.sublist(rows.length - 6);
    if (style?.hideName == true) rows.removeWhere((x) => x.line != line); // from before it was hidden
    await _keepRows(prefs, chat, rows);
    final ids = <String>[...(prefs.getStringList('notif_ids_$chat') ?? const <String>[]), payload['msgId'] as String? ?? ''];
    await prefs.setStringList('notif_ids_$chat', ids.where((x) => x.isNotEmpty).toList());
    payload['msgIds'] = ids;
    final shown = bubble == null || prefs.getBool('bubbles') == false ? 'no' : await _bubble(prefs, title, line, payload, bubble!);
    if (shown == 'open') {
      // They are looking at it right now: no notification, and it counts as read.
      await _bubbleRead(jsonEncode(payload));
      return;
    }
    final how = <String, dynamic>{'title': title, 'sub': sub, 'actions': actions, 'request': request, 'quiet': shown == 'shown', 'look': look, 'payload': payload};
    await prefs.setString('notif_how_$chat', jsonEncode(how)); // to show it again without a message that was deleted
    await _post(chat, how, [for (final r in rows) r.line], silent: silent);
  });

  // Android 16 groups an app's notifications by itself, and by mistake makes the second chat's silent.
  // There BAATLY has a group of its own. (Fixed in Android 17.)
  static const _groupKey = 'chats', _groupId = 0x6261a7;
  static bool? _own;
  static Future<bool> _ownGroup() async => _own ??= await BaatlyBubble.sdk() == 36;

  Future<void> _groupHead() => _plugin.show(
        _groupId,
        'BAATLY',
        'New messages',
        NotificationDetails(android: AndroidNotificationDetails(_channel.id, _channel.name, channelDescription: _channel.description, importance: Importance.high, groupKey: _groupKey, setAsGroupSummary: true, silent: true, groupAlertBehavior: GroupAlertBehavior.children)),
      );

  /// The last chat is gone: the group's own line too.
  Future<void> _noEmptyGroup() async {
    try {
      if (!await _ownGroup()) return;
      final there = await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.getActiveNotifications() ?? const <ActiveNotification>[];
      if (there.any((n) => n.id == _groupId) && !there.any((n) => n.id != _groupId && n.groupKey == _groupKey)) await _plugin.cancel(_groupId);
    } catch (_) {}
  }

  /// Puts a chat's notification in the tray. [silent]: it is there, without a sound.
  Future<void> _post(String chat, Map<String, dynamic> how, List<String> lines, {required bool silent}) async {
    final title = how['title'] as String, line = lines.last, quiet = how['quiet'] == true;
    final look = (how['look'] as Map?)?.cast<String, Object?>();
    final style = how['request'] == true ? null : NotifStyle.fromJson(look?['style']);
    final ch = _channelFor(style, quiet: quiet);
    final buzz = NotifStyle.vibrations[style?.vibration ?? 0].$2;
    final group = await _ownGroup() ? _groupKey : null;
    // With a panel: posted without a sound, and heard once it has its look, so it never pops up half done.
    final dressed = style?.panel == true;
    AndroidNotificationDetails make({required bool silent}) => AndroidNotificationDetails(
      silent: silent, // "Send silently": it is there, without a sound
      ch.id,
      ch.name,
      channelDescription: ch.description,
      importance: ch.importance,
      sound: ch.sound,
      enableVibration: ch.enableVibration,
      groupKey: group,
      priority: quiet ? Priority.defaultPriority : Priority.high,
      color: Color(style?.panel == true ? style!.ink : 0xFFC8553D),
      category: AndroidNotificationCategory.message,
      styleInformation: InboxStyleInformation(lines, contentTitle: title, summaryText: lines.length > 1 ? '${lines.length} new messages' : null),
      subText: how['sub'] as String?,
      actions: how['request'] == true
          ? const [] // nothing goes back to them before I accept
          : how['actions'] != true
          ? const [
              AndroidNotificationAction('reply', 'Reply', inputs: [AndroidNotificationActionInput(label: 'Message')], showsUserInterface: false, cancelNotification: false),
              AndroidNotificationAction('switch', 'Switch account', showsUserInterface: true),
            ]
          : const [
        AndroidNotificationAction('reply', 'Reply', inputs: [AndroidNotificationActionInput(label: 'Message')], showsUserInterface: false, cancelNotification: false),
        AndroidNotificationAction('read', 'Mark as read', showsUserInterface: false),
      ],
    );
    Future<void> post(bool quiet) => _plugin.show(_idFor(chat), title, line, NotificationDetails(android: make(silent: quiet)), payload: jsonEncode(how['payload']));
    await post(silent || dressed);
    if (dressed) {
      final shades = avatarShades((look?['color'] as num?)?.toInt() ?? chat.length);
      final ok = await BaatlyBubble.dress({
        'alert': !silent,
        'group': group,
        'id': _idFor(chat),
        'color': style!.ink,
        'who': style.who,
        'title': title,
        'lines': lines,
        if (!style.hideName) ...{'photo': look?['photo'], 'initials': look?['initials'] ?? '', 'shade1': shades.$1.toARGB32(), 'shade2': shades.$2.toARGB32()},
      });
      if (!ok && !silent) await post(false); // then the plain one, with its sound
    }
    if (group != null) await _groupHead();
    if (!silent && buzz != null) await BaatlyBubble.buzz(channel: ch.id, vibration: buzz);
  }

  /// For trying it on a phone without a server.
  Future<void> showStyled(String chat, String title, String line, Map<String, Object?> look) => _show(chat, title, line, {'chat': chat, 'from': chat, 'msgId': 'x${line.hashCode}'}, look: look);

  /// Shows what a style looks and sounds like. Null: it can be heard. Otherwise why the phone stays quiet.
  Future<String?> tryStyle(Chat c, NotifStyle st) async {
    final id = 'try_${c.id}';
    await clear(id, bubble: false);
    await _show(id, c.name, 'Reached safely!', {'chat': c.groupId ?? c.peerId ?? '', 'from': '', 'msgId': ''}, actions: false, request: false, look: {'photo': c.photo, 'initials': c.initials, 'color': c.colorIndex, 'name': c.name, 'style': st.toJson()});
    return BaatlyBubble.heard(_channelFor(st, quiet: false).id);
  }

  Future<void> openStyleSettings(NotifStyle st) => BaatlyBubble.channelSettings(_channelFor(st, quiet: false).id);

  /// Android ties the sound to a channel, and never changes one that exists: each sound has its own.
  /// The phone plays it (Android 17 lets no app play sounds in the background). A chosen vibration comes from
  /// BAATLY itself: phones often replace a channel's pattern with their own.
  static AndroidNotificationChannel _channelFor(NotifStyle? st, {required bool quiet}) {
    final base = quiet ? _quiet : _channel;
    if (st == null || (st.sound == 0 && st.vibration == 0)) return base;
    final s = NotifStyle.sounds[st.sound], own = st.vibration != 0;
    return AndroidNotificationChannel(
      '${base.id}_sound${st.sound}${own ? '_own' : ''}',
      '${base.name}: ${s.$1.toLowerCase()} sound${own ? ', own vibration' : ''}',
      description: 'Chats with this notification style',
      importance: base.importance,
      sound: s.$2.isEmpty ? null : RawResourceAndroidNotificationSound(s.$2),
      enableVibration: !own,
    );
  }

  // ------------------------------------------------------------ chat bubbles

  /// Name, photo and colours of a chat as saved on this phone.
  static Future<Map<String, Object?>> _lookOf(Map<String, dynamic> local, String chat) async {
    final all = NotifStyle.decode((await SharedPreferences.getInstance()).getString('notif_style_all'))?.toJson();
    for (final c in (local['chats'] as List? ?? [])) {
      final m = (c as Map).cast<String, dynamic>();
      if (m['peer'] == chat || m['gid'] == chat) return {'photo': m['photo'], 'initials': m['initials'], 'color': m['color'], 'name': m['name'], if ((m['nst'] ?? all) != null) 'style': m['nst'] ?? all};
    }
    return {if (all != null) 'style': all};
  }

  /// Newest messages that came while BAATLY was closed; the chats file doesn't have them yet.
  static Future<void> _log(SharedPreferences prefs, String key, Map<String, Object?> m) async {
    final all = [...?prefs.getStringList('notif_bub_$key'), jsonEncode(m)];
    // Some carry a small picture: at most 40, and not more than half a megabyte.
    var size = all.fold<int>(0, (a, x) => a + x.length);
    while (all.length > 40 || (size > 500000 && all.length > 1)) {
      size -= all.removeAt(0).length;
    }
    await prefs.setStringList('notif_bub_$key', all);
  }

  Future<String> _bubble(SharedPreferences prefs, String title, String preview, Map<String, dynamic> payload, ({String line, String who, bool preview, Map<String, Object?> look, Map<String, Object?>? raw}) b) async {
    if (!await BaatlyBubble.allowed()) return 'no';
    final chat = payload['chat'] as String;
    final group = payload['group'] != null;
    final name = group && (b.look['name'] as String? ?? '').isNotEmpty ? b.look['name'] as String : title;
    final msg = <String, Object?>{...b.raw ?? {'id': payload['msgId'], 't': b.line, 'me': false, 'at': DateTime.now().millisecondsSinceEpoch, 'f': payload['from']}, 'who': b.who};
    await _log(prefs, chat, msg);
    final mode = prefs.getInt('theme') ?? 1; // ThemeMode: system, light, dark
    final dark = mode == 2 || (mode == 0 && PlatformDispatcher.instance.platformBrightness == Brightness.dark);
    final pal = paletteAt(prefs.getInt('palette') ?? 0);
    final sf = Surfaces.of(dark, pal);
    final shades = avatarShades((b.look['color'] as num?)?.toInt() ?? chat.length);
    var secure = false;
    try {
      secure = (jsonDecode(prefs.getString('extras') ?? '{}') as Map)['sba'] == true;
    } catch (_) {}
    var ini = b.look['initials'] as String? ?? '';
    if (ini.isEmpty) ini = name.trim().isEmpty ? 'B' : name.trim().characters.first.toUpperCase();
    return BaatlyBubble.show({
      'key': chat,
      'title': name,
      'preview': b.preview ? preview : 'New message',
      'payload': jsonEncode(payload),
      'photo': b.look['photo'],
      'initials': ini,
      'shade1': shades.$1.toARGB32(),
      'shade2': shades.$2.toARGB32(),
      'inApp': prefs.getBool('appLock') ?? false,
      'secure': secure,
      'group': group,
      // A reaction changes a message that is already there.
      if (msg['id'] != null) 'line': bubbleLine(await _withSticker(msg.cast<String, dynamic>()), who: b.who, whoId: '${msg['f'] ?? ''}', dark: dark, prefix: _acctPrefix(chat), storyPath: await _storyFiles()),
      'icons': {
        'done': Icons.done_rounded.codePoint,
        'doneAll': Icons.done_all_rounded.codePoint,
        'clock': Icons.schedule_rounded.codePoint,
        'play': Icons.play_arrow_rounded.codePoint,
        'pause': Icons.pause_rounded.codePoint,
        'at': Icons.alternate_email_rounded.codePoint,
        'forward': Icons.shortcut_rounded.codePoint,
        'reply': Icons.reply_rounded.codePoint,
      },
      'colors': {
        'bg': sf.bg.toARGB32(),
        'surface': sf.menu.toARGB32(),
        'raised': sf.raised.toARGB32(),
        'inBubble': sf.bubble.toARGB32(),
        'text': sf.text.toARGB32(),
        'muted': sf.muted.toARGB32(),
        'line': sf.line.toARGB32(),
        'accent': pal.main(dark).toARGB32(),
        'onAccent': pal.onMain(dark).toARGB32(),
        'readTick': (pal.main(dark).computeLuminance() > 0.5 ? const Color(0xFF1677D8) : const Color(0xFF9FDCFF)).toARGB32(),
      },
    });
  }

  /// The last messages of the chat a bubble opened.
  Future<List<Map<String, Object?>>> _bubbleHistory(String payload) async {
    final p = (jsonDecode(payload) as Map).cast<String, dynamic>();
    final raw = p['chat'] as String;
    final chat = raw.startsWith('acct:') ? raw.split(':').skip(2).join(':') : raw;
    try {
      await Api.instance.load();
      final uid = p['acct'] as String? ?? Api.instance.userId;
      // Ready for an answer: it goes out without waiting for any of this.
      if (uid != null && uid == Api.instance.userId) unawaited(E2E.instance.load(uid).then((_) {}, onError: (_) {}));
      if (uid != null) unawaited(_savedChat(uid, chat).then((_) {}, onError: (_) {}));
      final local = await _localData(uid ?? '');
      final peers = (local['peers'] as Map?) ?? {};
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final pushed = [for (final e in prefs.getStringList('notif_bub_$raw') ?? const <String>[]) (jsonDecode(e) as Map).cast<String, dynamic>()];
      final mode = prefs.getInt('theme') ?? 1;
      final dark = mode == 2 || (mode == 0 && PlatformDispatcher.instance.platformBrightness == Brightness.dark);
      final files = await _storyFiles();
      var saved = const <dynamic>[];
      var topics = const <String, Topic>{};
      var group = p['group'] != null;
      for (final c in (local['chats'] as List? ?? [])) {
        final m = (c as Map).cast<String, dynamic>();
        if (m['peer'] != chat && m['gid'] != chat) continue;
        final keep = m['vk'] is List ? (m['vk'] as List).toSet() : null; // vanish mode
        final now = DateTime.now().millisecondsSinceEpoch;
        saved = [
          for (final x in (m['msgs'] as List? ?? []))
            if ((keep == null || keep.contains((x as Map)['id'])) && ((((x as Map)['x'] as num?) ?? now + 1) > now) && (x['md'] as Map?)?['sched'] == null) x,
        ];
        topics = {for (final t in [for (final x in (m['tps'] as List? ?? [])) Topic.fromJson(x)].whereType<Topic>()) t.id: t};
        group = m['gid'] != null;
      }
      return bubbleDays([
        for (final j in await Future.wait(bubbleMessages(saved, pushed, gone: {...?prefs.getStringList('notif_gone')}, peer: group ? '' : chat).map(_withSticker)))
          bubbleLine(j,
              who: !group || j['me'] == true ? '' : '${(peers[j['f']] as Map?)?['name'] ?? j['who'] ?? ''}',
              whoId: '${j['f'] ?? ''}',
              topics: topics,
              dark: dark,
              prefix: _acctPrefix(raw),
              storyPath: files),
      ], DateTime.now());
    } catch (_) {
      return const [];
    }
  }

  // The chats file is big: read again only when it changed.
  (String, DateTime, int)? _savedOf;
  (Map<String, dynamic>, Map<String, dynamic>) _saved = (const {}, const {});

  /// One chat, and everyone's names and keys, as saved on this phone.
  Future<(Map<String, dynamic>, Map<String, dynamic>)> _savedChat(String uid, String chat) async {
    final st = await File('${(await getApplicationDocumentsDirectory()).path}/chats_$uid.json').stat();
    final now = ('$uid $chat', st.modified, st.size);
    if (_savedOf == now) return _saved;
    final d = await _localData(uid);
    var found = const <String, dynamic>{};
    for (final c in (d['chats'] as List? ?? [])) {
      final m = (c as Map).cast<String, dynamic>();
      if (m['peer'] == chat || m['gid'] == chat) found = m;
    }
    _savedOf = now;
    return _saved = (found, ((d['peers'] as Map?) ?? const {}).cast<String, dynamic>());
  }

  /// The ticks of my messages in the chat a bubble has open. Asked every few seconds while it is.
  /// A sticker that BAATLY itself hasn't fetched yet (it is closed): the bubble needs its file.
  static Future<Map<String, dynamic>> _withSticker(Map<String, dynamic> j) async {
    final md = j['md'];
    if (md is! Map || md['stk'] != true || (j['mp'] is String && File(j['mp'] as String).existsSync())) return j;
    try {
      await StickerPacks.instance.load();
      final own = StickerPacks.known(md['bs']);
      if (own != null) return {...j, 'mp': await StickerPacks.instance.fileOf(Stk('a:$own', ''))};
      final id = md['id'], k = md['k'], size = (md['size'] as num?)?.toInt() ?? 0;
      if (!safeId(id) || k is! String || size <= 0 || size > 3 * 1024 * 1024) return j;
      final f = File('${(await getApplicationCacheDirectory()).path}/bubble_stickers/$id');
      if (!await f.exists()) {
        final blob = await Api.instance.getRange('$id', 0, size + 28).timeout(const Duration(seconds: 12));
        final plain = await E2E.unlockInBackground(blob, base64Decode(k));
        await f.parent.create(recursive: true);
        await f.writeAsBytes(plain, flush: true);
      }
      return {...j, 'mp': f.path};
    } catch (_) {
      return j;
    }
  }

  Future<Map<String, int>> _bubbleTicks(String payload) async {
    try {
      final p = (jsonDecode(payload) as Map).cast<String, dynamic>();
      final raw = p['chat'] as String;
      final chat = raw.startsWith('acct:') ? raw.split(':').skip(2).join(':') : raw;
      await Api.instance.load(fresh: _aMoment);
      final uid = p['acct'] as String? ?? Api.instance.userId ?? '';
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final (saved, _) = await _savedChat(uid, chat);
      final pushed = [for (final e in prefs.getStringList('notif_bub_$raw') ?? const <String>[]) (jsonDecode(e) as Map).cast<String, dynamic>()];
      final msgs = bubbleMessages((saved['msgs'] as List?) ?? const [], pushed);
      final seen = prefs.getBool('readReceipts') ?? true;
      final group = p['group'] as String?;
      final others = group == null ? null : {for (final x in (saved['mem'] as List? ?? const [])) if (x != uid) '$x'};
      final known = bubbleTicks(msgs, const [], others: others, seen: seen);
      if (known.values.every((t) => t == 0 || t >= (seen ? 3 : 2))) return known;
      final d = await _as(p['acct'] as String?, 'GET', group == null ? '/v1/receipts?from=${p['from'] ?? chat}' : '/v1/receipts?group=$group').timeout(const Duration(seconds: 8));
      return bubbleTicks(msgs, d['receipts'] as List? ?? const [], others: others, seen: seen);
    } catch (_) {
      return const {};
    }
  }

  static String _acctPrefix(String chat) => chat.startsWith('acct:') ? 'acct:${chat.split(':')[1]}:' : '';

  /// Stories whose picture is still on this phone.
  static Future<String? Function(String id)> _storyFiles() async {
    final dir = (await getTemporaryDirectory()).path;
    return (id) {
      final f = '$dir/status_$id.jpg';
      return File(f).existsSync() ? f : null;
    };
  }

  Future<String?> _bubbleReply(String payload, String text) async {
    final p = (jsonDecode(payload) as Map).cast<String, dynamic>();
    final id = await _reply(p, text, bubble: false);
    if (id != null) {
      final prefs = await SharedPreferences.getInstance();
      await _log(prefs, p['chat'] as String, {'id': id, 't': text, 'me': true, 's': 1, 'at': DateTime.now().millisecondsSinceEpoch, if (p['tp'] != null) 'tp': p['tp']});
    }
    return id;
  }

  Future<void> _bubbleRead(String payload) async {
    final p = (jsonDecode(payload) as Map).cast<String, dynamic>();
    await _markRead(p);
    final chat = p['chat'] as String;
    await clear(chat.startsWith('acct:') ? 'acct_${p['acct']}_${chat.split(':').skip(2).join(':')}' : chat, bubble: false);
  }

  /// Opening a chat clears its notification, and its bubble.
  Future<void> clear(String chat, {bool bubble = true}) async {
    try {
      // What was in it first: Android may stop us as soon as the notification is gone.
      final prefs = await SharedPreferences.getInstance();
      await _forget(prefs, chat);
    } catch (_) {}
    try {
      await _plugin.cancel(_idFor(chat));
    } catch (_) {}
    try {
      await _plugin.cancel(_idFor('voice_$chat'));
    } catch (_) {}
    await _noEmptyGroup();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!bubble) return;
      final m = RegExp(r'^acct_([^_]+)_(.+)$').firstMatch(chat);
      final key = m == null ? chat : 'acct:${m[1]}:${m[2]}';
      await prefs.remove('notif_bub_$key');
      await BaatlyBubble.clear(key);
    } catch (_) {}
  }

  Future<void> handleAction(NotificationResponse r) async {
    final p = r.payload == null ? <String, dynamic>{} : (jsonDecode(r.payload!) as Map).cast<String, dynamic>();
    final chat = p['chat'] as String? ?? '';
    final call = p['call'] as String?;
    if (call != null) {
      unawaited(stopRing());
      if (r.actionId == 'decline_call') {
        // A group call goes on for the others: only my own devices stop ringing.
        try {
          await Api.instance.load();
          if (call.startsWith('grp-')) {
            await Api.instance.request('POST', '/v1/gcalls/$call/decline');
            return;
          }
          await Api.instance.request('POST', '/v1/calls/$call/signal', {'action': 'reject'});
        } catch (_) {}
        return;
      }
      pendingCall = call;
      if (r.actionId == 'answer_call') {
        answerCall = call;
        _answered.add(call);
      }
      onOpenCall?.call(call);
      return;
    }
    if (p['cb'] != null) {
      try {
        await _plugin.cancel(_idFor(p['nid'] as String? ?? ''));
      } catch (_) {}
      if (r.actionId == 'cb_later') {
        try {
          await _as(null, 'POST', '/v1/reminders', {'id': 'rem-${p['msg']}', 'at': DateTime.now().add(const Duration(minutes: 10)).millisecondsSinceEpoch, 'chat': p['rc'], 'msgId': p['msg']});
        } catch (_) {}
        return;
      }
      if (r.actionId == 'call_back') {
        pendingCallBack = (peer: chat, video: p['cb'] == 'v');
        onCallBack?.call(chat, p['cb'] == 'v');
        return;
      }
      pendingChat = chat;
      onOpenChat?.call(chat);
      return;
    }
    if (r.actionId == 'reply') {
      final text = (r.input ?? '').trim();
      if (text.isNotEmpty) await _reply(p, text);
      return;
    }
    if (r.actionId == 'read') {
      // Cleared first: asking the server can take longer than Android lets us live.
      await clear(chat.startsWith('acct:') ? 'acct_${p['acct']}_${chat.split(':').skip(2).join(':')}' : chat);
      await _keepRead(p);
      await _markRead(p);
      return;
    }
    // Plain tap: open the chat.
    pendingChat = chat;
    onOpenChat?.call(chat);
  }

  /// Reading the login from Android's safe storage takes a while: not again for every call.
  static const _aMoment = Duration(seconds: 20);

  /// Calls the server as the account the notification belongs to (two numbers on one phone).
  Future<Map<String, dynamic>> _as(String? acct, String method, String path, [Object? body]) async {
    await Api.instance.load(fresh: _aMoment);
    if (acct != null && acct != Api.instance.userId) {
      final token = await Accounts.tokenFor(acct);
      if (token == null) throw StateError('account not on this phone');
      return Api.instance.requestAs(token, method, path, body);
    }
    return Api.instance.request(method, path, body);
  }

  /// So the chat itself isn't "unread" any more when BAATLY opens.
  static Future<void> _keepRead(Map<String, dynamic> p) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final all = [...?prefs.getStringList('notif_read'), for (final x in (p['msgIds'] as List? ?? [])) if ('$x'.isNotEmpty) '$x'];
      await prefs.setStringList('notif_read', all.length > 500 ? all.sublist(all.length - 500) : all);
    } catch (_) {}
  }

  Future<void> _markRead(Map<String, dynamic> p) async {
    try {
      final ids = [for (final x in (p['msgIds'] as List? ?? [])) x.toString()].where((x) => x.isNotEmpty).toList();
      if (ids.isEmpty) return;
      await _as(p['acct'] as String?, 'POST', '/v1/receipts', {'to': p['from'], 'msgIds': ids, 'status': 'read', if (p['group'] != null) 'group': p['group']});
    } catch (_) {}
  }

  /// Sends a reply straight from the notification (encrypted like any message),
  /// as whichever account the message came to.
  Future<String?> _reply(Map<String, dynamic> p, String text, {bool bubble = true}) async {
    final acct = p['acct'] as String?;
    final rawChat = p['chat'] as String? ?? '';
    final chat = rawChat.startsWith('acct:') ? rawChat.split(':').skip(2).join(':') : rawChat;
    try {
      await Api.instance.load(fresh: _aMoment);
      final uid = acct ?? Api.instance.userId;
      if (uid == null) return null;
      final e2e = acct != null && acct != Api.instance.userId ? E2E.detached() : E2E.instance;
      await e2e.load(uid);
      final now = DateTime.now().millisecondsSinceEpoch;
      final rnd = Random.secure();
      final msgId = base64Url.encode(List<int>.generate(12, (_) => rnd.nextInt(256))).replaceAll('=', '');
      final group = p['group'] as String?;
      final from = '${p['from']}';
      // The keys this phone knows: nothing to ask before sending. Checked right after.
      final (saved, peers) = await _savedChat(uid, chat);
      // Without the chat's timer the reply would stay, and would switch theirs off.
      final ttl = (saved['dis'] as int?) ?? 0;
      final payload = {'t': text, 'ts': now, if (ttl > 0) 'ttl': ttl, if (p['tp'] != null) 'tp': p['tp']}; // answers in the same topic
      final to = group == null ? {from} : {for (final x in (saved['mem'] as List? ?? const [])) if (x != uid) '$x'};
      var keys = <String, String>{for (final u in to) if ((peers[u] as Map?)?['key'] is String) u: (peers[u] as Map)['key'] as String};
      Future<Map<String, String>> ask() async {
        if (group == null) {
          final k = ((await _as(acct, 'GET', '/v1/users/$from'))['user'] as Map)['x25519'];
          return {if (k is String) from: k};
        }
        return {
          for (final m in (((await _as(acct, 'GET', '/v1/groups/$group'))['group'] as Map)['members'] as List))
            if ((m as Map)['id'] != uid && m['x25519'] is String) m['id'] as String: m['x25519'] as String,
        };
      }

      Future<void> send(Map<String, String> k) async {
        if (group != null) {
          final bodies = Map.fromEntries(await Future.wait([for (final e in k.entries) e2e.seal(payload, e.value).then((b) => MapEntry(e.key, b))]));
          await _as(acct, 'POST', '/v1/groups/$group/messages', {'msgId': msgId, 'bodies': bodies});
        } else {
          await _as(acct, 'POST', '/v1/messages?q=1', {'to': from, 'msgId': msgId, 'body': await e2e.seal(payload, k[from]!)});
        }
      }

      final known = to.isNotEmpty && keys.length == to.length;
      if (!known) keys = await ask();
      if (keys.isEmpty) return null;
      await send(keys);
      // Remember it so the chat shows it next time that account opens.
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final out = <String>[...(prefs.getStringList('notif_outbox') ?? const <String>[]), jsonEncode({'chat': chat, 'id': msgId, 't': text, 'ts': now, 'acct': uid, if (ttl > 0) 'ttl': ttl, if (p['tp'] != null) 'tp': p['tp']})];
      await prefs.setStringList('notif_outbox', out);
      Future<void> after() async {
        await clear(rawChat.startsWith('acct:') ? 'acct_${acct}_$chat' : chat, bubble: bubble);
        await _markRead(p);
        if (!known) return;
        try {
          // Someone has a new phone, or joined the group: once more, for them.
          final now = await ask();
          now.removeWhere((u, k) => keys[u] == k);
          if (now.isNotEmpty) await send(now);
        } catch (_) {}
      }

      // From a notification Android may stop us as soon as we are done; a bubble stays.
      bubble ? await after() : unawaited(after());
      return msgId;
    } catch (_) {
      return null;
    }
  }
}
