enum ConnectionMode {
  direct('Прямой'),
  tunnel('Туннель'),
  rules('Правила');

  const ConnectionMode(this.label);
  final String label;
}
