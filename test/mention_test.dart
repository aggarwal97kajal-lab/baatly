import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/home/status_tab.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('A mention opens the status, with its id or (older versions) by time', (tester) async {
    final at = DateTime.now().subtract(const Duration(hours: 1));
    AppState.instance.statuses
      ..clear()
      ..add(StatusItem('Asha', 'A', 0, '', [StatusSlide.text('Mela photos', 0xFFC8553D, at: at, remoteId: 'st1')], ownerId: 'u1'));
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: Builder(builder: (c) {
      ctx = c;
      return const Scaffold();
    })));
    for (final id in ['st1', '']) {
      openRepliedStatus(ctx, id, owner: 'u1', near: at.add(const Duration(seconds: 20)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(StatusViewer), findsOneWidget);
      Navigator.of(ctx).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(StatusViewer), findsNothing);
    }
  });
}
