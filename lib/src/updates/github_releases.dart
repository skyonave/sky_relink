import 'dart:convert';
import 'dart:io';

const _repository = 'skyonave/sky_relink';
const _maxUpdateSize = 256 * 1024 * 1024;
const _requestTimeout = Duration(seconds: 10);

final _versionPattern = RegExp(
  r'^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
  r'(-[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*)?(?:\+[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*)?$',
);
final _legacyInstallerSuffix = RegExp(r'^build\d+-x64\.msi$');
final _sha256 = RegExp(r'^sha256:[a-f0-9]{64}$');

final class RelinkRelease {
  const RelinkRelease(this.tag, this.installer, this.size, this.digest);

  final String tag, installer, digest;
  final int size;

  Uri get download => Uri.https(
    'github.com',
    '/$_repository/releases/download/$tag/$installer',
  );
}

Future<RelinkRelease?> checkRelinkUpdate(String installedVersion) async {
  final client = HttpClient()..connectionTimeout = _requestTimeout;
  try {
    final release = await _readLatestRelease(client).timeout(_requestTimeout);
    return findRelinkUpdate(installedVersion, release, mac: Platform.isMacOS);
  } finally {
    client.close(force: true);
  }
}

Future<Object?> _readLatestRelease(HttpClient client) async {
  final endpoint = Uri.https(
    'api.github.com',
    '/repos/$_repository/releases/latest',
  );
  final request = await client.getUrl(endpoint);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
  request.headers.set(HttpHeaders.userAgentHeader, 'Sky-Relink');
  request.headers.set('X-GitHub-Api-Version', '2022-11-28');
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException('GitHub release request failed', uri: endpoint);
  }
  final bytes = <int>[];
  await for (final chunk in response) {
    if (bytes.length + chunk.length > 512 * 1024) {
      throw const FormatException('GitHub release response is too large');
    }
    bytes.addAll(chunk);
  }
  return jsonDecode(utf8.decode(bytes));
}

RelinkRelease? findRelinkUpdate(
  String installedVersion,
  Object? response, {
  bool mac = false,
}) {
  if (response case {
    'tag_name': final String tag,
    'draft': final bool draft,
    'prerelease': final bool prerelease,
    'assets': final List<Object?> assets,
  }) {
    if (draft || prerelease) return null;
    final latest = _parseVersion(tag);
    if (latest.preRelease || tag.contains('+')) {
      throw const FormatException('Invalid stable release tag');
    }
    final current = _parseVersion(installedVersion);
    final comparison = [
      latest.major.compareTo(current.major),
      latest.minor.compareTo(current.minor),
      latest.patch.compareTo(current.patch),
    ].firstWhere((value) => value != 0, orElse: () => 0);
    if (comparison < 0 || (comparison == 0 && !current.preRelease)) {
      return null;
    }
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    final prefix = 'SkyRelink-Setup-$version-';
    for (final asset in assets) {
      if (asset
          case {
            'name': final String name,
            'state': 'uploaded',
            'size': final int size,
            'digest': final String digest,
          }
          when size > 0 &&
              size <= _maxUpdateSize &&
              (mac
                  ? name == 'SkyRelink-$version-macos-universal.dmg'
                  : name.startsWith(prefix) &&
                        (name == '${prefix}x64.msi' ||
                            _legacyInstallerSuffix.hasMatch(
                              name.substring(prefix.length),
                            ))) &&
              _sha256.hasMatch(digest)) {
        return RelinkRelease(tag, name, size, digest.substring(7));
      }
    }
    return null;
  }
  throw const FormatException('Invalid GitHub release response');
}

({int major, int minor, int patch, bool preRelease}) _parseVersion(
  String text,
) {
  final match = _versionPattern.firstMatch(text);
  if (match == null) throw FormatException('Invalid Relink version', text);
  return (
    major: int.parse(match[1]!),
    minor: int.parse(match[2]!),
    patch: int.parse(match[3]!),
    preRelease: match[4] != null,
  );
}
