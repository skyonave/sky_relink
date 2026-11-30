import 'dart:io';

import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../ui/relink_theme.dart';
import 'profile.dart';

class ProfileRow extends StatelessWidget {
  const ProfileRow({
    required this.profile,
    required this.onTap,
    this.selected,
    this.onDelete,
    this.showDelete = false,
    super.key,
  });

  final Profile profile;
  final VoidCallback onTap;
  final bool? selected;
  final VoidCallback? onDelete;
  final bool showDelete;

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid || Platform.isIOS) {
      final active = selected == true;
      return Semantics(
        selected: selected,
        child: ListTile(
          contentPadding: const EdgeInsets.only(left: 16, right: 6),
          minVerticalPadding: 12,
          selected: active,
          selectedTileColor: const Color(0xff28251f),
          selectedColor: foreground,
          leading: Icon(
            active ? Icons.check_circle : Icons.circle_outlined,
            color: active ? accent : muted,
            size: 22,
          ),
          title: Text(
            profile.name,
            style: const TextStyle(fontSize: 21),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${profile.protocol} · ${profile.endpoint}',
            style: const TextStyle(color: muted, fontSize: 16),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: onTap,
          trailing: showDelete
              ? IconButton(
                  tooltip: tr(TextId.removeNamedProfile, [profile.name]),
                  onPressed: onDelete,
                  icon: const Icon(
                    Icons.delete_outline,
                    color: muted,
                    size: 20,
                  ),
                )
              : null,
        ),
      );
    }
    return Semantics(
      selected: selected,
      child: Ink(
        color: selected == true ? raised : Colors.transparent,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        switch (selected) {
                          null => Icons.dns_outlined,
                          true => Icons.check_circle_outline,
                          false => Icons.circle_outlined,
                        },
                        color: selected == true ? accent : muted,
                        size: 17,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.name,
                              style: const TextStyle(fontSize: 17),
                            ),
                            Text(
                              profile.endpoint,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: raised,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: border),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          child: Text(
                            profile.protocol,
                            style: const TextStyle(fontSize: 14, color: muted),
                          ),
                        ),
                      ),
                      if (selected == null) ...[
                        const SizedBox(width: 5),
                        const Icon(Icons.chevron_right, size: 18, color: muted),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (showDelete)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: IconButton(
                  onPressed: onDelete,
                  tooltip: tr(TextId.removeNamedProfile, [profile.name]),
                  iconSize: 17,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
