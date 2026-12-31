import 'package:baatly/data/models.dart';
import 'package:baatly/data/share_in.dart';
import 'package:baatly/screens/chat/chat_tools.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('each file goes into the chat as what it is', () {
    MsgKind k(String name, String mime) => SharedFile('/x', name, mime).kind;
    expect(k('a.jpg', 'image/jpeg'), MsgKind.image);
    expect(k('a.heic', 'image/heic'), MsgKind.image);
    expect(k('a.svg', 'image/svg+xml'), MsgKind.doc);
    expect(k('a.mp4', 'video/mp4'), MsgKind.video);
    expect(k('a.mp3', 'audio/mpeg'), MsgKind.voice);
    expect(k('a.pdf', 'application/pdf'), MsgKind.doc);
    expect(k('a.apk', 'application/vnd.android.package-archive'), MsgKind.doc);
    expect(k('notes.txt', 'text/plain'), MsgKind.doc);
    expect(k('a.png', ''), MsgKind.image);
  });

  test('what was shared arrives once; files that could not be read are counted', () async {
    const ch = MethodChannel('baatly/share');
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Map<String, Object?>? waiting = {'text': ' Look ', 'count': 2, 'more': false};
    m.setMockMethodCallHandler(ch, (c) async {
      if (c.method == 'take') {
        final w = waiting;
        waiting = null;
        return w;
      }
      return {'files': [{'path': '/c/0', 'name': 'a.pdf', 'mime': 'application/pdf'}], 'failed': 1};
    });
    final got = <SharedIn>[];
    await SharedIn.listen(got.add);
    await SharedIn.listen(got.add);
    expect(got.length, 1);
    expect(got.first.text, 'Look');
    final r = await got.first.files;
    expect([r.files.single.name, r.failed], ['a.pdf', 1]);
  });

  test('locked chats, requests and left groups are not offered', () {
    Chat c() => Chat(id: 'x', name: 'Neha', initials: 'N', colorIndex: 0, messages: []);
    expect(canSendTo(c()), true);
    expect(canSendTo(c()..locked = true), false);
    expect(canSendTo(c()..request = true), false);
    expect(canSendTo(c()..left = true), false);
  });
}
