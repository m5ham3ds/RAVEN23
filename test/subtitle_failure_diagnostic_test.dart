import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/functions/subtitle_failure_diagnostic.dart';

void main() {
  test('shows a safe Laravel status and provider error code', () {
    expect(
      subtitleDownloadFailureHint(
        Exception(
          'Laravel subtitle download failed '
          '(HTTP 503, subtitle_provider_authentication_failed).',
        ),
      ),
      'HTTP 503 · subtitle_provider_authentication_failed',
    );
  });

  test('shows the status when Laravel does not return a safe code', () {
    expect(
      subtitleDownloadFailureHint(
        Exception('Laravel subtitle download failed (HTTP 403).'),
      ),
      'HTTP 403',
    );
  });

  test('does not expose signed URLs or unrelated error text', () {
    const signedUrl =
        'https://api.example.test/download?signature=secret-capability';
    expect(
      subtitleDownloadFailureHint(Exception('Download failed: $signedUrl')),
      isNull,
    );
  });
}
