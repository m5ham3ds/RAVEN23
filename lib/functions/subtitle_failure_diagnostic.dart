/// Extracts only the bounded HTTP status and allow-listed Laravel error code
/// from subtitle proxy failures. It never exposes signed URLs or response bodies.
String? subtitleDownloadFailureHint(Object error) {
  final match = RegExp(
    r'Laravel subtitle download failed \(HTTP ([1-5][0-9]{2})(?:, ([a-z0-9_]{1,80}))?\)',
  ).firstMatch(error.toString());
  if (match == null) return null;
  final code = match.group(2);
  if (code == null) return 'HTTP ' + match.group(1)!;
  return 'HTTP ' + match.group(1)! + ' · ' + code;
}
