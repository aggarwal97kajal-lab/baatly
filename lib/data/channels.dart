import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'media.dart';
import 'messenger.dart';
import 'models.dart';

/// What a channel can be about. The server knows the same ids (topics.ts).
const channelTopics = {
  'travel': 'Travel',
  'food': 'Food',
  'photography': 'Photography',
  'news': 'News',
  'sports': 'Sports',
  'movies': 'Movies and TV',
  'music': 'Music',
  'tech': 'Tech',
  'business': 'Business',
  'education': 'Education',
  'health': 'Health',
  'comedy': 'Comedy',
  'faith': 'Faith',
  'style': 'Style',
};

class Channel {
  final String id;
  String name;
  String description;
  int followers;
  DateTime? lastPost;
  String lastText;
  bool mine;
  bool following;
  /// What it is about, see [channelTopics]. '' or 'other': not known.
  String topic;
  Channel.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String? ?? '',
        description = j['description'] as String? ?? '',
        followers = (j['followers'] as num?)?.toInt() ?? 0,
        lastPost = (j['lastPost'] as num?) == null || (j['lastPost'] as num) == 0 ? null : DateTime.fromMillisecondsSinceEpoch((j['lastPost'] as num).toInt()),
        lastText = j['lastText'] as String? ?? '',
        mine = j['mine'] == true,
        following = j['following'] == true,
        topic = j['topic'] as String? ?? '';
}

class ChannelPost {
  final String id;
  final String text;
  final Map<String, dynamic>? media;
  final DateTime at;
  List<({String e, int n, bool mine})> reactions;
  /// My own post on its way: shown at once, sent in the background. Null once the server has it.
  Message? going;
  bool failed = false;
  /// Its photo on this phone, so it isn't fetched again.
  String? localPhoto;
  bool leaving = false;
  ChannelPost.mine(this.id, this.text, {this.media, this.localPhoto, this.going}) : at = DateTime.now(), reactions = const [];
  ChannelPost.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        text = j['text'] as String? ?? '',
        media = (j['media'] as Map?)?.cast<String, dynamic>(),
        at = DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
        reactions = [
          for (final r in (j['reactions'] as List? ?? []))
            (e: (r as Map)['e'] as String, n: (r['n'] as num).toInt(), mine: r['mine'] == true),
        ];
}

/// Channels I follow / own. Posts are public (not end-to-end encrypted), like WhatsApp channels.
class ChannelService extends ChangeNotifier {
  ChannelService._();
  static final instance = ChannelService._();

  List<Channel> mine = [];
  final Map<String, int> _seen = {};
  bool loaded = false;

  int unread(Channel c) {
    final lp = c.lastPost?.millisecondsSinceEpoch ?? 0;
    return lp > (_seen[c.id] ?? 0) && !c.mine ? 1 : 0;
  }

  Future<void> refresh() async {
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys().where((k) => k.startsWith('ch_seen_'))) {
        _seen[k.substring(8)] = p.getInt(k) ?? 0;
      }
      final d = await Api.instance.request('GET', '/v1/channels/mine');
      mine = [for (final x in (d['channels'] as List? ?? [])) Channel.fromJson((x as Map).cast<String, dynamic>())];
      loaded = true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> markSeen(String id) async {
    final t = DateTime.now().millisecondsSinceEpoch;
    _seen[id] = t;
    final p = await SharedPreferences.getInstance();
    await p.setInt('ch_seen_$id', t);
    notifyListeners();
  }

  Timer? _soon;
  final _postListeners = <String, VoidCallback>{};
  final _sentListeners = <String, void Function(ChannelPost)>{};
  void listen(String id, VoidCallback f, {void Function(ChannelPost)? onSent}) {
    _postListeners[id] = f;
    if (onSent != null) _sentListeners[id] = onSent;
  }

  void unlisten(String id) {
    _postListeners.remove(id);
    _sentListeners.remove(id);
  }

  void onNewPost(String channelId) {
    _postListeners[channelId]?.call();
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 2), refresh);
  }

  /// One page of channels, and whether there are more.
  Future<(List<Channel>, bool)> explore(String q, int page) async {
    final d = await Api.instance.request('GET', '/v1/channels/explore?page=$page&q=${Uri.encodeQueryComponent(q)}');
    return ([for (final x in (d['channels'] as List? ?? [])) Channel.fromJson((x as Map).cast<String, dynamic>())], d['more'] == true);
  }

  /// Channels like [of], or like the ones I follow, maybe about one [topic]; and two of mine that led to them.
  Future<(List<Channel>, List<String>)> similar({String? of, String? topic}) async {
    final q = [if (of != null) 'of=$of', if (topic != null) 'topic=$topic'].join('&');
    final d = await Api.instance.request('GET', '/v1/channels/similar${q.isEmpty ? '' : '?$q'}');
    return ([for (final x in (d['channels'] as List? ?? [])) Channel.fromJson((x as Map).cast<String, dynamic>())], [for (final x in (d['because'] as List? ?? [])) '$x']);
  }

  static const pageSize = 50;

  /// The newest posts, or the ones older than [before].
  Future<(Channel, List<ChannelPost>)> open(String id, {DateTime? before}) async {
    final d = await Api.instance.request('GET', '/v1/channels/$id${before == null ? '' : '?before=${before.millisecondsSinceEpoch}'}');
    return (
      Channel.fromJson((d['channel'] as Map).cast<String, dynamic>()),
      [for (final x in (d['posts'] as List? ?? [])) ChannelPost.fromJson((x as Map).cast<String, dynamic>())],
    );
  }

  Future<Channel> create(String name, String description, {String? topic}) async {
    final d = await Api.instance.request('POST', '/v1/channels', {'name': name, 'description': description, if (topic != null) 'topic': topic});
    final c = Channel.fromJson((d['channel'] as Map).cast<String, dynamic>());
    await refresh();
    return c;
  }

  Future<void> follow(String id, bool on) async {
    await Api.instance.request(on ? 'POST' : 'DELETE', '/v1/channels/$id/follow');
    await refresh();
  }

  /// My posts that are not on the server yet, by channel, newest first. They go on being sent
  /// when the channel is closed.
  final waiting = <String, List<ChannelPost>>{};
  final _line = <String, Future<void>>{};

  /// Shows the post at once and sends it in the background, one after another.
  void post(String id, String text, {String? photo, int? width, int? height}) {
    final nr = 'mine-${DateTime.now().microsecondsSinceEpoch}';
    final p = ChannelPost.mine(
      nr,
      text,
      localPhoto: photo,
      media: photo == null ? null : {'w': width ?? 4, 'h': height ?? 3},
      going: Message(id: nr, text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.image, mediaPath: photo, media: photo == null ? null : {'type': 'image', 'name': photo.split('/').last, 'mime': MediaFiles.mime(photo)})..busy = photo != null,
    );
    (waiting[id] ??= []).insert(0, p);
    notifyListeners();
    retry(id, p);
  }

  void retry(String id, ChannelPost p) {
    p.failed = false;
    notifyListeners();
    _line[id] = (_line[id] ?? Future.value()).then((_) => _send(id, p));
  }

  void drop(String id, ChannelPost p) {
    waiting[id]?.remove(p);
    notifyListeners();
  }

  Future<void> _send(String id, ChannelPost p) async {
    if (waiting[id]?.contains(p) != true) return; // deleted meanwhile
    final m = p.going!;
    try {
      if (p.localPhoto != null && m.media?['id'] == null) await Messenger.instance.uploadForChannel(m);
      final d = await Api.instance.request('POST', '/v1/channels/$id/posts', {'text': p.text, if (p.localPhoto != null) 'media': m.media});
      final real = ChannelPost.fromJson((d['post'] as Map).cast<String, dynamic>())..localPhoto = p.localPhoto;
      if (p.localPhoto != null) {
        // Where the post looks for its photo: mine never has to be downloaded.
        final ext = MediaFiles.ext('${m.media?['name'] ?? ''}');
        try {
          await File(p.localPhoto!).copy('${(await MediaFiles.dir()).path}/ch-${real.id}${ext.isEmpty ? '' : '.$ext'}');
        } catch (_) {}
      }
      waiting[id]?.remove(p);
      _sentListeners[id]?.call(real);
      notifyListeners();
      unawaited(refresh());
    } catch (_) {
      p.failed = true;
      notifyListeners();
    }
  }

  Future<void> deletePost(String id, String postId) => Api.instance.request('DELETE', '/v1/channels/$id/posts/$postId');

  Future<void> react(String id, String postId, String? emoji) => Api.instance.request('POST', '/v1/channels/$id/posts/$postId/react', {'emoji': emoji});

  Future<void> delete(String id) async {
    await Api.instance.request('DELETE', '/v1/channels/$id');
    await refresh();
  }
}
