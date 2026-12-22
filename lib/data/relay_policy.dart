// Pure rules shared by the Android transport and chat boundary.
enum RelayRole { off, help, seek }

RelayRole relayRole({required bool foreground, required bool signedIn,
    required bool offline, required bool enrolled, required bool volunteer}) {
  if (!foreground || !signedIn) return RelayRole.off;
  if (offline) return enrolled ? RelayRole.seek : RelayRole.off;
  return volunteer ? RelayRole.help : RelayRole.off;
}

bool validRelayedText(Map<String,dynamic> plain,String id) =>
    plain.length == 3 && plain['rid'] == id && plain['ts'] is int &&
    plain['t'] is String && (plain['t'] as String).trim().isNotEmpty;
