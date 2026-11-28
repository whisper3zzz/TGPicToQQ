import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'sticker_downloader.dart';

typedef ReleaseInfo = ({String version, String tagName, Uri url});

List<int>? _parseSemver(String raw) {
  var normalized = raw.trim();
  if (normalized.startsWith('v') || normalized.startsWith('V')) {
    normalized = normalized.substring(1);
  }
  final plus = normalized.indexOf('+');
  if (plus >= 0) normalized = normalized.substring(0, plus);
  final dash = normalized.indexOf('-');
  if (dash >= 0) normalized = normalized.substring(0, dash);
  final parts = normalized.split('.');
  if (parts.length != 3) return null;
  final numbers = <int>[];
  for (final part in parts) {
    final value = int.tryParse(part);
    if (value == null || value < 0) return null;
    numbers.add(value);
  }
  return numbers;
}

int compareSemver(String a, String b) {
  final left = _parseSemver(a);
  final right = _parseSemver(b);
  if (left == null || right == null) return 0;
  for (var i = 0; i < 3; i++) {
    if (left[i] != right[i]) return left[i].compareTo(right[i]);
  }
  return 0;
}

Future<ReleaseInfo?> checkLatestRelease({
  required String currentVersion,
  String? proxyUrl,
  Uri? apiOrigin,
  String repository = 'whisper3zzz/TGPicToQQ',
}) async {
  const timeout = Duration(seconds: 8);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    configureHttpClientProxy(client, proxyUrl);
    final origin = apiOrigin ?? Uri.https('api.github.com', '');
    final uri = origin.replace(
      pathSegments: ['repos', ...repository.split('/'), 'releases', 'latest'],
    );
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.userAgentHeader, 'TGPicToQQ');
    request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final response = await request.close().timeout(
      timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('GitHub');
      },
    );
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      return null;
    }
    final payload = jsonDecode(
      await utf8.decoder.bind(response.timeout(timeout)).join(),
    );
    if (payload is! Map<String, dynamic>) return null;
    final tag = payload['tag_name'];
    final htmlUrl = payload['html_url'];
    if (tag is! String || htmlUrl is! String) return null;
    final url = Uri.tryParse(htmlUrl);
    if (url == null || compareSemver(tag, currentVersion) <= 0) return null;
    final cleanVersion = tag.startsWith('v') || tag.startsWith('V')
        ? tag.substring(1)
        : tag;
    return (version: cleanVersion, tagName: tag, url: url);
  } on FormatException {
    return null;
  } on IOException {
    return null;
  } on TimeoutException {
    return null;
  } finally {
    client.close(force: true);
  }
}
