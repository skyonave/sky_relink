import '../connection/relink_log.dart';
import '../sessions/session.dart';

final class AdvancedState {
  const AdvancedState({
    this.entries = const [],
    this.engineLogsUnreadable = false,
    this.tunnelAddress,
    this.version,
    this.routedSessions,
  });

  final List<RelinkLog> entries;
  final bool engineLogsUnreadable;
  final String? tunnelAddress, version;
  final List<NetworkSession>? routedSessions;

  Map<String, Object?> toMessage() => {
    'logs': [
      for (final entry in entries)
        [
          entry.time.millisecondsSinceEpoch,
          entry.source.index,
          entry.level.index,
          entry.message,
        ],
    ],
    'unreadable': engineLogsUnreadable,
    'tunnelAddress': tunnelAddress,
    'version': version,
    'routedSessions': routedSessions?.map((row) => row.toMessage()).toList(),
  };

  factory AdvancedState.fromMessage(Map<Object?, Object?>? value) {
    if (value == null) return const AdvancedState();
    return AdvancedState(
      entries: [
        for (final row in value['logs'] as List? ?? const [])
          if (row
              case [
                final int time,
                final int source,
                final int level,
                final String message,
              ]
              when source >= 0 &&
                  source < LogSource.values.length &&
                  level >= 0 &&
                  level < LogLevel.values.length)
            RelinkLog(
              DateTime.fromMillisecondsSinceEpoch(time),
              LogSource.values[source],
              LogLevel.values[level],
              message,
            ),
      ],
      engineLogsUnreadable: value['unreadable'] == true,
      tunnelAddress: value['tunnelAddress'] as String?,
      version: value['version'] as String?,
      routedSessions: (value['routedSessions'] as List?)
          ?.map(NetworkSession.fromMessage)
          .nonNulls
          .toList(),
    );
  }
}
