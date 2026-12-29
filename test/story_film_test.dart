import 'dart:io';

import 'package:baatly/data/models.dart';
import 'package:baatly/data/story_film.dart';
import 'package:baatly/screens/home/status_tab.dart';
import 'package:baatly/screens/home/status_video.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// A player whose films last as long as their name says ("12.mp4").
class FakeFilms extends VideoPlayerPlatform {
  final log = <String>[];
  final _all = <int, Duration>{}, _at = <int, Duration>{}, _since = <int, DateTime>{};
  DateTime Function() clock = DateTime.now;
  int _n = 0;
  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource d) async {
    final secs = int.parse(RegExp(r'(\d+)\.mp4').firstMatch(d.uri!)!.group(1)!);
    _all[++_n] = Duration(seconds: secs);
    log.add('open $secs');
    return _n;
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions o) => create(o.dataSource);
  @override
  Stream<VideoEvent> videoEventsFor(int id) => Stream.value(VideoEvent(eventType: VideoEventType.initialized, duration: _all[id], size: const Size(720, 1280)));
  @override
  Future<void> play(int id) async {
    _since[id] = clock();
    log.add('play');
  }

  @override
  Future<void> pause(int id) async {
    log.add('pause');
    _at[id] = _now(id);
    _since.remove(id);
  }

  @override
  Future<void> seekTo(int id, Duration to) async {
    _at[id] = to;
    if (_since.containsKey(id)) _since[id] = clock();
  }

  @override
  Future<Duration> getPosition(int id) async => _now(id);
  Duration _now(int id) => (_at[id] ?? Duration.zero) + (_since[id] == null ? Duration.zero : clock().difference(_since[id]!));
  @override
  Future<void> dispose(int id) async => log.add('gone');
  @override
  Future<void> setLooping(int id, bool on) async {}
  @override
  Future<void> setVolume(int id, double v) async => log.add('volume $v');
  @override
  Future<void> setPlaybackSpeed(int id, double v) async {}
  @override
  Future<void> setMixWithOthers(bool on) async {}
  @override
  Widget buildView(int id) => const ColoredBox(color: Colors.teal);
  @override
  Widget buildViewWithOptions(VideoViewOptions o) => const ColoredBox(color: Colors.teal);
}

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

  group('With a player', () {
    late FakeFilms films;
    late Directory dir;
    String film(int secs) => (File('${dir.path}/$secs.mp4')..writeAsStringSync('x')).path;
    setUp(() {
      VideoPlayerPlatform.instance = films = FakeFilms();
      dir = Directory.systemTemp.createTempSync();
    });
    Widget app(Widget w) => MaterialApp(theme: AppTheme.dark(paletteAt(0)), home: w);

    testWidgets('A video story plays to its end, then the next one comes', (tester) async {
      films.clock = tester.binding.clock.now;
      StatusSlide video(int secs) => StatusSlide.photo('assets/brand/welcome.webp')
        ..video = {'dur': secs * 1000}
        ..videoPath = film(secs);
      await tester.pumpWidget(app(StatusViewer(item: StatusItem('Neha', 'N', 1, 'now', [video(12), StatusSlide.text('After it', 0xFFC8553D)]))));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect([films.log.first, films.log.last], ['open 12', 'play']);
      // Holding stops it.
      final g = await tester.startGesture(const Offset(400, 300));
      await tester.pump(const Duration(seconds: 1));
      expect(films.log.last, 'pause');
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('After it'), findsNothing);
      await g.up();
      await tester.pump();
      expect(films.log.last, 'play');
      await tester.pump(const Duration(seconds: 9));
      expect(find.text('After it'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('After it'), findsOneWidget);
      expect(films.log.last, isIn(['pause', 'gone']));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('A video that did not come says so, and a tap goes on', (tester) async {
      await tester.pumpWidget(app(StatusViewer(item: StatusItem('Neha', 'N', 1, 'now', [StatusSlide.photo('assets/brand/welcome.webp')..video = {'dur': 5000}, StatusSlide.text('After it', 0xFFC8553D)]))));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text("Couldn't load this video"), findsOneWidget);
      await tester.tapAt(const Offset(700, 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('After it'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('Making one: a long film starts with three minutes of it, and without sound if wanted', (tester) async {
      await tester.pumpWidget(app(VideoStatusScreen(path: film(200))));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('3:00'), findsOneWidget);
      expect(find.textContaining('Up to 3 minutes'), findsOneWidget);
      await tester.tap(find.byTooltip('Turn sound off'));
      await tester.pump();
      expect(films.log.last, 'volume 0.0');
      expect(find.byTooltip('Post story'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
