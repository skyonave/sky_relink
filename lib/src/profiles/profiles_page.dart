import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../ui/relink_theme.dart';
import 'profile.dart';
import 'profile_import.dart';
import 'profile_row.dart';

class ProfilesPage extends StatelessWidget {
  const ProfilesPage({
    required this.profiles,
    required this.selectedId,
    required this.onSelected,
    required this.onImported,
    required this.canImport,
    required this.canDelete,
    required this.onDeleted,
    this.error,
    this.installationId,
    this.onRefreshed,
    this.canRefresh = true,
    this.loader = importProfiles,
    super.key,
  });

  final List<Profile> profiles;
  final String? selectedId;
  final bool Function(Profile) canDelete;
  final Future<void> Function(Profile) onDeleted;
  final String? error;
  final ValueChanged<Profile> onSelected;
  final ValueChanged<List<Profile>> onImported;
  final bool canImport;
  final Future<String> Function()? installationId;
  final Future<void> Function(SubscriptionSource, List<Profile>)? onRefreshed;
  final bool canRefresh;
  final ProfileLoader loader;

  @override
  Widget build(BuildContext context) {
    final groups = <SubscriptionSource, List<Profile>>{};
    final manual = <Profile>[];
    for (final profile in profiles) {
      if (profile.subscription case final source?) {
        (groups[source] ??= []).add(profile);
      } else {
        manual.add(profile);
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr(TextId.profiles),
                style: const TextStyle(fontSize: 24),
              ),
            ),
            OutlinedButton.icon(
              onPressed: canImport
                  ? () async {
                      final imported = await showDialog<List<Profile>>(
                        context: context,
                        barrierDismissible: false,
                        builder: (context) =>
                            _ImportDialog(installationId, loader: loader),
                      );
                      if (imported != null && context.mounted)
                        onImported(imported);
                    }
                  : null,
              icon: const Icon(Icons.add, size: 16),
              label: Text(tr(TextId.importLabel)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (error case final message?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(message, style: const TextStyle(color: accent)),
          ),
        if (profiles.isEmpty)
          Text(tr(TextId.noProfiles), style: const TextStyle(color: muted)),
        if (groups.isNotEmpty) ...[
          Text(tr(TextId.subscriptions), style: const TextStyle(color: muted)),
          for (final entry in groups.entries) ...[
            const SizedBox(height: 8),
            _SubscriptionRefresh(
              key: ValueKey(entry.key.id),
              source: entry.key,
              url: entry.value
                  .map((p) => p.subscriptionUrl)
                  .nonNulls
                  .firstOrNull,
              installationId: installationId,
              loader: loader,
              onRefreshed: canRefresh ? onRefreshed : null,
            ),
            const SizedBox(height: 5),
            _profileList(context, entry.value),
          ],
        ],
        if (manual.isNotEmpty) ...[
          if (groups.isNotEmpty) const SizedBox(height: 16),
          Text(
            tr(TextId.individualProfiles),
            style: const TextStyle(color: muted),
          ),
          const SizedBox(height: 8),
          _profileList(context, manual),
        ],
      ],
    );
  }

  Widget _profileList(BuildContext context, List<Profile> profiles) => Panel(
    child: Column(
      children: [
        for (final (index, profile) in profiles.indexed) ...[
          if (index > 0) const Divider(),
          ProfileRow(
            profile: profile,
            selected: profile.id == selectedId,
            onTap: () => onSelected(profile),
            onDelete: canDelete(profile)
                ? () => _confirmDelete(context, profile)
                : null,
            showDelete: true,
          ),
        ],
      ],
    ),
  );

  Future<void> _confirmDelete(BuildContext context, Profile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(tr(TextId.removeProfileTitle)),
        content: Text(profile.name),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr(TextId.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr(TextId.delete)),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) await onDeleted(profile);
  }
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog(
    this.installationId, {
    this.source,
    this.loader = importProfiles,
  });
  final Future<String> Function()? installationId;
  final SubscriptionSource? source;
  final ProfileLoader loader;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  String _input = '';
  String? _error;
  bool _busy = false;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final profiles = await widget.loader(
        _input,
        installationId: widget.installationId,
      );
      if (widget.source != null &&
          profiles.any((p) => p.subscription?.id != widget.source!.id)) {
        throw ProfileImportError(tr(TextId.subscriptionSourceMismatch));
      }
      if (mounted) Navigator.of(context).pop(profiles);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (error) {
          ProfileImportError(:final message) => message,
          FormatException() => tr(TextId.importInputRequired),
          _ => tr(TextId.subscriptionLoadFailed),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      actionsPadding: const EdgeInsets.all(16),
      backgroundColor: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(7),
        side: const BorderSide(color: border),
      ),
      title: Text(
        tr(
          widget.source == null
              ? TextId.importProfile
              : TextId.refreshSubscription,
        ),
        style: const TextStyle(fontSize: 22),
      ),
      content: SizedBox(
        width: 320,
        child: TextField(
          enabled: !_busy,
          onChanged: (value) => setState(() => _input = value),
          minLines: 3,
          maxLines: 4,
          style: controlTextStyle,
          decoration: InputDecoration(
            hintText: tr(TextId.linkOrConfiguration),
            helperText: widget.source == null
                ? null
                : tr(TextId.subscriptionLinkRequired),
            helperMaxLines: 4,
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(tr(TextId.cancel)),
        ),
        FilledButton(
          onPressed: _busy || _input.trim().isEmpty ? null : _submit,
          child: Text(_busy ? tr(TextId.loading) : tr(TextId.importAction)),
        ),
      ],
    ),
  );
}

class _SubscriptionRefresh extends StatefulWidget {
  const _SubscriptionRefresh({
    required this.source,
    required this.url,
    required this.installationId,
    required this.loader,
    required this.onRefreshed,
    super.key,
  });
  final SubscriptionSource source;
  final String? url;
  final Future<String> Function()? installationId;
  final ProfileLoader loader;
  final Future<void> Function(SubscriptionSource, List<Profile>)? onRefreshed;
  @override
  State<_SubscriptionRefresh> createState() => _SubscriptionRefreshState();
}

class _SubscriptionRefreshState extends State<_SubscriptionRefresh> {
  bool _busy = false;
  bool _loading = false;
  String? _message;
  bool _failed = false;

  Future<void> _refresh() async {
    final apply = widget.onRefreshed;
    if (_busy || apply == null) return;
    setState(() {
      _busy = true;
      _loading = widget.url != null;
      _message = null;
    });
    try {
      final profiles = widget.url == null
          ? await showDialog<List<Profile>>(
              context: context,
              barrierDismissible: false,
              builder: (_) => _ImportDialog(
                widget.installationId,
                source: widget.source,
                loader: widget.loader,
              ),
            )
          : await widget.loader(
              widget.url!,
              installationId: widget.installationId,
            );
      if (profiles == null || !mounted) return;
      setState(() => _loading = true);
      if (profiles.isEmpty ||
          profiles.any((p) => p.subscription?.id != widget.source.id)) {
        throw ProfileImportError(tr(TextId.subscriptionSourceMismatch));
      }
      await apply(widget.source, profiles);
      if (mounted)
        setState(() {
          _message = tr(TextId.subscriptionUpdated);
          _failed = false;
        });
    } catch (error) {
      if (mounted)
        setState(() {
          _failed = true;
          _message = error is ProfileImportError
              ? error.message
              : tr(TextId.subscriptionLoadFailed);
        });
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
          _loading = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(widget.source.host, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _busy || widget.onRefreshed == null ? null : _refresh,
            icon: _loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 16),
            label: Text(tr(_busy ? TextId.loading : TextId.refresh)),
          ),
        ],
      ),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            _message!,
            style: TextStyle(color: _failed ? accent : muted),
          ),
        ),
    ],
  );
}
