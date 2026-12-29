import 'dart:io';

import 'package:baatly/data/models.dart';
import 'package:baatly/data/story_film.dart';
import 'package:baatly/screens/home/status_video.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

Duration s(num x) => Duration(milliseconds: (x * 1000).round());

void main() {
  test('The part of a film: what is left out at both ends', () {
    expect(StoryFilm.cut(s(0), s(90), s(90)), null);
    expect(StoryFilm.cut(s(0), s(180), s(300)), (0, 120));
    expect(StoryFilm.cut(s(20), s(200), s(300)), (20, 100));
  });

  test('Moving the ends: never over three minutes, never nothing', () {
    expect(FilmStrip.move(1, s(0), s(180), s(60), s(300)), (s(0), s(180)));
    expect(FilmStrip.move(-1, s(60), s(200), s(-60), s(300)), (s(20), s(200)));
    expect(FilmStrip.move(-1, s(0), s(10), s(50), s(300)), (s(9), s(10)));
    expect(FilmStrip.move(0, s(0), s(180), s(500), s(300)), (s(120), s(300)));
    expect(FilmStrip.move(0, s(0), s(20), s(5), s(20)), (s(0), s(20)));
    expect(FilmStrip.move(1, s(0), s(0.7), s(1), s(0.7)), (s(0), s(0.7)));
  });

  test('Where it was recorded is gone, and the rest of the file is as it was', () async {
    List<int> box(String t, List<int> b) => [0, 0, (b.length + 8) >> 8, (b.length + 8) & 255, ...t.codeUnits, ...b];
    final place = box('\u00A9xyz', [0, 18, 0x15, 0xC7, ...'+28.6139+077.2090/'.codeUnits]);
    final data = [...box('ftyp', 'isom'.codeUnits), ...box('mdat', '\u00A9xyz stays'.codeUnits), ...box('moov', [...box('mvhd', [1, 2, 3]), ...box('udta', place)])];
    final f = File('${Directory.systemTemp.createTempSync().path}/a.mp4')..writeAsBytesSync(data);
    expect(await StoryFilm.forgetPlace(f), true);
    final now = f.readAsBytesSync();
    expect(now.length, data.length);
    expect(String.fromCharCodes(now).contains('28.6139'), false);
    expect(now.sublist(0, data.length - place.length + 4), data.sublist(0, data.length - place.length + 4));
    expect(String.fromCharCodes(now.sublist(data.length - place.length + 4, data.length - place.length + 8)), 'free');
    expect(await StoryFilm.forgetPlace(f), false);
  });

  test('What came with a video story: only a real address and a sane size', () {
    expect(StoryFilm.read({'id': 'ab_1', 'k': 'x', 'size': 1000, 'cv': 2, 'cs': 8, 'dur': 5000, 'bad': 1}), {'id': 'ab_1', 'k': 'x', 'cv': 2, 'cs': 8, 'size': 1000, 'dur': 5000, 'w': 0, 'h': 0});
    expect(StoryFilm.read({'id': '../x', 'k': 'x', 'size': 1000}), null);
    expect(StoryFilm.read({'id': 'a', 'k': 'x', 'size': 9000000000}), null);
    expect(StoryFilm.read(null), null);
  });

  test('It is still a video after a restart', () {
    final st = StatusSlide.photo('/a.jpg', caption: 'Hi', remoteId: 'q')..video = {'id': 'm', 'k': 'k', 'size': 5, 'dur': 9000};
    final again = StatusSlide.fromJson(st.toJson());
    expect([again.isVideo, again.isPhoto, again.kindName, again.video!['dur']], [true, true, 'Video', 9000]);
  });

  test('Photos and videos picked together', () {
    final (p, v) = splitPicked([XFile('/a.jpg'), XFile('/b.mp4'), XFile('/c.MOV'), XFile('/d', mimeType: 'video/mp4')]);
    expect([p, v], [['/a.jpg'], ['/b.mp4', '/c.MOV', '/d']]);
  });

  testWidgets('Dragging the end makes it shorter', (tester) async {
    var from = s(0), to = s(180);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            child: StatefulBuilder(builder: (_, set) => FilmStrip(frames: const [], all: s(300), from: from, to: to, onChanged: (a, b, {required end}) => set(() => (from, to) = (a, b)))),
          ),
        ),
      ),
    ));
    expect(find.text('3:00'), findsOneWidget);
    final box = tester.getRect(find.byType(FilmStrip));
    await tester.dragFrom(Offset(box.left + 178, box.top + 20), const Offset(-60, 0));
    await tester.pump();
    expect(from, Duration.zero);
    expect(to.inSeconds, inInclusiveRange(115, 145));
  });
}
