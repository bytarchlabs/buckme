// Extension slots: places in the app's own screens where installed
// extensions can show their own content, with no manifest declaration and
// no extra permission. Every enabled extension is offered the slot; one
// that does not define `buildSlot` / `slotData` simply contributes nothing.
//
// Two contribution kinds are supported:
//  * widget  - `Widget buildSlot(BuildContext context, String slot,
//               String argsJson)` returns a widget built from the Flutter
//               bridge (full freedom, laid out by the extension).
//  * data    - `String slotData(String slot, String argsJson)` returns JSON
//               `{"items":[{"title","subtitle","icon","color","route"}]}`
//               and the host renders those with its own native rows.

import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:buckme_savings/extensions/icon_names.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/runtime.dart';
import 'package:buckme_savings/theme/app_theme.dart';

class ExtensionSlot extends StatefulWidget {
  const ExtensionSlot({super.key, required this.slot, this.args = const {}});

  final String slot;
  final Map<String, dynamic> args;

  @override
  State<ExtensionSlot> createState() => _ExtensionSlotState();
}

class _ExtensionSlotState extends State<ExtensionSlot> {
  List<Widget> _children = const [];
  bool _loading = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    ExtensionManager.instance.revision.addListener(_reload);
    _load();
  }

  @override
  void dispose() {
    ExtensionManager.instance.revision.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final out = <Widget>[];
    final argsJson = jsonEncode(widget.args);
    final installed = ExtensionManager.instance.installed;
    for (final ext in installed) {
      if (!ext.enabled) continue;
      try {
        // Most installed extensions do not implement a slot entry point at
        // all. Checking that first avoids starting the interpreter for them
        // on the UI isolate, which stalled the host list for seconds.
        if (!await ExtensionRuntime.instance.supportsSlot(
          manifest: ext.manifest,
          sources: ext.sources,
        )) {
          continue;
        }
        final grants =
            await ExtensionManager.instance.grantsFor(ext.manifest.id);
        final built = await ExtensionRuntime.instance.buildSlot(
          manifest: ext.manifest,
          sources: ext.sources,
          grants: grants,
          context: context,
          slot: widget.slot,
          argsJson: argsJson,
        );
        if (built != null) {
          out.add(built);
          continue;
        }
        final data = await ExtensionRuntime.instance.slotData(
          manifest: ext.manifest,
          sources: ext.sources,
          grants: grants,
          slot: widget.slot,
          argsJson: argsJson,
        );
        if (data != null && data.trim().isNotEmpty) {
          out.addAll(_rows(data));
        }
      } catch (_) {
        // A broken contribution never breaks the host screen.
      }
      if (!mounted || generation != _generation) return;
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _children = out;
      _loading = false;
    });
  }

  List<Widget> _rows(String json) {
    final rows = <Widget>[];
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map) return rows;
      final items = decoded['items'];
      if (items is! List) return rows;
      for (final raw in items) {
        if (raw is! Map) continue;
        final title = '${raw['title'] ?? ''}'.trim();
        final subtitle = '${raw['subtitle'] ?? ''}'.trim();
        if (title.isEmpty && subtitle.isEmpty) continue;
        final icon = bridgedIconByName('${raw['icon'] ?? ''}');
        final color = contributionColor(
          '${raw['color'] ?? ''}',
          accent: AppTheme.accent,
        );
        final route = '${raw['route'] ?? ''}'.trim();
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(14),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                leading: Icon(icon ?? Icons.extension_rounded, color: color),
                title: Text(
                  title,
                  style: const TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: subtitle.isEmpty
                    ? null
                    : Text(
                        subtitle,
                        style: const TextStyle(color: AppTheme.textMuted),
                      ),
                onTap: route.isEmpty
                    ? null
                    : () => Navigator.of(context).pushNamed(route),
              ),
            ),
          ),
        );
      }
    } catch (_) {}
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _children,
    );
  }
}