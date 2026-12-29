import 'package:baatly/data/models.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Message m({MsgKind kind = MsgKind.text, Map<String, dynamic>? md, MsgStatus s = MsgStatus.sending, DateTime? at}) => Message(id: 'a', text: 'x', fromMe: true, time: at ?? DateTime.now(), kind: kind, status: s, media: md);

  test('with internet a message has its tick at once', () {
    expect(tickOf(m()), MsgStatus.sent);
    expect(tickOf(m(kind: MsgKind.image, md: {'stk': true, 'bs': 'x'})), MsgStatus.sent);
    expect(tickOf(m(s: MsgStatus.read)), MsgStatus.read);
  });

  test('the clock is for what really waits', () {
    expect(tickOf(m()..late = true), MsgStatus.sending);
    expect(tickOf(m(at: DateTime.now().subtract(const Duration(minutes: 3)))), MsgStatus.sending);
    // A photo on its way up, and one that can still be taken back.
    expect(tickOf(m(kind: MsgKind.image, md: {'type': 'image'})), MsgStatus.sending);
    expect(tickOf(m(md: {'un': 1})), MsgStatus.sending);
  });

  test('A read tick looks blue on every bubble', () {
    for (final (c, want) in [(0xFFC8553D, 0xFF4FC3FF), (0xFFFFFFFF, 0xFF1677D8), (0xFF1F5FBF, 0xFF9FDCFF)]) {
      expect(readTickOn(Color(c)), Color(want));
    }
  });
}
