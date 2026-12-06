import 'dart:convert';
import 'dart:io';

import '../localization/relink_strings.dart';
import 'github_releases.dart';

enum UpdatePhase { preparing, downloading, installing }

typedef UpdateProgress = void Function(UpdatePhase phase, [double? progress]);

const _workerName = 'relink_setup_maintenance.exe';
const _installerName = 'setup.msi';
const _connectionTimeout = Duration(seconds: 15);
const _downloadTimeout = Duration(minutes: 15);
const _assetHosts = {
  'github.com',
  'release-assets.githubusercontent.com',
  'objects.githubusercontent.com',
};

bool _installing = false;

Future<void> installRelinkUpdate(
  RelinkRelease release,
  UpdateProgress onProgress,
) async {
  if (Platform.isMacOS) {
    // Use the system browser for download and the normal macOS security checks.
    if (!release.installer.endsWith('.dmg'))
      throw const FormatException('Expected DMG');
    final result = await Process.run('/usr/bin/open', [
      release.download.toString(),
    ]);
    if (result.exitCode != 0) throw UpdateInstallException(result.exitCode);
    return;
  }
  if (_installing) throw StateError('An update is already running');
  _installing = true;
  Directory? job;
  try {
    onProgress(UpdatePhase.preparing);
    final application = File(Platform.resolvedExecutable).parent;
    final staged = await Process.run(
      '${application.path}${Platform.pathSeparator}$_workerName',
      ['StageUpdate'],
      stdoutEncoding: utf8,
    );
    final path = (staged.stdout as String).trim();
    if (staged.exitCode != 0 || path.isEmpty) {
      throw StateError('Could not stage update');
    }
    job = Directory(path);
    final installer = File(
      '${job.path}${Platform.pathSeparator}$_installerName',
    );
    await downloadRelinkInstaller(release, installer, onProgress);

    onProgress(UpdatePhase.installing);
    final result = await Process.run(
      '${job.path}${Platform.pathSeparator}$_workerName',
      [
        'ApplyUpdate',
        '$pid',
        release.digest,
        '${release.size}',
        activeLanguage.code,
      ],
      workingDirectory: job.path,
    );
    if (result.exitCode != 0) throw UpdateInstallException(result.exitCode);
  } finally {
    if (job != null) await _discardJob(job);
    _installing = false;
  }
}

final class UpdateInstallException implements Exception {
  const UpdateInstallException(this.code);

  final int code;
}

Future<void> _discardJob(Directory job) async {
  try {
    for (final name in [_installerName, _workerName]) {
      final file = File('${job.path}${Platform.pathSeparator}$name');
      if (await file.exists()) await file.delete();
    }
    await job.delete();
  } on FileSystemException {
    // The native helper prunes previous staging files before the next update.
  }
}

Future<void> downloadRelinkInstaller(
  RelinkRelease release,
  File installer,
  UpdateProgress onProgress,
) async {
  onProgress(UpdatePhase.downloading);
  final client = HttpClient()
    ..connectionTimeout = _connectionTimeout
    ..autoUncompress = false;
  try {
    await _writeInstaller(
      client,
      release,
      installer,
      onProgress,
    ).timeout(_downloadTimeout);
  } finally {
    client.close(force: true);
  }
}

Future<void> _writeInstaller(
  HttpClient client,
  RelinkRelease release,
  File installer,
  UpdateProgress onProgress,
) async {
  var url = release.download;
  for (var redirects = 0; redirects <= 4; redirects++) {
    if (url.scheme != 'https' ||
        url.port != 443 ||
        url.userInfo.isNotEmpty ||
        !_assetHosts.contains(url.host)) {
      throw const FormatException('Unexpected GitHub download URL');
    }
    final request = await client.getUrl(url).timeout(_connectionTimeout);
    request.followRedirects = false;
    final response = await request.close().timeout(_connectionTimeout);
    final location = response.headers.value(HttpHeaders.locationHeader);
    if (response.isRedirect && location != null) {
      await response.drain<void>().timeout(_connectionTimeout);
      url = url.resolve(location);
      continue;
    }
    if (response.statusCode != HttpStatus.ok ||
        (response.contentLength >= 0 &&
            response.contentLength != release.size)) {
      throw const FormatException('Unexpected GitHub download response');
    }
    final file = await installer.open(mode: FileMode.write);
    try {
      var received = 0;
      onProgress(UpdatePhase.downloading, 0);
      await for (final chunk in response.timeout(_connectionTimeout)) {
        received += chunk.length;
        if (received > release.size) {
          throw const FormatException('Update exceeds its published size');
        }
        await file.writeFrom(chunk);
        onProgress(UpdatePhase.downloading, received / release.size);
      }
      if (received != release.size) {
        throw const FormatException('Incomplete update download');
      }
    } finally {
      await file.close();
    }
    return;
  }
  throw const FormatException('Too many GitHub download redirects');
}
