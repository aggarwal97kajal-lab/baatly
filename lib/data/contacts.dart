import 'dart:async';

import 'package:flutter_contacts/flutter_contacts.dart';

import 'api.dart';

/// One person from the phone book (may have several numbers).
class PhoneContact {
  final String name;
  final String number; // as shown, e.g. +91 98992 72646
  final String e164;
  PhoneContact(this.name, this.number, this.e164);
}

/// A phone-book contact that is on BAATLY.
class BaatlyContact {
  final String userId;
  final String name; // phone-book name if saved, else profile name, else number
  final String phone;
  final String about;
  final String? key;
  BaatlyContact(this.userId, this.name, this.phone, this.about, this.key);
}

class ContactsResult {
  final bool permission;
  final List<BaatlyContact> onBaatly;
  final List<PhoneContact> invite;
  ContactsResult(this.permission, this.onBaatly, this.invite);
}

/// Reads the phone book and asks the server which numbers are on BAATLY.
/// The server matches the list and does not keep it.
class ContactBook {
  ContactBook._();
  static final ContactBook instance = ContactBook._();

  /// e164 -> name as saved on this phone.
  final Map<String, String> names = {};
  /// e164 -> 'MM-DD' birthday saved in the phone book.
  final Map<String, String> birthdays = {};
  /// BAATLY user id -> 'MM-DD' (phone-book birthdays of people on BAATLY).
  final Map<String, String> userBirthdays = {};

  /// Called with what the server says about everyone in the phone book who is on BAATLY.
  void Function(List<Map<String, dynamic>> users)? onUsers;

  /// Called after the phone book was read.
  void Function()? onLoaded;

  static String? toE164(String raw) {
    var s = raw.trim();
    final plus = s.startsWith('+');
    s = s.replaceAll(RegExp(r'\D'), '');
    if (s.isEmpty) return null;
    if (plus) return s.length >= 8 && s.length <= 15 ? '+$s' : null;
    if (s.startsWith('00')) return '+${s.substring(2)}';
    if (s.length == 11 && s.startsWith('0')) s = s.substring(1);
    if (s.length == 10 && RegExp(r'^[6-9]').hasMatch(s)) return '+91$s';
    if (s.length == 12 && s.startsWith('91')) return '+$s';
    return null;
  }

  static String pretty(String e164) {
    if (e164.startsWith('+91') && e164.length == 13) {
      return '+91 ${e164.substring(3, 8)} ${e164.substring(8)}';
    }
    return e164;
  }

  /// Puts someone into the phone book. Null: Android has to ask first, and nobody is looking ([askFor]).
  Future<bool?> save(String name, String e164, {required bool askFor}) async {
    try {
      var ok = await FlutterContacts.permissions.has(PermissionType.readWrite);
      if (!ok) {
        if (!askFor) return null;
        final st = await FlutterContacts.permissions.request(PermissionType.readWrite);
        ok = st.name == 'granted' || st.name == 'limited';
      }
      if (!ok) return false;
      final all = await FlutterContacts.getAll(properties: {ContactProperty.phone});
      final there = all.any((c) => c.phones.any((p) => toE164((p.normalizedNumber ?? '').isNotEmpty ? p.normalizedNumber! : p.number) == e164));
      if (!there) {
        final w = name.split(RegExp(r'\s+'));
        await FlutterContacts.create(Contact(name: Name(first: w.first, last: w.length > 1 ? w.skip(1).join(' ') : null), phones: [Phone(number: e164)]));
      }
      unawaited(load().then((_) {}, onError: (_) {}));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<ContactsResult> load() async {
    final st = await FlutterContacts.permissions.request(PermissionType.read);
    if (st.name != 'granted' && st.name != 'limited') {
      return ContactsResult(false, [], []);
    }
    final all = await FlutterContacts.getAll(properties: {ContactProperty.name, ContactProperty.phone, ContactProperty.event});
    final people = <String, PhoneContact>{};
    for (final c in all) {
      final String? dn = c.displayName;
      final name = dn?.trim() ?? '';
      for (final ph in c.phones) {
        final String? norm = ph.normalizedNumber;
        final e = toE164(norm != null && norm.isNotEmpty ? norm : ph.number);
        if (e == null || people.containsKey(e)) continue;
        people[e] = PhoneContact(name.isEmpty ? pretty(e) : name, pretty(e), e);
        names[e] = name.isEmpty ? pretty(e) : name;
        try {
          for (final ev in c.events) {
            if (ev.label.label == EventLabel.birthday) {
              birthdays[e] = '${ev.month.toString().padLeft(2, '0')}-${ev.day.toString().padLeft(2, '0')}';
            }
          }
        } catch (_) {}
      }
    }
    onLoaded?.call();
    final d = await Api.instance.request('POST', '/v1/contacts/match', {'numbers': people.keys.toList()});
    final on = <BaatlyContact>[];
    final onPhones = <String>{};
    for (final u in (d['users'] as List? ?? [])) {
      final m = u as Map<String, dynamic>;
      final phone = m['phone'] as String;
      onPhones.add(phone);
      final pb = birthdays[phone];
      if (pb != null) userBirthdays[m['id'] as String] = pb;
      final profile = (m['name'] as String?) ?? '';
      on.add(BaatlyContact(
        m['id'] as String,
        names[phone] ?? (profile.isNotEmpty ? profile : pretty(phone)),
        phone,
        (m['about'] as String?) ?? '',
        m['x25519'] as String?,
      ));
    }
    onUsers?.call([for (final u in (d['users'] as List? ?? [])) (u as Map).cast<String, dynamic>()]);
    on.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final invite = people.values.where((p) => !onPhones.contains(p.e164)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return ContactsResult(true, on, invite);
  }
}
