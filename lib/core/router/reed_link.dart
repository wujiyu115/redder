// Check the original authority before Uri can normalize away escapes or userinfo.
final _reedAuthority = RegExp(
  r'^reed://([a-z0-9.-]+)(?::([0-9]{1,5}))?(?=[/?#]|$)',
  caseSensitive: false,
);
final _domainLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _unsafeCharacters = RegExp(
  r'[\s\\\x00-\x1f\x7f]|%(?:[01][0-9a-f]|7f|(?![0-9a-f]{2}))',
  caseSensitive: false,
);

/// Only reed://domain/path links can prefill discovery. Bare reed:// just opens
/// the app. Parsing never resolves a hostname or starts discovery.
String? reedFeedUrl(Object? value) {
  if (value is! String ||
      value.length > 8192 ||
      _unsafeCharacters.hasMatch(value)) {
    return null;
  }
  final match = _reedAuthority.firstMatch(value);
  if (match == null) return null;
  final host = match[1]!.toLowerCase();
  final port = int.parse(match[2] ?? '443');
  final labels = host.split('.');
  if (port < 1 ||
      port > 65535 ||
      host.length > 253 ||
      labels.length < 2 ||
      !labels.every(_domainLabel.hasMatch) ||
      !RegExp(r'^[a-z]{2,}$|^xn--').hasMatch(labels.last) ||
      const [
        '.localhost',
        '.local',
        '.internal',
        '.arpa',
        '.lan',
        '.home',
        '.localdomain'
      ].any(host.endsWith)) {
    return null;
  }
  return Uri.tryParse(value)
      ?.replace(scheme: 'https')
      .removeFragment()
      .toString();
}
