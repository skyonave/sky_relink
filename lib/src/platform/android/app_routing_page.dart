import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/relink_strings.dart';

class AndroidAppRoutes {
  const AndroidAppRoutes(this.direct, this.packages);
  final bool direct;
  final Set<String> packages;
  static const channel = MethodChannel('dev.skyonet.sky_relink/app_routing');

  Future<void> save() => channel.invokeMethod('save', {
    'direct': direct,
    'packages': packages.toList(),
  });
}

typedef AppChoice = ({String id, String name});
typedef RouteEdit = ({AndroidAppRoutes before, AndroidAppRoutes after});

class AppRoutingPage extends StatefulWidget {
  const AppRoutingPage({super.key});
  @override
  State<AppRoutingPage> createState() => _AppRoutingPageState();
}

class _AppRoutingPageState extends State<AppRoutingPage> {
  AndroidAppRoutes? original;
  bool direct = false, failed = false;
  final selected = <String>{};
  List<AppChoice> apps = [];
  String search = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => failed = false);
    try {
      final data = (await AndroidAppRoutes.channel
          .invokeMapMethod<String, dynamic>('load'))!;
      final stored = (data['packages'] as List).cast<String>().toSet();
      final installed = <String, String>{
        for (final app in data['applications'] as List)
          app['id'] as String: app['name'] as String,
      };
      for (final id in stored) {
        installed.putIfAbsent(id, () => id);
      }
      if (!mounted) return;
      setState(() {
        original = AndroidAppRoutes(data['direct'] as bool, stored);
        direct = original!.direct;
        selected.addAll(stored);
        apps = [for (final e in installed.entries) (id: e.key, name: e.value)];
      });
    } on PlatformException {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = apps
        .where(
          (a) =>
              a.name.toLowerCase().contains(search) ||
              a.id.toLowerCase().contains(search),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(TextId.appRoutes)),
        actions: [
          TextButton(
            onPressed: original == null
                ? null
                : () => Navigator.pop(context, (
                    before: original!,
                    after: AndroidAppRoutes(direct, selected),
                  )),
            child: Text(tr(TextId.save)),
          ),
        ],
      ),
      body: original == null
          ? Center(
              child: failed
                  ? TextButton(onPressed: load, child: Text(tr(TextId.retry)))
                  : const CircularProgressIndicator(),
            )
          : SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(tr(TextId.defaultRoute)),
                        const SizedBox(height: 8),
                        SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(
                              value: false,
                              label: Text(tr(TextId.vpnRoute)),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text(tr(TextId.directRoute)),
                            ),
                          ],
                          selected: {direct},
                          onSelectionChanged: (v) =>
                              setState(() => direct = v.single),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          tr(
                            direct
                                ? TextId.onlyCheckedVpn
                                : TextId.checkedDirect,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            hintText: tr(TextId.findApp),
                          ),
                          onChanged: (v) =>
                              setState(() => search = v.trim().toLowerCase()),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, i) {
                        final app = visible[i];
                        return CheckboxListTile(
                          title: Text(app.name),
                          subtitle: Text(app.id),
                          value: selected.contains(app.id),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              selected.add(app.id);
                            } else {
                              selected.remove(app.id);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
