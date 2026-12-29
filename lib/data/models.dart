import 'dart:convert';
import 'package:flutter/foundation.dart';

enum MsgStatus { sending, sent, delivered, read }

/// Saved by index: only ever append new kinds.
enum MsgKind { text, voice, image, doc, system, poll, location, contact, event, video, call, checklist, ledger, capsule, screen }

class Message {
  final String id;
  String text;
  final bool fromMe;
  final DateTime time;
  MsgStatus status;
  MsgKind kind;
  /// Groups: who sent it (BAATLY user id).
  String? from;
  /// Deleted for everyone.
  bool deleted = false;
  /// View once: already opened.
  bool opened = false;
  /// Groups: members who received / read my message.
  final Set<String> deliveredBy = {};
  final Set<String> readBy = {};
  /// Message info: when it was delivered / read ('d', 'r' for 1:1; 'd:<uid>', 'r:<uid>' in groups), ms.
  final Map<String, int> receiptAt = {};
  final int voiceSeconds;
  /// My reaction.
  String? reaction;
  /// Other people's reactions: BAATLY id -> emoji.
  final Map<String, String> reactions = {};
  bool get reacted => !deleted && (reaction != null || reactions.isNotEmpty);

  /// Under the bubble: up to three different emoji, plus the count when more than one person reacted.
  String get reactionLine {
    final all = [if (reaction != null) reaction!, ...reactions.values];
    return '${all.toSet().take(3).join()}${all.length > 1 ? ' ${all.length}' : ''}';
  }

  /// Real chats: we already told the sender this message was read.
  bool readSent;
  /// Disappearing messages: deleted from this phone after this time.
  DateTime? expiresAt;
  bool starred;
  /// Media (photo / voice / document): file on this phone, once available.
  String? mediaPath;
  /// Media details sent inside the encrypted message (id, key, name, size, thumb…).
  Map<String, dynamic>? media;
  /// Couldn't be sent and won't be by itself: why. Tapping it tries again.
  String? error;
  /// Upload/download in progress (not saved).
  bool busy = false;
  /// 0..1 while uploading/downloading, null when unknown. Only what shows it listens to
  /// this: redrawing the whole chat for every bit that arrives made it flicker.
  final transfer = ValueNotifier<double?>(null);
  double? get progress => transfer.value;
  set progress(double? v) => transfer.value = v;
  /// A big file that was stopped on the way: how much of it is here (or there), 0..1.
  double? have;
  /// In the download queue, not its turn yet (not saved).
  bool waiting = false;
  /// Deleted, and falling to dust right now (see Dust). Never saved.
  bool leaving = false;
  /// Sent to me as a spoiler and not tapped yet: shown nowhere but blurred in its chat.
  bool get hidden => !fromMe && media?['sp'] == true && media?['shown'] != true;
  /// It didn't get through at once: now it really is waiting (not saved).
  bool late = false;
  /// Stopped by a tap just now, so not a failure to report (not saved).
  bool stopped = false;
  /// Goes on where it was after a pause. Smaller files are quick and simply start again.
  bool get resumable => media?['cv'] == 2 || big;
  /// My own file, being sent in pieces (not saved).
  bool big = false;

  Message({
    required this.id,
    required this.text,
    required this.fromMe,
    required this.time,
    this.status = MsgStatus.read,
    this.kind = MsgKind.text,
    this.voiceSeconds = 0,
    this.reaction,
    this.readSent = false,
    this.expiresAt,
    this.starred = false,
    this.mediaPath,
    this.media,
  });

  /// The topic of the chat it belongs to (see [Topic]); null = none.
  String? topic;

  Map<String, dynamic> toJson() => {
        'id': id,
        't': text,
        'me': fromMe,
        'at': time.millisecondsSinceEpoch,
        's': status.index,
        if (reaction != null) 'r': reaction,
        if (reactions.isNotEmpty) 'rx': reactions,
        if (readSent) 'rs': true,
        if (expiresAt != null) 'x': expiresAt!.millisecondsSinceEpoch,
        if (starred) 'st': true,
        if (kind != MsgKind.text) 'k': kind.index,
        if (voiceSeconds > 0) 'vs': voiceSeconds,
        if (mediaPath != null) 'mp': mediaPath,
        if (media != null) 'md': media,
        if (from != null) 'f': from,
        if (deleted) 'dl': true,
        if (opened) 'op': true,
        if (deliveredBy.isNotEmpty) 'db': deliveredBy.toList(),
        if (readBy.isNotEmpty) 'rb': readBy.toList(),
        if (receiptAt.isNotEmpty) 'ra': receiptAt,
        if (topic != null) 'tpc': topic,
        if (error != null) 'er': error,
        if (have != null) 'hv': have,
      };

  /// Nothing in it at all: an instruction that an older BAATLY took for a message.
  bool get isEmpty => kind == MsgKind.text && text.trim().isEmpty && (media ?? const {}).isEmpty && !deleted;

  factory Message.fromJson(Map<String, dynamic> j) => _heal(_fromJson(j))
    ..topic = j['tpc'] as String?
    ..error = j['er'] as String?
    ..have = (j['hv'] as num?)?.toDouble()
    ..from = j['f'] as String?
    ..deleted = j['dl'] == true
    ..reactions.addAll({for (final e in ((j['rx'] as Map?) ?? {}).entries) e.key.toString(): e.value.toString()})
    ..opened = j['op'] == true
    ..deliveredBy.addAll([for (final x in (j['db'] as List? ?? [])) x.toString()])
    ..readBy.addAll([for (final x in (j['rb'] as List? ?? [])) x.toString()])
    ..receiptAt.addAll({for (final e in ((j['ra'] as Map?) ?? {}).entries) e.key.toString(): (e.value as num).toInt()});

  /// Contacts shared before 26 Dec 2026 arrived without their type and showed blank.
  static Message _heal(Message m) {
    if (m.kind == MsgKind.text && m.text.isEmpty && m.media?['phone'] is String && m.media?['name'] is String) m.kind = MsgKind.contact;
    return m;
  }

  static Message _fromJson(Map<String, dynamic> j) => Message(
        id: j['id'] as String,
        text: j['t'] as String? ?? '',
        fromMe: j['me'] == true,
        time: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
        status: MsgStatus.values[((j['s'] as int?) ?? 3).clamp(0, MsgStatus.values.length - 1)],
        reaction: j['r'] as String?,
        readSent: j['rs'] == true,
        expiresAt: j['x'] is int ? DateTime.fromMillisecondsSinceEpoch(j['x'] as int) : null,
        starred: j['st'] == true,
        kind: MsgKind.values[((j['k'] as int?) ?? 0).clamp(0, MsgKind.values.length - 1)],
        voiceSeconds: (j['vs'] as int?) ?? 0,
        mediaPath: j['mp'] as String?,
        media: (j['md'] as Map?)?.cast<String, dynamic>(),
      );
}

/// One of several conversations inside a chat ("Goa trip"). Everyone in the chat has the same ones.
class Topic {
  final String id;
  String name;
  int color;
  /// When its name was last changed (ms): the newest name wins.
  int at;
  /// Deleted: its messages stay in the chat, without a topic.
  bool gone;
  /// Not seen yet, on this phone.
  int unread;
  /// A branch: the message it grew from ('m' its id, 'u' who wrote it, 't' its words, 'a' when). Null: an ordinary topic.
  Map<String, dynamic>? from;
  Topic(this.id, this.name, this.color, {this.at = 0, this.gone = false, this.unread = 0, this.from});

  static const maxName = 30, max = 20, maxWords = 200;

  Map<String, dynamic> toJson() => {'i': id, 'n': name, 'c': color, if (at > 0) 'a': at, if (gone) 'g': true, if (unread > 0) 'u': unread, if (from != null) 'f': from};

  /// What travels with each message, so a phone that missed the news still knows the topic.
  /// Of a branch's origin not the words: that message may have been deleted since.
  Map<String, dynamic> get tag => {'i': id, 'n': name, 'c': color, if (from != null) 'f': {...from!}..remove('t')};

  static Topic? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['i'], name = '${j['n'] ?? ''}'.trim();
    if (id is! String || id.isEmpty || id.length > 40 || name.isEmpty) return null;
    int number(String k) => (j[k] as num?)?.toInt() ?? 0;
    final f = j['f'];
    final words = f is Map ? '${f['t'] ?? ''}' : '';
    return Topic(id, name.length > maxName ? name.substring(0, maxName) : name, number('c').abs(), at: number('a'), gone: j['g'] == true, unread: number('u'),
        from: f is Map && f['m'] is String ? {'m': f['m'], 'u': '${f['u'] ?? ''}', 't': words.length > maxWords ? words.substring(0, maxWords) : words, 'a': (f['a'] as num?)?.toInt() ?? 0} : null);
  }
}

class Chat {
  final String id;
  String name;
  String initials;
  final int colorIndex;
  final bool isGroup;
  String about;
  /// Real chats only: the other person's BAATLY user id and phone.
  final String? peerId;
  /// Real group chats: server group id, members and admins.
  final String? groupId;
  List<String> members = [];
  /// Members who chose how to appear in this group (Split Identity): id -> {n: name, v: photo version, p: photo path}.
  Map<String, Map<String, dynamic>> faces = {};
  Set<String> admins = {};
  /// I'm no longer in this group.
  bool left = false;
  /// Groups: who is typing right now.
  String? typingName;
  /// Groups: icon version we have.
  int photoVer = 0;
  /// Groups: description and settings ('all' | 'admins').
  String description = '';
  String editInfo = 'admins';
  String sendMessages = 'all';
  /// Slow mode: seconds a member waits between two messages. 0: off.
  int slow = 0;
  /// Just joined: the admins' welcome still has to be fetched.
  bool welcomeDue = false;
  /// 1:1: do they hide their last seen or online from me? Null: not asked yet (not saved).
  bool? hidesOnline;
  /// Pinned message (any chat).
  String? pinnedId;
  /// Hidden behind fingerprint in "Locked chats".
  bool locked = false;
  /// Their username, when they show me one.
  String username = '';
  /// They found me by my username and I haven't accepted yet.
  bool request = false;
  final List<Topic> topics = [];
  /// The topic on screen while this chat is open; null = All.
  String? openTopic;

  List<Topic> get liveTopics => [for (final t in topics) if (!t.gone) t];

  Topic? topicById(String? id) {
    if (id == null) return null;
    for (final t in topics) {
      if (t.id == id) return t.gone ? null : t;
    }
    return null;
  }

  /// A message came with this topic. Makes it if I don't have it yet.
  String? takeTopic(Object? tag) {
    final t = Topic.fromJson(tag);
    if (t == null) return null;
    if (!topics.any((x) => x.id == t.id)) {
      if (topics.length >= Topic.max * 5) return null;
      topics.add(Topic(t.id, t.name, t.color, from: t.from));
    } else if (t.from != null) {
      topics.firstWhere((x) => x.id == t.id).from ??= t.from;
    }
    return t.id;
  }

  /// In a branch: under All it stays out of the way.
  bool inBranch(Message m) => m.topic != null && topicById(m.topic)?.from != null;
  int get branchUnread => liveTopics.fold(0, (a, t) => t.from == null ? a : a + t.unread);
  /// Branches that grew from [m].
  List<Topic> branchesOf(Message m) => [for (final t in liveTopics) if (t.from?['m'] == m.id) t];

  /// New or renamed ('set'), deleted ('del'), or messages moved ('mv'; no 'i' = out of any topic).
  void applyTopic(Map<String, dynamic> c) {
    final id = c['i'] as String?;
    switch (c['op']) {
      case 'set':
        final t = Topic.fromJson(c);
        if (t == null || takeTopic(c) == null) return;
        final mine = topics.firstWhere((x) => x.id == t.id);
        if (t.at >= mine.at) {
          mine
            ..name = t.name
            ..color = t.color
            ..at = t.at;
        }
      case 'del':
        if (id == null) return;
        for (final t in topics) {
          if (t.id != id) continue;
          t.gone = true;
          t.unread = 0;
        }
        if (openTopic == id) openTopic = null;
      case 'mv':
        final to = id == null ? null : takeTopic(c);
        if (id != null && to == null) return;
        final ids = {for (final x in (c['m'] as List? ?? [])) '$x'};
        for (final m in messages) {
          if (ids.contains(m.id)) m.topic = to;
        }
    }
  }

  /// In "Favourites" (chats filter + quick calls).
  bool favourite = false;
  /// Own colour / wallpaper for just this chat (null = app theme).
  int? themePalette;
  int? themeWallpaper;

  /// Vanish mode is on when set: ids of the messages that were already there.
  /// Everything else is removed when it is turned off.
  List<String>? vanishKeep;
  /// "Stop sharing": I turned it on / they did. Nothing from here can be forwarded, copied or saved while either has.
  bool noShareMine = false, noShareTheirs = false;
  bool get noShare => noShareMine || noShareTheirs;
  int noShareAt = 0;

  /// They say [on] at [at] (server time). True: that is news.
  bool heardNoShare(bool on, int at) {
    if (at < noShareAt) return false;
    noShareAt = at;
    if (noShareTheirs == on) return false;
    noShareTheirs = on;
    return true;
  }
  /// How this chat's notifications look and sound. Null: like all others.
  NotifStyle? notif;
  /// Group members' tags: "CA" and its colour.
  Map<String, (String, int)> tags = {};
  String? themePhoto;
  /// Translate: show their messages in this language / send mine in this language (codes, null = off).
  String? autoTranslate;
  String? sendTranslate;
  /// My chat lists ("Family", "Office"…) this chat is in.
  Set<String> lists = {};
  /// Typed but not sent (shown as "Draft: …" in the chat list).
  String? draft;
  DateTime? draftAt;
  /// Sort time in the chat list: last message, or a newer draft.
  DateTime get sortTime {
    final t = last?.time ?? DateTime(0);
    final d = draftAt;
    return (draft != null && d != null && d.isAfter(t)) ? d : t;
  }
  String? phone;
  /// Real chats only: "online" / "last seen …" from the server.
  String? presence;
  /// Profile photo file on this phone (real chats).
  String? photo;
  /// Disappearing messages timer for this chat, seconds (0 = off).
  int disappear = 0;
  bool online;
  bool pinned;
  DateTime? mutedUntil; // null = not muted; year 9999 = always
  bool archived;
  bool typing = false;
  int unread;
  final List<Message> messages;

  Chat({
    required this.id,
    required this.name,
    required this.initials,
    required this.colorIndex,
    this.isGroup = false,
    this.about = '',
    this.online = false,
    this.pinned = false,
    bool muted = false,
    this.archived = false,
    this.unread = 0,
    this.peerId,
    this.phone,
    this.groupId,
    List<Message>? messages,
  })  : messages = messages ?? [],
        mutedUntil = muted ? DateTime(9999) : null;

  bool get muted => mutedUntil != null && DateTime.now().isBefore(mutedUntil!);
  bool get mutedForever => mutedUntil != null && mutedUntil!.year >= 9999;

  /// Deleted, and falling to dust right now. Never saved.
  bool leaving = false;

  Message? get last => messages.where((m) => !m.leaving).lastOrNull;

  bool get isReal => peerId != null || groupId != null || isBroadcast;
  /// Broadcast list: my messages go to each member in their own 1:1 chat.
  bool get isBroadcast => id.startsWith('bc_');
  /// "Notes (You)": private chat with yourself, never leaves this phone (except your backup).
  bool get isNotes => id == 'notes';
  bool get isRealGroup => groupId != null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'initials': initials,
        'color': colorIndex,
        'about': about,
        'peer': peerId,
        'phone': phone,
        if (username.isNotEmpty) 'un': username,
        if (request) 'rq': true,
        if (topics.isNotEmpty) 'tps': [for (final t in topics) t.toJson()],
        if (groupId != null) 'gid': groupId,
        if (isGroup) 'group': true,
        if (members.isNotEmpty) 'mem': members,
        if (faces.isNotEmpty) 'fc': faces,
        if (admins.isNotEmpty) 'adm': admins.toList(),
        if (left) 'left': true,
        if (photoVer > 0) 'pv': photoVer,
        if (description.isNotEmpty) 'desc': description,
        'ei': editInfo,
        'sm': sendMessages,
        if (slow > 0) 'slw': slow,
        if (welcomeDue) 'wdu': true,
        if (pinnedId != null) 'pin': pinnedId,
        if (favourite) 'fav': true,
        if (themePalette != null) 'tp': themePalette,
        if (themeWallpaper != null) 'tw': themeWallpaper,
        if (themePhoto != null) 'tph': themePhoto,
        if (vanishKeep != null) 'vk': vanishKeep,
        if (notif != null) 'nst': notif!.toJson(),
        if (noShareMine) 'ns1': true,
        if (noShareTheirs) 'ns2': true,
        if (noShareAt > 0) 'nsa': noShareAt,
        if (tags.isNotEmpty) 'tg': {for (final e in tags.entries) e.key: [e.value.$1, e.value.$2]},
        if (autoTranslate != null) 'atr': autoTranslate,
        if (sendTranslate != null) 'str': sendTranslate,
        if (lists.isNotEmpty) 'ls': lists.toList(),
        if (draft != null) 'dr': draft,
        if (draft != null && draftAt != null) 'dra': draftAt!.millisecondsSinceEpoch,
        if (locked) 'lk': true,
        'pinned': pinned,
        'archived': archived,
        'unread': unread,
        if (photo != null) 'photo': photo,
        if (disappear > 0) 'dis': disappear,
        if (mutedUntil != null) 'mute': mutedUntil!.millisecondsSinceEpoch,
        'msgs': [for (final m in messages) if (!m.leaving) m.toJson()],
      };

  factory Chat.fromJson(Map<String, dynamic> j) {
    final c = Chat(
      id: j['id'] as String,
      name: j['name'] as String? ?? '',
      initials: j['initials'] as String? ?? '?',
      colorIndex: j['color'] as int? ?? 0,
      about: j['about'] as String? ?? '',
      peerId: j['peer'] as String?,
      phone: j['phone'] as String?,
      groupId: j['gid'] as String?,
      isGroup: j['group'] == true,
      pinned: j['pinned'] == true,
      archived: j['archived'] == true,
      unread: j['unread'] as int? ?? 0,
      messages: [for (final m in (j['msgs'] as List? ?? [])) Message.fromJson(m as Map<String, dynamic>)].where((m) => !m.isEmpty).toList(),
    );
    c.photo = j['photo'] as String?;
    c.members = [for (final x in (j['mem'] as List? ?? [])) x.toString()];
    c.faces = {for (final e in (j['fc'] as Map? ?? {}).entries) '${e.key}': (e.value as Map).cast<String, dynamic>()};
    c.admins = {for (final x in (j['adm'] as List? ?? [])) x.toString()};
    c.left = j['left'] == true;
    c.photoVer = (j['pv'] as int?) ?? 0;
    c.description = j['desc'] as String? ?? '';
    c.editInfo = j['ei'] as String? ?? 'admins';
    c.sendMessages = j['sm'] as String? ?? 'all';
    c.slow = (j['slw'] as num?)?.toInt() ?? 0;
    c.welcomeDue = j['wdu'] == true;
    c.pinnedId = j['pin'] as String?;
    c.locked = j['lk'] == true;
    c.username = j['un'] as String? ?? '';
    c.request = j['rq'] == true;
    c.topics.addAll([for (final x in (j['tps'] as List? ?? [])) Topic.fromJson(x)].whereType<Topic>());
    // Until build 143 the colour and the photo shared one name, and the chat couldn't be read back.
    final tp = j['tp'];
    c.themePalette = tp is int ? tp : null;
    c.themeWallpaper = j['tw'] as int?;
    c.themePhoto = j['tph'] as String? ?? (tp is String ? tp : null);
    c.vanishKeep = (j['vk'] as List?)?.cast<String>();
    c.notif = NotifStyle.fromJson(j['nst']);
    c.noShareMine = j['ns1'] == true;
    c.noShareTheirs = j['ns2'] == true;
    c.noShareAt = (j['nsa'] as num?)?.toInt() ?? 0;
    c.tags = {for (final e in (j['tg'] as Map? ?? {}).entries) '${e.key}': ('${(e.value as List)[0]}', (e.value[1] as num).toInt())};
    c.autoTranslate = j['atr'] as String?;
    c.sendTranslate = j['str'] as String?;
    c.lists = {for (final x in (j['ls'] as List? ?? [])) x.toString()};
    c.draft = j['dr'] as String?;
    if (j['dra'] is int) c.draftAt = DateTime.fromMillisecondsSinceEpoch(j['dra'] as int);
    c.favourite = j['fav'] == true;
    c.disappear = (j['dis'] as int?) ?? 0;
    final mute = j['mute'] as int?;
    if (mute != null) c.mutedUntil = DateTime.fromMillisecondsSinceEpoch(mute);
    return c;
  }
}

enum CallKind { incoming, outgoing, missed }

class CallLog {
  final String name;
  final String initials;
  final int colorIndex;
  final CallKind kind;
  final bool video;
  final String when;
  /// Real calls: who, so you can call back.
  final String? peerId;
  final DateTime? at;
  /// Server call id (to avoid logging the same call twice).
  final String? callId;
  CallLog(this.name, this.initials, this.colorIndex, this.kind, this.video, this.when, {this.peerId, this.at, this.callId});

  Map<String, dynamic> toJson() => {
        'n': name,
        'i': initials,
        'c': colorIndex,
        'k': kind.index,
        'v': video,
        'w': when,
        if (peerId != null) 'p': peerId,
        if (at != null) 'a': at!.millisecondsSinceEpoch,
        if (callId != null) 'id': callId,
      };
  factory CallLog.fromJson(Map<String, dynamic> j) => CallLog(
        j['n'] as String? ?? '',
        j['i'] as String? ?? '#',
        j['c'] as int? ?? 0,
        CallKind.values[((j['k'] as int?) ?? 0).clamp(0, CallKind.values.length - 1)],
        j['v'] == true,
        j['w'] as String? ?? '',
        peerId: j['p'] as String?,
        at: j['a'] is int ? DateTime.fromMillisecondsSinceEpoch(j['a'] as int) : null,
        callId: j['id'] as String?,
      );
}

/// One page of a status: either text on a colour, or a photo with caption.
class StatusSlide {
  final String? text;
  final String? imagePath;
  final String? caption;
  final int bg;
  final DateTime at;

  /// Server id once uploaded (real statuses).
  String? remoteId;
  /// Song / audio clip on the status: {start, dur (ms), name, id?, k?}.
  Map<String, dynamic>? audio;
  String? audioPath;
  /// A video story: [imagePath] is its first picture. {id, k, size, dur (ms), w, h}; before it is sent also which part.
  Map<String, dynamic>? video;
  String? videoPath;
  bool get isVideo => video != null;
  /// How far a film is on its way, 0..1.
  final progress = ValueNotifier<double?>(null);
  String get kindName => isVideo ? 'Video' : 'Photo';
  /// Own updates: people to tell in their chat once it is posted.
  Set<String> mentions = {};
  bool uploading = false;
  bool failed = false;
  int views = 0;
  bool seen = false;
  /// Own updates: who viewed it (user id -> time, ms).
  final Map<String, int> viewerAt = {};
  int get viewCount => viewerAt.length > views ? viewerAt.length : views;
  /// Own updates: who liked it, who put it in their own story.
  int likes = 0;
  final Set<String> likedBy = {};
  final Set<String> resharedBy = {};
  /// Someone else's: I like it / they mentioned me / they let me put it in mine.
  bool liked = false;
  bool mentionsMe = false;
  bool canReshare = false;
  /// "Reshared from mention", and the story it comes from (while posting it).
  bool reshared = false;
  String? reshareOf;

  StatusSlide.text(this.text, this.bg, {DateTime? at, this.remoteId})
      : imagePath = null,
        caption = null,
        at = at ?? DateTime.now();
  StatusSlide.photo(this.imagePath, {this.caption, DateTime? at, this.remoteId})
      : text = null,
        bg = 0xFF000000,
        at = at ?? DateTime.now();
  bool get isPhoto => imagePath != null;

  /// Kept on this phone, so stories are there the moment BAATLY opens.
  Map<String, dynamic> toJson() => {
        'id': remoteId,
        'at': at.millisecondsSinceEpoch,
        if (isPhoto) 'p': imagePath else ...{'t': text, 'bg': bg},
        if ((caption ?? '').isNotEmpty) 'c': caption,
        if (audio != null) 'au': audio,
        if (isVideo) 'vi': video,
        if (reshared) 'rs': true,
        if (liked) 'l': true,
        if (mentionsMe) 'm': true,
        if (canReshare) 'cr': true,
        if (views > 0) 'v': views,
        if (likes > 0) 'ls': likes,
        if (seen) 's': true,
      };

  static StatusSlide fromJson(Map<String, dynamic> j) {
    final at = DateTime.fromMillisecondsSinceEpoch(j['at'] as int);
    final id = j['id'] as String?;
    final st = j['p'] is String ? StatusSlide.photo(j['p'] as String, caption: j['c'] as String?, at: at, remoteId: id) : StatusSlide.text(j['t'] as String? ?? '', (j['bg'] as int?) ?? 0xFFC8553D, at: at, remoteId: id);
    return st
      ..audio = (j['au'] as Map?)?.cast<String, dynamic>()
      ..video = (j['vi'] as Map?)?.cast<String, dynamic>()
      ..reshared = j['rs'] == true
      ..liked = j['l'] == true
      ..mentionsMe = j['m'] == true
      ..canReshare = j['cr'] == true
      ..views = (j['v'] as int?) ?? 0
      ..likes = (j['ls'] as int?) ?? 0
      ..seen = j['s'] == true;
  }
}

class StatusItem {
  final String name;
  final String initials;
  final int colorIndex;
  final String when;
  final List<StatusSlide> slides;
  bool seen;
  /// Real statuses: the owner's BAATLY id.
  final String? ownerId;
  StatusItem(this.name, this.initials, this.colorIndex, this.when, this.slides, {this.seen = false, this.ownerId});
}

/// Notification style of one chat.
class NotifStyle {
  /// -1: no panel. Otherwise one of [colors].
  final int color;
  /// '' none, 'b' Baatu, 'l' Lyra, 'd' both.
  final String who;
  final int vibration, sound;
  final bool hideName;
  const NotifStyle({this.color = -1, this.who = '', this.vibration = 0, this.sound = 0, this.hideName = false});

  static const colors = [0xFFC8553D, 0xFF2F6F8F, 0xFF2E7D55, 0xFF7A4E9E, 0xFFB83E74, 0xFFA66A12];
  static const vibrations = <(String, List<int>?)>[('Default', null), ('Heartbeat', [0, 60, 110, 60, 500, 60, 110, 60]), ('Double', [0, 180, 140, 180]), ('Long', [0, 900])];
  /// Name, and the file in the app ('' = the phone's own sound).
  static const sounds = [('Default', ''), ('Chime', 'bb_chime'), ('Soft bell', 'bb_bell'), ('Drop', 'bb_drop')];

  bool get panel => color >= 0 || who.isNotEmpty;
  int get ink => colors[color < 0 ? 0 : color];
  bool get plain => !panel && vibration == 0 && sound == 0 && !hideName;

  NotifStyle copyWith({int? color, String? who, int? vibration, int? sound, bool? hideName}) =>
      NotifStyle(color: color ?? this.color, who: who ?? this.who, vibration: vibration ?? this.vibration, sound: sound ?? this.sound, hideName: hideName ?? this.hideName);

  Map<String, dynamic> toJson() => {'c': color, if (who.isNotEmpty) 'w': who, if (vibration > 0) 'v': vibration, if (sound > 0) 's': sound, if (hideName) 'h': true};

  static NotifStyle? decode(String? s) {
    if (s == null) return null;
    try {
      return fromJson(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  static NotifStyle? fromJson(Object? j) {
    if (j is! Map) return null;
    int at(String k, int from, int to) => ((j[k] as num?)?.toInt() ?? from).clamp(from, to);
    final w = j['w'];
    return NotifStyle(color: at('c', -1, colors.length - 1), who: const {'b', 'l', 'd'}.contains(w) ? w as String : '', vibration: at('v', 0, vibrations.length - 1), sound: at('s', 0, sounds.length - 1), hideName: j['h'] == true);
  }
}
