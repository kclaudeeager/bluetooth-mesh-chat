/// Groups a hex fingerprint into 4-character clusters for readability, e.g.
/// `"a1b2c3d4e5f6a7b8"` -> `"A1B2 C3D4 E5F6 A7B8"`. Shared by the Contact
/// Detail screen (their fingerprint) and the "Show my code" view (mine).
String groupedFingerprint(String hex) {
  final upper = hex.toUpperCase();
  final buffer = StringBuffer();
  for (var i = 0; i < upper.length; i += 4) {
    if (i > 0) buffer.write(' ');
    final end = (i + 4 < upper.length) ? i + 4 : upper.length;
    buffer.write(upper.substring(i, end));
  }
  return buffer.toString();
}
