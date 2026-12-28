import 'models.dart';

/// Messages the chat answers with a little scene.
enum Living {
  miss(5000),
  night(4600),
  congrats(4600),
  sorry(4800),
  love(4600),
  birthday(5400),
  chai(5000);

  final int ms;
  const Living(this.ms);
}

/// Living messages: when is one, and which. Decided on the phone from the words alone.
class LivingMessages {
  LivingMessages._();

  // The whole message has to be this; "Sorry, I'm in a meeting" is only a message.
  static const _say = <Living, List<String>>{
    Living.miss: ['i miss you', 'miss you', 'miss u', 'i miss u', 'imy', 'missing you', 'i am missing you', 'im missing you', 'miss you too', 'i miss you too', 'yaad aa rahi hai', 'teri yaad aa rahi hai', 'tumhari yaad aa rahi hai', 'aapki yaad aa rahi hai', 'bahut yaad aa rahi hai', 'याद आ रही है', 'तुम्हारी याद आ रही है', 'तेरी याद आ रही है', 'आपकी याद आ रही है'],
    Living.night: ['good night', 'goodnight', 'gn', 'gud night', 'gudnight', 'good nite', 'sweet dreams', 'good night sweet dreams', 'shubh ratri', 'shubhratri', 'shubh raatri', 'so jao', 'शुभ रात्रि', 'गुड नाइट', 'सो जाओ'],
    Living.congrats: ['congratulations', 'congrats', 'congratulation', 'many congratulations', 'congratulations to you', 'badhai ho', 'badhaai ho', 'badhai', 'bahut badhai', 'bahut bahut badhai', 'bahut badhai ho', 'bahut bahut badhai ho', 'bahut bahut mubarak', 'bahut bahut mubarak ho', 'mubarak ho', 'mubarak', 'bahut mubarak', 'बधाई हो', 'बधाई', 'बहुत बधाई', 'बहुत बहुत बधाई', 'मुबारक हो', 'मुबारक'],
    Living.sorry: ['sorry', 'i am sorry', 'im sorry', 'i m sorry', 'sorry yaar', 'sorry na', 'so sorry', 'i am so sorry', 'im so sorry', 'really sorry', 'very sorry', 'maaf karna', 'maaf kar do', 'maaf kardo', 'maaf karo', 'mujhe maaf karna', 'mujhe maaf kar do', 'mujhe maaf kardo', 'माफ करना', 'माफ़ करना', 'माफ कर दो', 'माफ़ कर दो', 'मुझे माफ कर दो', 'मुझे माफ़ कर दो', 'सॉरी'],
    Living.love: ['i love you', 'love you', 'love u', 'i love u', 'ily', 'i luv you', 'luv you', 'luv u', 'love you too', 'love u too', 'i love you too', 'i love you so much', 'love you so much', 'main tumse pyar karta hoon', 'main tumse pyar karta hu', 'main tumse pyar karti hoon', 'main tumse pyar karti hu', 'tumse pyar hai', 'आई लव यू', 'मैं तुमसे प्यार करता हूँ', 'मैं तुमसे प्यार करती हूँ', 'मैं तुमसे प्यार करता हूं', 'मैं तुमसे प्यार करती हूं'],
    Living.birthday: ['happy birthday', 'happy bday', 'hbd', 'happy birthday to you', 'happy b day', 'many many happy returns of the day', 'janamdin mubarak', 'janamdin mubarak ho', 'janmdin mubarak', 'janmdin mubarak ho', 'janamdin ki shubhkamnaye', 'janmdin ki shubhkamnaye', 'जन्मदिन मुबारक', 'जन्मदिन मुबारक हो', 'जन्मदिन की शुभकामनाएं', 'हैप्पी बर्थडे'],
    Living.chai: ['chai piyoge', 'chai piyogi', 'chai pioge', 'chai piogi', 'chai peeyoge', 'chai peeni hai', 'chai pini hai', 'chai pine chale', 'chai peene chale', 'chai pine chalein', 'chai peene chalein', 'chai piyenge', 'chai pilo', 'chai pi lo', 'chai ho jaye', 'ek chai ho jaye', 'chai', 'chai time', 'chalo chai peete hain', 'tea', 'want some tea', 'चाय पियोगे', 'चाय पियोगी', 'चाय पीनी है', 'चाय पीने चलें', 'चाय हो जाए', 'चाय'],
  };

  static String _squeeze(String s) => s.replaceAllMapped(RegExp(r'(.)\1+', unicode: true), (m) => m[1]!);
  static final Map<String, Living> _known = {for (final e in _say.entries) for (final p in e.value) _squeeze(p): e.key};

  // Who it is said to doesn't change what it is: "Good night jaan".
  static final _to = RegExp('\\s+(?:${const ['yaar', 'yar', 'jaan', 'jaanu', 'janu', 'baby', 'babu', 'babe', 'bhai', 'bro', 'didi', 'dear', 'sweetheart', 'mummy', 'mumma', 'mom', 'maa', 'papa', 'dad', 'dost', 'sir', 'ji', 'na', 'sona', 'shona', 'all', 'everyone', 'guys', 'sabko', 'यार', 'जान', 'भाई', 'जी'].map(_squeeze).join('|')})\$');

  /// Which scene [text] calls for. Null: none.
  static Living? of(String text) {
    if (text.isEmpty || text.length > 80) return null;
    // Letters only: "I miss youuu!! ❤️" is "i miss you".
    var s = text.toLowerCase().replaceAll(RegExp('[\'’\uFE0E\uFE0F\u200D]'), '').replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ').trim();
    if (s.isEmpty) return null;
    s = _squeeze(s);
    for (var i = 0; i < 3; i++) {
      final hit = _known[s];
      if (hit != null) return hit;
      final less = s.replaceFirst(_to, '');
      if (less == s) return null;
      s = less;
    }
    return null;
  }

  /// The newest message in [shown] whose scene hasn't played on this phone, if it is still fresh. Everything before it counts as played.
  static (Message, Living)? next(Iterable<Message> shown, DateTime now) {
    final last = shown.toList().reversed.where((m) => m.kind != MsgKind.system).take(12);
    for (final m in last) {
      if (m.deleted || m.leaving || m.kind != MsgKind.text || m.media?['un'] != null || m.media?['sched'] != null || m.media?['fw'] == true) continue;
      if (m.media?['lv'] == 1) return null;
      final l = of(m.text);
      if (l == null) continue;
      final age = now.difference(m.time);
      if (age > (m.fromMe ? const Duration(seconds: 40) : const Duration(hours: 12))) return null;
      (m.media ??= <String, dynamic>{})['lv'] = 1;
      return (m, l);
    }
    return null;
  }
}
