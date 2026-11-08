import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../connection/relink_log.dart';

Future<List<RelinkLog>> readAwgLog(File file) async {
  if (!await file.exists() || await file.length() != 8 + 2048 * 520) return [];
  final bytes = await file.readAsBytes();
  if (bytes.length != 8 + 2048 * 520) return [];
  final data = ByteData.sublistView(bytes);
  if (data.getUint32(0, Endian.little) != 0xbadbabe) return [];
  final entries = <RelinkLog>[];
  for (var offset = 8; offset < bytes.length; offset += 520) {
    final ns = data.getInt64(offset, Endian.little);
    if (ns <= 0) continue;
    final end = bytes.indexOf(0, offset + 8);
    final limit = offset + 520;
    final message = utf8
        .decode(
          Uint8List.sublistView(
            bytes,
            offset + 8,
            end < 0 || end > limit ? limit : end,
          ),
          allowMalformed: true,
        )
        .trim();
    if (message.isEmpty) continue;
    final sanitized = message
        .replaceAll(
          RegExp(
            r'(private[_ ]?key|preshared[_ ]?key|headerprotectionkey)\s*[:=].*',
            caseSensitive: false,
          ),
          '[redacted]',
        )
        .replaceAll(RegExp(r'[A-Za-z0-9+/_-]{40,}={0,2}'), '[redacted]');
    final lower = sanitized.toLowerCase();
    final level = lower.contains('did not complete') || lower.contains('retry')
        ? LogLevel.warning
        : lower.contains('failed') || lower.contains('error')
        ? LogLevel.error
        : lower.contains('routine:')
        ? LogLevel.debug
        : LogLevel.info;
    entries.add(
      RelinkLog(
        DateTime.fromMillisecondsSinceEpoch(ns ~/ 1000000),
        LogSource.amnezia,
        level,
        sanitized,
      ),
    );
  }
  entries.sort((a, b) => a.time.compareTo(b.time));
  return entries.length > 120 ? entries.sublist(entries.length - 120) : entries;
}
