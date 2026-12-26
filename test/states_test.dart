import 'package:baatly/screens/home/calls_tab.dart';
import 'package:baatly/screens/home/search_screen.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // A small old phone, a normal one, one held sideways, and a tablet; also with large text.
  const sizes = [Size(320, 568), Size(393, 851), Size(851, 393), Size(1024, 768)];
  Future<void> everywhere(WidgetTester t, Widget w) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    for (final s in sizes) {
      for (final scale in [1.0, 1.6]) {
        t.view.physicalSize = s;
        await t.pumpWidget(MaterialApp(
          theme: AppTheme.dark(),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: w,
        ));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull, reason: '$s, text ×$scale');
        await t.pumpWidget(const SizedBox());
      }
    }
  }

  testWidgets('Empty states and skeletons fit every screen', (tester) async {
    await everywhere(tester, Scaffold(body: EmptyState(icon: Icons.search, title: 'No results for "something quite long"', hint: 'Check the spelling, or try fewer letters.', action: 'Try again', onAction: () {})));
    await everywhere(tester, const Scaffold(body: SkeletonList()));
    await everywhere(tester, Scaffold(body: ListView(children: const [SkeletonList(count: 3, nested: true), EmptyState(icon: Icons.call, title: 'No calls yet')])));
  });

  testWidgets('Search and Calls fit every screen', (tester) async {
    await everywhere(tester, const SearchScreen());
    await everywhere(tester, const Scaffold(body: CallsTab()));
  });

  testWidgets('Search waits for a pause in typing', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const SearchScreen()));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'zzqq');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('No results'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No results for "zzqq"'), findsOneWidget);
  });

  testWidgets('Chat bubbles stop growing on wide screens', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext c;
    Future<double> at(Size s) async {
      tester.view.physicalSize = s;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (x) {
        c = x;
        return const SizedBox();
      })));
      return chatWidth(c, 0.5);
    }

    expect(await at(const Size(400, 800)), 200);
    expect(await at(const Size(1200, 800)), 260);
  });
}
