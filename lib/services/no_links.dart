/// Blocks links in user-written text (the feedback box). A TRIPWIRE, not a URL
/// parser: it catches a link even when obfuscated to slip past a naive filter
/// (the word "dot", a space tucked before each dot as in "x .vercel .app", a
/// spaced "http : / /"), matching a scheme, a www host, a bare domain on a known
/// TLD, or a raw IPv4. Mirrors mehfil/lib/noLinks.ts and the backend
/// utils/noLinks.ts so all three prohibit the same thing.
///
/// Errs toward blocking — feedback never needs a web address — and strips only
/// spaces BEFORE a dot, never after, so an ordinary sentence boundary
/// ("Great app. Love it.") is not mistaken for a domain.
library;

// Common + country + shortener TLDs. Restricting to a known set keeps ordinary
// text with dots (a decimal, "Dr.Reddy", "e.g.") from tripping the domain rule.
const _tlds =
    'com|net|org|info|biz|online|site|shop|store|app|dev|xyz|club|live|page|blog|wiki|link|pro|name|mobi|'
    'io|co|me|ly|be|gg|tv|fm|to|cc|ws|tk|ml|ga|cf|gq|'
    'in|us|uk|ru|cn|de|fr|es|it|nl|br|au|ca|ph|pk|bd|lk|np|ae|sa|sg|my|id|vn|tr|ir|eu|jp|kr|za|ng|ke|'
    'gov|edu|mil|int';

String _normalize(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'\s*[([{]?\s*dot\s*[)\]}]?\s*'), '.') // "x (dot) com" → "x.com"
    .replaceAll(RegExp(r'\s+\.'), '.') // "x .vercel .app" → "x.vercel.app"
    .replaceAll(RegExp(r':\s*/\s*/'), '://'); // "http : / /" → "http://"

final _scheme = RegExp(r'\b(?:https?|ftps?|sftp|wss?|mailto|tel):');
final _www = RegExp(r'\bwww\.[a-z0-9-]');
final _domain = RegExp('\\b[a-z0-9][a-z0-9-]*\\.(?:$_tlds)\\b');
final _ipv4 = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b');

/// True if the text carries anything link-shaped (obfuscation-aware).
bool containsLink(String text) {
  if (text.isEmpty) return false;
  final n = _normalize(text);
  return _scheme.hasMatch(n) ||
      _www.hasMatch(n) ||
      _domain.hasMatch(n) ||
      _ipv4.hasMatch(n);
}
