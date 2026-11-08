enum LogLevel { debug, info, warning, error }

enum LogSource {
  relink('Relink'),
  windows('Windows'),
  amnezia('AmneziaWG'),
  mihomo('mihomo'),
  singBox('sing-box');

  const LogSource(this.label);
  final String label;
}

final class RelinkLog {
  const RelinkLog(this.time, this.source, this.level, this.message);

  RelinkLog.now(this.source, this.level, this.message) : time = DateTime.now();

  final DateTime time;
  final LogSource source;
  final LogLevel level;
  final String message;

  String get timeLabel => time.toLocal().toIso8601String().substring(11, 19);
  String get formatted =>
      '$timeLabel  ${level.name.toUpperCase()}  ${source.label}  $message';
}
