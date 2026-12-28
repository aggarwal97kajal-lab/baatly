import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:baatly/data/call_about.dart';
import 'package:baatly/data/file_finder.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/call/call_about_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 29, 10);
  FoundFile f(String n, {int days = 40, int size = 1000}) => FoundFile(name: n, size: size, at: now.subtract(Duration(days: days)), path: '/x/$n');
  final files = [
    f('BalanceSheet_2026.xlsx', days: 1), f('BalanceSheet_2026.pdf', days: 1), f('balancesheet 2019.xlsx', days: 2400), f('Salary-Slip-Nov.pdf'), f('Resume Suraj.pdf'),
    f('IMG_20261201_1123.jpg'), f('Rent agreement final.docx'), f('GST_Return_Q3.pdf', days: 3), f('चालान नवंबर.pdf'), f('sheet.txt'),
  ];
  List<String> best(String t) => [for (final x in FileFinder.rank(t, files, now)) x.name];

  test('The file that is meant, in English and Hinglish', () {
    expect(best('Kal wali balance sheet bhej raha hoon').take(2).toSet(), {'BalanceSheet_2026.xlsx', 'BalanceSheet_2026.pdf'});
    expect(best('sending the balance sheet pdf').first, 'BalanceSheet_2026.pdf');
    expect(best('balance sheet 2019 chahiye').first, 'balancesheet 2019.xlsx');
    expect(best('November ki salary slip bhejo'), ['Salary-Slip-Nov.pdf']);
    expect(best('resume bhej raha hoon'), ['Resume Suraj.pdf']);
    expect(best('gst return attached'), ['GST_Return_Q3.pdf']);
    expect(best('चालान नवंबर वाला'), ['चालान नवंबर.pdf']);
  });

  test('Quiet when no file is meant', () {
    for (final t in ['', 'balance', 'Kal milte hain', 'main ghar aa raha hoon', 'rent kitna hai', 'resume the movie', '2026 mein milenge', 'kal wali file bhejo', 'happy new year to you and your family']) {
      expect(best(t), isEmpty, reason: t);
    }
  });

  test('Nothing private: locked, vanishing, not to be shared, seen once, disappearing', () {
    Message m(String n, {Map<String, dynamic> md = const {}, DateTime? exp}) => Message(id: n, text: '', fromMe: false, time: now, kind: MsgKind.doc, mediaPath: '/x/$n', media: {'name': n, ...md}, expiresAt: exp);
    Chat c(String id, List<Message> l) => Chat(id: id, name: id, initials: 'X', colorIndex: 0, about: '', peerId: id)..messages.addAll(l);
    final chats = [
      c('a', [m('ok.pdf'), m('once.pdf', md: {'once': true}), m('gone.pdf')..deleted = true, m('soon.pdf', exp: now)]),
      c('b', [m('locked.pdf')])..locked = true,
      c('c', [m('vanish.pdf')])..vanishKeep = [],
      c('d', [m('noshare.pdf')])..noShareTheirs = true,
    ];
    expect([for (final x in FileFinder.inChats(chats)) x.name], ['ok.pdf']);
  });

  test('A look into a sheet', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final z = Archive();
    void part(String n, String s) => z.addFile(ArchiveFile(n, utf8.encode(s).length, utf8.encode(s)));
    part('xl/sharedStrings.xml', '<sst><si><t>Item</t></si><si><r><t>Cash &amp; </t></r><r><t>bank</t></r></si></sst>');
    part('xl/worksheets/sheet1.xml', '<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1"><v>2026</v></c></row><row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2" s="3"/><c r="C2"><v>0.30000000000000004</v></c></row></sheetData></worksheet>');
    final x = File('${dir.path}/a.xlsx')..writeAsBytesSync(ZipEncoder().encode(z)!);
    expect(tableRows(x.path), [['Item', '', '2026'], ['Cash & bank', '', '0.3']]);
    final c = File('${dir.path}/a.csv')..writeAsStringSync('Name,Amount\n"Rao, S",12\n');
    expect(tableRows(c.path), [['Name', 'Amount'], ['Rao, S', '12']]);
    expect(tableRows((File('${dir.path}/bad.xlsx')..writeAsStringSync('no zip')).path), null);
  });

  test('Why someone calls', () {
    expect(CallAbout.fromJson({'r': '  Pending \n salary ', 'm': 2, 'p': 1})!.toJson(), {'r': 'Pending salary', 'm': 2, 'p': 1});
    expect([CallAbout.fromJson({}), CallAbout.fromJson('x'), CallAbout.fromJson({'r': 5, 'p': 9})!.priority], [null, null, 2]);
    expect(CallAbout.fromJson({'r': 'x' * 500})!.reason.length, CallAbout.most);
    expect([const CallAbout(minutes: 2, priority: 1).details, const CallAbout(priority: 2).details, const CallAbout(minutes: 1).details], ['About 2 minutes, important', 'Urgent', 'About 1 minute']);
    expect(CallBackSheet.times(DateTime(2026, 1, 1, 10)).last, ('Tonight', DateTime(2026, 1, 1, 20)));
    expect(CallBackSheet.times(DateTime(2026, 1, 31, 19)).last, ('Tomorrow morning', DateTime(2026, 2, 1, 10)));
  });
}
