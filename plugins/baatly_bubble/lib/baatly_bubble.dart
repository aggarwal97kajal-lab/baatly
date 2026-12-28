import 'package:flutter/services.dart';

/// Folders the person let BAATLY look in. Safe anywhere: without Android nothing happens.
class PickedFolders {
  static const _ch = MethodChannel('baatly/folders');

  static Future<T?> _call<T>(String m, [Object? a]) async {
    try {
      return await _ch.invokeMethod<T>(m, a);
    } catch (_) {
      return null;
    }
  }

  /// Android's folder picker. Null: nothing chosen.
  static Future<({String uri, String name})?> pick() async {
    final m = await _call<Map<Object?, Object?>>('pick');
    return m == null ? null : (uri: '${m['uri']}', name: '${m['name']}');
  }

  /// The documents in it, also in folders inside it. Null: BAATLY may no longer look there.
  static Future<List<({String uri, String name, int size, int at})>?> list(String folder) async {
    final l = await _call<List<Object?>>('list', folder);
    return l == null
        ? null
        : [for (final x in l.cast<Map<Object?, Object?>>()) (uri: '${x['uri']}', name: '${x['name']}', size: (x['size'] as num?)?.toInt() ?? 0, at: (x['at'] as num?)?.toInt() ?? 0)];
  }

  static Future<String?> copy(String uri, String to) => _call<String>('copy', {'uri': uri, 'to': to});

  /// The first page of a PDF as a picture.
  static Future<String?> page(String pdf, String to) => _call<String>('page', {'pdf': pdf, 'to': to});
  static Future<void> forget(String folder) => _call<void>('forget', folder);
}

/// The bubbles drawn by Android on top of other apps. Every call is safe
/// anywhere: without the permission, or in tests, nothing happens.
class BaatlyBubble {
  static const _ch = MethodChannel('baatly/bubble');

  static Future<T?> _call<T>(String m, [Object? a]) async {
    try {
      return await _ch.invokeMethod<T>(m, a);
    } catch (_) {
      return null;
    }
  }

  /// This isolate answers when someone reads or replies in a bubble.
  /// [reply] gives the message's id, or null when it couldn't be sent.
  static Future<void> listen({
    required Future<List<Map<String, Object?>>> Function(String payload) history,
    required Future<String?> Function(String payload, String text) reply,
    required Future<void> Function(String payload) read,
    required Future<Map<String, int>> Function(String payload) ticks,
  }) async {
    _ch.setMethodCallHandler((c) async {
      final a = (c.arguments as Map).cast<String, Object?>();
      final p = a['payload'] as String;
      switch (c.method) {
        case 'history':
          return history(p);
        case 'reply':
          return reply(p, a['text'] as String);
        case 'ticks':
          return ticks(p);
        case 'read':
          await read(p);
      }
      return null;
    });
    await _call<void>('ready');
  }

  static Future<bool> allowed() async => await _call<bool>('allowed') ?? false;
  static Future<void> ask() => _call<void>('ask');
  static Future<void> appInfo() => _call<void>('appInfo');

  /// 'shown', 'open' (that chat is open in the bubble right now) or 'no'.
  static Future<String> show(Map<String, Object?> chat) async => await _call<String>('show', chat) ?? 'no';
  static Future<void> clear(String key) => _call<void>('clear', key);
  static Future<void> clearAll() => _call<void>('clearAll');

  /// Gives the notification [look] names (its id) a coloured panel, a face and a moving Baatu or Lyra.
  static Future<bool> dress(Map<String, Object?> look) async => await _call<bool>('dress', look) ?? false;

  /// Plays a notification sound ('' = the phone's own) and/or a vibration pattern once.
  static Future<void> tryOut({String? sound, List<int>? vibration}) => _call<void>('tryOut', {'sound': sound, 'vibration': vibration});

  /// A notification's own vibration. Not on silent, not in Do Not Disturb.
  static Future<void> buzz({required String channel, required List<int> vibration}) => _call<void>('buzz', {'channel': channel, 'vibration': vibration});

  /// Null when a notification on [channel] can be heard. Otherwise why not: 'off', 'silent', 'dnd', 'volume' or 'muted'.
  static Future<String?> heard(String channel) => _call<String>('heard', channel);

  /// Android's version as a number: 36 is Android 16.
  static Future<int> sdk() async => await _call<int>('sdk') ?? 0;

  /// The phone's own settings of [channel].
  static Future<void> channelSettings(String channel) => _call<void>('channel', channel);

  /// A message in the bubble of [key] was deleted for everyone.
  static Future<void> gone(String key, String id) => _call<void>('gone', {'key': key, 'id': id});

  /// The chat to open in the app, after "open" or "call" in a bubble.
  static Future<({String chat, bool call})?> takeOpen() async {
    final m = await _call<Map<Object?, Object?>>('takeOpen');
    return m == null ? null : (chat: m['chat'] as String, call: m['call'] == true);
  }
}
