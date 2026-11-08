import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'relink_theme.dart';

class DesktopSelect<T> extends StatefulWidget {
  const DesktopSelect({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.disabled = const {},
    this.width = 148,
    super.key,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final Set<T> disabled;
  final double width;

  @override
  State<DesktopSelect<T>> createState() => _DesktopSelectState<T>();
}

class _DesktopSelectState<T> extends State<DesktopSelect<T>> {
  final _buttonFocus = FocusNode();

  @override
  void dispose() {
    _buttonFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DesktopSelect(
      :label,
      :value,
      :options,
      :onChanged,
      :disabled,
      :width,
    ) = widget;
    return SizedBox(
      width: width,
      child: MenuAnchor(
        childFocusNode: _buttonFocus,
        onClose: () {
          if (mounted && widget.onChanged != null) _buttonFocus.requestFocus();
        },
        alignmentOffset: const Offset(0, 4),
        consumeOutsideTap: true,
        style: MenuStyle(
          alignment: AlignmentDirectional.bottomStart,
          backgroundColor: const WidgetStatePropertyAll(surface),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          minimumSize: WidgetStatePropertyAll(Size(width, 0)),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(5),
              side: const BorderSide(color: border),
            ),
          ),
        ),
        menuChildren: [
          for (final item in options.entries)
            Semantics(
              selected: item.key == value,
              child: MenuItemButton(
                autofocus: item.key == value,
                onPressed: disabled.contains(item.key) || onChanged == null
                    ? null
                    : () => onChanged(item.key),
                style: MenuItemButton.styleFrom(
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  foregroundColor: foreground,
                  textStyle: controlTextStyle,
                ),
                leadingIcon: SizedBox(
                  width: 15,
                  child: item.key == value
                      ? const Icon(Icons.check, size: 15, color: accent)
                      : null,
                ),
                child: Text(item.value),
              ),
            ),
        ],
        builder: (context, controller, child) {
          void toggle() =>
              controller.isOpen ? controller.close() : controller.open();
          return CallbackShortcuts(
            bindings: {
              if (controller.isOpen)
                const SingleActivator(LogicalKeyboardKey.escape):
                    controller.close,
              if (onChanged != null)
                const SingleActivator(LogicalKeyboardKey.arrowDown):
                    controller.open,
            },
            child: Tooltip(
              message: label,
              child: OutlinedButton(
                focusNode: _buttonFocus,
                onPressed: onChanged == null ? null : toggle,
                style: OutlinedButton.styleFrom(
                  alignment: AlignmentDirectional.centerStart,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  textStyle: controlTextStyle,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        options[value]!,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      controller.isOpen ? Icons.expand_less : Icons.expand_more,
                      size: 15,
                      color: muted,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
