/// Why someone is calling: what about, about how long, and how important they find it.
class CallAbout {
  final String reason;
  /// Minutes. 0: not said.
  final int minutes;
  /// 0 normal, 1 important, 2 urgent.
  final int priority;
  const CallAbout({this.reason = '', this.minutes = 0, this.priority = 0});

  static const most = 120;
  static const priorities = ['Normal', 'Important', 'Urgent'];

  bool get isEmpty => reason.isEmpty && minutes == 0 && priority == 0;
  String get howLong => minutes == 0 ? '' : 'About $minutes minute${minutes == 1 ? '' : 's'}';

  /// "About 2 minutes, important"
  String get details {
    final p = priority == 0 ? '' : priorities[priority].toLowerCase();
    if (minutes == 0) return priority == 0 ? '' : priorities[priority];
    return p.isEmpty ? howLong : '$howLong, $p';
  }

  Map<String, dynamic> toJson() => {if (reason.isNotEmpty) 'r': reason, if (minutes > 0) 'm': minutes, if (priority > 0) 'p': priority};

  static CallAbout? fromJson(Object? j) {
    if (j is! Map) return null;
    final r = '${j['r'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    int n(String k, int max) => ((j[k] is num ? j[k] as num : 0).toInt()).clamp(0, max);
    final a = CallAbout(reason: r.length > most ? r.substring(0, most) : r, minutes: n('m', 600), priority: n('p', 2));
    return a.isEmpty ? null : a;
  }
}
