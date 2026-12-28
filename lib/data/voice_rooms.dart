import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api.dart';
import 'app_state.dart';
import 'group_calls.dart';
import 'messenger.dart';
import 'models.dart';

/// Which chats have a voice chat open right now, and who is in it. Kept in memory only.
class VoiceRooms {
  VoiceRooms._();
  static final instance = VoiceRooms._();

  /// Group id, or the other person's id.
  final _rooms = <String, ({String callId, List<String> people})>{};
  Timer? _look;

  static String keyOf(Chat c) => c.groupId ?? c.peerId ?? '';

  /// Who is in this chat's voice chat, me included. Empty: there is none.
  List<String> inside(Chat c) => c.left ? const [] : _rooms[keyOf(c)]?.people ?? const [];

  List<String> peopleOf(String key) => _rooms[key]?.people ?? const [];

  /// What the chat list says about it.
  String? line(Chat c) {
    final people = inside(c);
    if (people.isEmpty) return null;
    if (GroupCallService.instance.room?.chatKey == keyOf(c)) return "Voice chat, you're in";
    if (!c.isRealGroup) return 'Voice chat, ${c.name.split(' ').first} is here';
    return people.length == 1 ? 'Voice chat, 1 person' : 'Voice chat, ${people.length} people';
  }

  void onState(Map<String, dynamic> ev) {
    final chat = '${ev['chat'] ?? ''}', id = '${ev['callId'] ?? ''}';
    final people = [for (final p in (ev['people'] as List? ?? const [])) '$p'];
    if (chat.isEmpty) return;
    // The end of one that another has replaced.
    if (people.isEmpty && _rooms[chat] != null && _rooms[chat]!.callId != id) return;
    set(chat, id, people);
  }

  void set(String chat, String callId, List<String> people) {
    people.isEmpty ? _rooms.remove(chat) : _rooms[chat] = (callId: callId, people: people);
    _watch();
    AppState.instance.changed();
  }

  Future<void> refresh() async {
    if (!Api.instance.loggedIn) return;
    final me = Api.instance.userId;
    try {
      final d = await Api.instance.request('GET', '/v1/voice');
      if (Api.instance.userId != me) return;
      final had = _rooms.isNotEmpty;
      _rooms
        ..clear()
        ..addAll({
          for (final r in (d['rooms'] as List? ?? const []).cast<Map>()) '${r['chat']}': (callId: '${r['callId']}', people: [for (final p in (r['people'] as List)) '$p']),
        });
      _watch();
      if (had || _rooms.isNotEmpty) AppState.instance.changed();
    } catch (_) {}
  }

  /// A phone that died never says it left: look again now and then, while something is shown.
  void _watch() {
    if (_rooms.isEmpty) {
      _look?.cancel();
      _look = null;
      return;
    }
    _look ??= Timer.periodic(const Duration(seconds: 90), (_) {
      final st = WidgetsBinding.instance.lifecycleState;
      if (Messenger.instance.active && (st == null || st == AppLifecycleState.resumed)) unawaited(refresh());
    });
  }

  /// Logged out, or another account.
  void clear() {
    _rooms.clear();
    _watch();
  }
}
