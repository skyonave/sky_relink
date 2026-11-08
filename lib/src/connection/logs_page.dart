import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/relink_theme.dart';
import 'relink_log.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({
    required this.entries,
    required this.onRefresh,
    required this.engineLogsUnreadable,
    super.key,
  });

  final List<RelinkLog> entries;
  final VoidCallback onRefresh;
  final bool engineLogsUnreadable;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  final _sources = LogSource.values.toSet();
  final _levels = LogLevel.values.toSet();

  @override
  Widget build(BuildContext context) {
    final visible = widget.entries.reversed
        .where(
          (entry) =>
              _sources.contains(entry.source) && _levels.contains(entry.level),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Text('Логи', style: TextStyle(fontSize: 24))),
            IconButton(
              tooltip: 'Обновить',
              onPressed: widget.onRefresh,
              icon: const Icon(Icons.refresh, size: 18),
            ),
            IconButton(
              tooltip: 'Копировать',
              onPressed: visible.isEmpty
                  ? null
                  : () => Clipboard.setData(
                      ClipboardData(
                        text: visible
                            .map((entry) => entry.formatted)
                            .join('\n'),
                      ),
                    ),
              icon: const Icon(Icons.copy_outlined, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            spacing: 24,
            runSpacing: 6,
            children: [
              _LogFilter(
                label: 'Источник',
                options: {
                  for (final source in LogSource.values) source: source.label,
                },
                selected: _sources,
                onToggle: (value, checked) => setState(() {
                  if (checked) {
                    _sources.add(value);
                  } else {
                    _sources.remove(value);
                  }
                }),
              ),
              _LogFilter(
                label: 'Уровень',
                options: const {
                  LogLevel.debug: 'DEBUG',
                  LogLevel.info: 'INFO',
                  LogLevel.warning: 'WARN',
                  LogLevel.error: 'ERROR',
                },
                selected: _levels,
                onToggle: (value, checked) => setState(() {
                  if (checked) {
                    _levels.add(value);
                  } else {
                    _levels.remove(value);
                  }
                }),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (widget.engineLogsUnreadable)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Не удалось прочитать логи движка.',
              style: TextStyle(color: muted),
            ),
          ),
        Expanded(
          child: Panel(
            child: visible.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Нет записей', style: TextStyle(color: muted)),
                  )
                : ListView.separated(
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (context, index) {
                      final entry = visible[index];
                      final level = switch (entry.level) {
                        LogLevel.warning => 'WARN',
                        _ => entry.level.name.toUpperCase(),
                      };
                      final color = switch (entry.level) {
                        LogLevel.error => const Color(0xffd49c91),
                        LogLevel.warning => accent,
                        _ => muted,
                      };
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 80,
                              child: Text(
                                entry.timeLabel,
                                style: const TextStyle(color: muted),
                              ),
                            ),
                            SizedBox(
                              width: 58,
                              child: Text(
                                level,
                                style: TextStyle(color: color),
                              ),
                            ),
                            SizedBox(
                              width: 84,
                              child: Text(
                                entry.source.label,
                                style: const TextStyle(color: muted),
                              ),
                            ),
                            Expanded(child: SelectableText(entry.message)),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _LogFilter<T extends Enum> extends StatelessWidget {
  const _LogFilter({
    required this.label,
    required this.options,
    required this.selected,
    required this.onToggle,
  });

  final String label;
  final Map<T, String> options;
  final Set<T> selected;
  final void Function(T, bool) onToggle;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: muted)),
      Wrap(
        spacing: 8,
        children: [
          for (final entry in options.entries)
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () => onToggle(entry.key, !selected.contains(entry.key)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    value: selected.contains(entry.key),
                    onChanged: (value) => onToggle(entry.key, value ?? false),
                  ),
                  Text(entry.value),
                  const SizedBox(width: 4),
                ],
              ),
            ),
        ],
      ),
    ],
  );
}
