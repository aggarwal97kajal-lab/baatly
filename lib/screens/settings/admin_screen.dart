import 'package:flutter/material.dart';

import '../../data/api.dart';
import '../../data/contacts.dart';
import '../../theme/app_theme.dart';
import '../../widgets/states.dart';

/// For the people who run BAATLY. The server checks the role on every request;
/// this screen only shows what it allows.
class AdminScreen extends StatelessWidget {
  final String role;
  const AdminScreen({super.key, required this.role});

  @override
  Widget build(BuildContext context) {
    final admin = role == 'admin';
    return DefaultTabController(
      length: admin ? 3 : 1,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Admin'),
          bottom: admin ? const TabBar(tabs: [Tab(text: 'Speed'), Tab(text: 'Reports'), Tab(text: 'Team')]) : null,
        ),
        body: TabBarView(children: [if (admin) const _Speed(), const _Reports(), if (admin) const _Team()]),
      ),
    );
  }
}

/// Loads something, with loading / error / try again.
abstract class _Loading<T extends StatefulWidget> extends State<T> with AutomaticKeepAliveClientMixin {
  Map<String, dynamic>? data;
  String? error;
  String get path;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final d = await Api.instance.request('GET', path);
      if (!mounted) return;
      setState(() {
        data = d;
        error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> act(String method, String p, [Object? body]) async {
    try {
      final d = await Api.instance.request(method, p, body);
      if (d.containsKey('people')) data = d;
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
    if (mounted) setState(() {});
  }

  Widget content(BuildContext context, Map<String, dynamic> d);

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (error != null && data == null) return EmptyState(icon: Icons.cloud_off_rounded, title: "Couldn't load", hint: error, action: 'Try again', onAction: load);
    if (data == null) return const SkeletonList();
    return RefreshIndicator(onRefresh: load, child: content(context, data!));
  }
}

class _Speed extends StatefulWidget {
  const _Speed();
  @override
  State<_Speed> createState() => _SpeedState();
}

class _SpeedState extends _Loading<_Speed> {
  @override
  String get path => '/v1/admin/metrics?hours=24';

  static String _ms(Object? v) => v == null ? '–' : ((v as num) >= 1000 ? '${(v / 1000).toStringAsFixed(1)} s' : '$v ms');

  @override
  Widget content(BuildContext context, Map<String, dynamic> d) {
    final bc = context.bc;
    final all = d['all'] as Map;
    final n = (all['n'] as num).toInt(), errors = (all['errors'] as num).toInt();
    final routes = (d['routes'] as List).cast<Map>();
    if (n == 0) return ListView(children: const [SizedBox(height: 120), EmptyState(icon: Icons.speed_rounded, title: 'No numbers yet', hint: 'They appear a few seconds after someone uses the app.')]);
    Widget big(String label, String v) => Expanded(
          child: Column(children: [
            Text(v, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: bc.text)),
            Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: bc.muted)),
          ]),
        );
    return ListView(padding: const EdgeInsets.symmetric(vertical: 20), children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        big('95% are faster\nthan this (p95)', _ms(all['p95'])),
        big('Half are\nfaster', _ms(all['p50'])),
        big('Failed', '${(errors * 100 / n).toStringAsFixed(errors == 0 ? 0 : 2)}%'),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        child: Text('Last 24 hours, $n requests. Time spent in the server; the phone\'s own network comes on top.', style: TextStyle(fontSize: 13, height: 1.4, color: bc.muted)),
      ),
      for (final r in routes)
        ListTile(
          dense: true,
          title: Text('${r['route']}', style: TextStyle(fontSize: 13.5, color: bc.text)),
          subtitle: Text('${r['n']} requests${(r['errors'] as num) > 0 ? ' · ${r['errors']} failed' : ''}'),
          trailing: Text(_ms(r['p95']), style: TextStyle(fontWeight: FontWeight.w700, color: ((r['p95'] as num?) ?? 0) > 1000 ? const Color(0xFFD9534F) : bc.text)),
        ),
    ]);
  }
}

class _Reports extends StatefulWidget {
  const _Reports();
  @override
  State<_Reports> createState() => _ReportsState();
}

class _ReportsState extends _Loading<_Reports> {
  @override
  String get path => '/v1/admin/reports';

  @override
  Widget content(BuildContext context, Map<String, dynamic> d) {
    final bc = context.bc;
    final list = d['reports'] as List;
    if (list.isEmpty) return ListView(children: const [SizedBox(height: 120), EmptyState(icon: Icons.verified_user_outlined, title: 'No open reports', hint: 'When someone reports a person, it shows up here.')]);
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: list.length,
      separatorBuilder: (_, __) => Divider(height: 1, color: bc.line),
      itemBuilder: (context, i) {
        final r = list[i] as Map;
        final phone = r['phone'] as String?;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${(r['name'] as String?)?.isNotEmpty == true ? r['name'] : 'Deleted account'}${phone == null ? '' : ' · ${ContactBook.pretty(phone)}'}',
                style: TextStyle(fontWeight: FontWeight.w700, color: bc.text)),
            Text('${r['reason']} · reported ${r['total']}×', style: TextStyle(fontSize: 13, color: bc.muted)),
            if ((r['evidence'] as String? ?? '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${r['evidence']}', style: TextStyle(color: bc.text))),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () {
                  setState(() => list.removeAt(i));
                  act('POST', '/v1/admin/reports/${r['id']}/resolve', {});
                },
                child: const Text('Done with it'),
              ),
            ),
          ]),
        );
      },
    );
  }
}

class _Team extends StatefulWidget {
  const _Team();
  @override
  State<_Team> createState() => _TeamState();
}

class _TeamState extends _Loading<_Team> {
  @override
  String get path => '/v1/admin/roles';

  static const _what = {'moderator': 'Moderator: handles reports', 'admin': 'Admin: everything, also this list'};

  Future<void> _add() async {
    final number = TextEditingController();
    final role = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Add someone'),
        content: TextField(controller: number, autofocus: true, keyboardType: TextInputType.phone, maxLength: 10, decoration: const InputDecoration(labelText: 'Their number', prefixText: '+91 ', counterText: '')),
        actions: [for (final r in _what.keys) TextButton(onPressed: () => Navigator.pop(d, r), child: Text('As $r'))],
      ),
    );
    if (role != null) await act('PUT', path, {'number': number.text, 'role': role});
  }

  @override
  Widget content(BuildContext context, Map<String, dynamic> d) {
    final list = (d['people'] as List).cast<Map>();
    return ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
      ListTile(leading: Icon(Icons.person_add_alt_1_rounded, color: context.primary), title: const Text('Add someone'), onTap: _add),
      if (list.isEmpty) const Padding(padding: EdgeInsets.only(top: 60), child: EmptyState(icon: Icons.shield_outlined, title: 'Only you', hint: 'Add a moderator to share the work on reports.')),
      for (final p in list)
        ListTile(
          title: Text((p['name'] as String).isEmpty ? ContactBook.pretty(p['phone'] as String) : p['name'] as String),
          subtitle: Text(_what[p['role']] ?? '${p['role']}'),
          trailing: IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => act('PUT', path, {'number': (p['phone'] as String).replaceFirst('+91', ''), 'role': 'user'}),
          ),
        ),
    ]);
  }
}
