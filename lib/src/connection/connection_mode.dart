import '../localization/relink_strings.dart';

enum ConnectionMode {
  direct(TextId.directMode),
  tunnel(TextId.tunnelMode),
  rules(TextId.rulesMode);

  const ConnectionMode(this.text);
  final TextId text;
  String get label => tr(text);
}
