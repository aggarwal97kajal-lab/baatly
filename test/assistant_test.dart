import 'package:baatly/data/assistant.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 28, 15, 30); // a Monday
  void t(String text, String title, DateTime? at) => test(text, () {
        final r = Assistant.parse(text, now);
        expect(r, isNotNull);
        expect((r!.title, r.at), (title, at));
      });
  t('Remind me to pay the rent tomorrow at 10', 'Pay the rent', DateTime(2026, 12, 29, 10));
  t('remind me tomorrow at 10 to pay the rent', 'Pay the rent', DateTime(2026, 12, 29, 10));
  t('Remind me to call mom at 6', 'Call mom', DateTime(2026, 12, 28, 18));
  t('remind me at 2 to eat', 'Eat', DateTime(2026, 12, 29, 14));
  t('Remind me in 20 minutes to check the oven', 'Check the oven', DateTime(2026, 12, 28, 15, 50));
  t('Remind me to wake up at 5 am', 'Wake up', DateTime(2026, 12, 29, 5));
  t('Remind me to buy 2 tickets on Friday at 4:30 pm', 'Buy 2 tickets', DateTime(2027, 1, 1, 16, 30));
  t('Remind me about the exam on 5 January', 'The exam', DateTime(2027, 1, 5, 9));
  t('Remind me on Jan 5 at 8 pm to renew the plan', 'Renew the plan', DateTime(2027, 1, 5, 20));
  t('Remind me to buy milk', 'Buy milk', null);
  t('remind me today at 8 am to run', 'Run', null); // already over: ask
  t('kal subah 9 baje rent dena yaad dilana', 'Rent dena', DateTime(2026, 12, 29, 9));
  t('Mujhe yaad dila dena shaam 7 baje dawai leni hai', 'Dawai leni hai', DateTime(2026, 12, 28, 19));
  t('mujhe 2 ghante baad yaad dilana mummy ko call karna hai', 'Mummy ko call karna hai', DateTime(2026, 12, 28, 17, 30));
  t('10 minute mein yaad dila do gas band karni hai', 'Gas band karni hai', DateTime(2026, 12, 28, 15, 40));
  t('aaj raat 12 baje birthday wish karna yaad dilana', 'Birthday wish karna', DateTime(2026, 12, 29));
  t('parso shaam ko shaadi hai yaad dilana', 'Shaadi hai', DateTime(2026, 12, 30, 18));
  t('कल सुबह 9 बजे किराया देना याद दिलाना', 'किराया देना', DateTime(2026, 12, 29, 9));
  t('Reminder: dentist 31 dec 11 am', 'Dentist', DateTime(2026, 12, 31, 11));
  t('remind me tonight to lock the shop', 'Lock the shop', DateTime(2026, 12, 28, 21));

  test('ordinary notes are left alone', () {
    for (final x in ['Milk, eggs, bread', 'Meeting tomorrow at 10', 'yaad hai wo din', 'The reminder app is good', 'Mujhe yaad nahi', 'kal milte hain']) {
      expect(Assistant.parse(x, now), isNull, reason: x);
    }
    expect(Assistant.parse('remind me every day at 9 am to walk', now)!.repeats, isTrue);
    expect(Assistant.parse('Meeting tomorrow at 10', now, force: true)!.at, DateTime(2026, 12, 29, 10));
    expect(Assistant.taskIn('todo: call the plumber'), 'call the plumber');
    expect(Assistant.taskIn('Task - buy paint'), 'buy paint');
    expect(Assistant.taskIn('Todo list looks nice'), isNull);
  });

  test('files are sorted by their name, whole words only', () {
    expect(Assistant.guess('Light_bill_December.pdf'), 'bills');
    expect(Assistant.guess('AadhaarCard.pdf'), 'ids');
    expect(Assistant.guess('PAN-card.jpg'), 'ids');
    expect(Assistant.guess('panchayat.pdf'), isNull);
    expect(Assistant.guess('Hotel bill.pdf'), 'bills');
    expect(Assistant.guess('irctc_ticket_4521.pdf'), 'tickets');
    expect(Assistant.guess('blood report.pdf'), 'medical');
    expect(Assistant.guess('Bank Statement Nov.pdf'), 'money');
    expect(Assistant.guess('Resume2026.pdf'), 'work');
    expect(Assistant.guess('DOC-20261228-WA0004.pdf'), isNull);
  });
}
