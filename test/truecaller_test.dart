import 'dart:convert';

import 'package:baatly/data/truecaller.dart';
import 'package:baatly/screens/onboarding/phone_screen.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the Truecaller app: like the real plugin, it leaves the set-up calls unanswered.
class _FakePhone {
  final calls = <String, Object?>{};
  bool usable = true;
  Map<String, String> Function(String state)? answer;
  MockStreamHandlerEventSink? sink;

  void install() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockStreamHandler(const EventChannel('tc_event_channel'), MockStreamHandler.inline(onListen: (_, s) => sink = s, onCancel: (_) => sink = null));
    m.setMockMethodCallHandler(const MethodChannel('tc_method_channel'), (c) async {
      calls[c.method] = c.arguments;
      switch (c.method) {
        case 'isOAuthFlowUsable':
          return usable;
        case 'generateRandomCodeVerifier':
          return 'the-verifier';
        case 'generateCodeChallenge':
          return 'the-challenge';
        case 'getAuthorizationCode':
          final state = (calls['setOAuthState'] as Map)['oAuthState'] as String;
          Future(() => sink?.success(answer!(state)));
      }
      return null;
    });
  }
}

Map<String, String> _ok(String state) => {
      'result': 'success',
      'data': jsonEncode({'authorizationCode': 'the-code', 'state': state, 'scopesGranted': ['openid', 'phone', 'profile']}),
    };
Map<String, String> _no(int code) => {'result': 'failure', 'data': jsonEncode({'errorCode': code, 'errorMessage': 'x'})};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePhone phone;
  setUp(() => phone = _FakePhone()..install());

  test('gives the code together with its own secret', () async {
    phone.answer = _ok;
    expect(await Truecaller.usable(), true);
    expect((phone.calls['initializeSDK'] as Map)['sdkOption'], 32, reason: 'only Truecaller users, no missed calls');
    final r = await Truecaller.ask(dark: true);
    expect(r?.code, 'the-code');
    expect(r?.verifier, 'the-verifier');
    expect((phone.calls['setCodeChallenge'] as Map)['codeChallenge'], 'the-challenge');
    // Again, a second time.
    expect((await Truecaller.ask(dark: false))?.code, 'the-code');
  });

  test('refuses an answer to another question', () async {
    phone.answer = (_) => _ok('something else');
    await expectLater(Truecaller.ask(dark: false), throwsA(isA<TruecallerException>().having((e) => e.code, 'code', 'STATE')));
  });

  test('closing it is not an error, a real problem is', () async {
    for (final c in [2, 13, 14]) {
      phone.answer = (_) => _no(c);
      expect(await Truecaller.ask(dark: false), null);
    }
    phone.answer = (_) => _no(3);
    await expectLater(Truecaller.ask(dark: false), throwsA(isA<TruecallerException>().having((e) => e.code, 'code', 'TC3')));
  });

  testWidgets('the button is there only when Truecaller can log in', (t) async {
    phone.usable = false;
    await t.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const PhoneScreen()));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Continue with Truecaller'), findsNothing);
    phone.usable = true;
    await t.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const PhoneScreen(key: ValueKey(2))));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Continue with Truecaller'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
