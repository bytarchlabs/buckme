import 'package:flutter/material.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/runtime.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Renders one installed extension's UI inline: the runtime interprets the
/// bundle's entrypoint and this screen hosts the resulting widget. A load
/// failure or a crash inside the extension shows an error card, never a
/// white screen, and never takes the host app down with it.
class ExtensionScreen extends StatefulWidget {
  const ExtensionScreen({super.key, required this.extensionId});

  final String extensionId;

  @override
  State<ExtensionScreen> createState() => _ExtensionScreenState();
}

class _ExtensionScreenState extends State<ExtensionScreen> {
  bool _loading = true;
  String? _error;
  Widget? _extensionWidget;
  String _title = 'Extension';
  // The extension draws its own app bar, so the host must not add a second
  // one on top. Decided from the rendered tree (the extension root is often a
  // StatefulWidget whose Scaffold lives deeper), not from the root's type.
  bool _extensionOwnsChrome = false;
  final GlobalKey _extensionKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// Looks at the extension's rendered subtree for a Scaffold: an extension
  /// that builds one owns the whole page (its own header, which is often a
  /// plain Container rather than an AppBar), so the host bar would duplicate
  /// it.
  void _detectOwnChrome() {
    if (!mounted) return;
    final ctx = _extensionKey.currentContext;
    if (ctx == null) return;
    var found = false;
    void visit(Element e) {
      if (found) return;
      if (e.widget is Scaffold) {
        found = true;
        return;
      }
      e.visitChildren(visit);
    }

    ctx.visitChildElements(visit);
    if (found != _extensionOwnsChrome) {
      setState(() => _extensionOwnsChrome = found);
    }
  }

  Future<void> _load() async {
    final ext = ExtensionManager.instance.byId(widget.extensionId);
    if (!mounted) return;
    if (ext == null) {
      setState(() {
        _loading = false;
        _error = 'This extension is not installed.';
      });
      return;
    }
    if (!ext.enabled) {
      setState(() {
        _loading = false;
        _error = 'This extension is disabled. Enable it in Extensions.';
      });
      return;
    }
    setState(() => _title = ext.manifest.name);
    try {
      final grants =
          await ExtensionManager.instance.grantsFor(ext.manifest.id);
      final widget = ExtensionRuntime.instance.build(
        manifest: ext.manifest,
        sources: ext.sources,
        grants: grants,
        context: context,
      );
      if (!mounted) return;
      setState(() {
        _extensionWidget = widget;
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _detectOwnChrome());
    } on ExtensionLoadException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'The extension crashed while starting.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final showHostBar = !_extensionOwnsChrome || _loading || _error != null;
    final extension = _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
            ? _errorCard()
            : KeyedSubtree(
                key: _extensionKey,
                child: _extensionWidget ?? const SizedBox.shrink(),
              );
    // No host Scaffold when the extension brings its own: a second
    // Scaffold (even without an app bar) can draw over the extension's own
    // layout, e.g. with its own resize/padding behaviour.
    if (!showHostBar) return extension;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        title: Text(_title,
            style: const TextStyle(
                color: AppTheme.textDark,
                fontSize: 17,
                fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(top: false, child: extension),
    );
  }

  Widget _errorCard() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.extension_off_outlined,
                color: AppTheme.textMuted, size: 44),
            const SizedBox(height: 12),
            Text(_error ?? 'Could not load this extension.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            const Text(
                'The error was saved to this extension\'s log. You can '
                'uninstall it from Extensions.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}
