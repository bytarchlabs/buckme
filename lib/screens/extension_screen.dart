import 'package:flutter/material.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/runtime.dart';
import 'package:buckme_savings/models/media_link.dart';
import 'package:buckme_savings/screens/native_media_center.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Renders one installed extension's UI inline: the runtime interprets the
/// bundle's entrypoint and this screen hosts the resulting widget. A load
/// failure or a crash inside the extension shows an error card, never a
/// white screen, and never takes the host app down with it.
class ExtensionScreen extends StatefulWidget {
  const ExtensionScreen({
    super.key,
    required this.extensionId,
    this.showBack,
    this.media,
  });

  final String extensionId;

  /// A shared media link to open once the extension's media center loads.
  final MediaOpenRequest? media;

  /// Whether to offer a back arrow. Null (the default) means: yes when the
  /// extension was pushed as a page, no when it is one of the nav-bar tabs.
  final bool? showBack;

  @override
  State<ExtensionScreen> createState() => _ExtensionScreenState();
}

class _ExtensionScreenState extends State<ExtensionScreen> {
  bool _loading = true;
  String? _error;
  Widget? _extensionWidget;
  String _title = 'Extension';
  bool _nativeMedia = false;
  ExtensionManifest? _nativeManifest;
  Map<String, String>? _nativeSources;
  ExtensionGrants? _nativeGrants;
  // The extension draws its own app bar, so the host must not add a second
  // one on top. Decided from the rendered tree (the extension root is often a
  // StatefulWidget whose Scaffold lives deeper), not from the root's type.
  bool _extensionOwnsChrome = false;
  // The extension's own Scaffold already has an app bar.
  bool _extensionHasBar = false;
  // The extension should get a back arrow, injected into its bars.
  bool _backInjected = false;
  final GlobalKey _extensionKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// True when the extension is opened as a pushed page (not a nav-bar tab),
  /// so it needs a way back.
  bool get _needsBack {
    if (widget.showBack == false) return false;
    if (!Navigator.canPop(context)) return false;
    final ext = ExtensionManager.instance.byId(widget.extensionId);
    if (ext != null &&
        ext.manifest.contributions.firstInSlot('nav.item') != null) {
      return false; // It is a tab: there is nothing to go back to.
    }
    return true;
  }

  /// Looks at the extension's rendered subtree: does it own the whole page
  /// (a Scaffold), and does that Scaffold already have an app bar? A bar-less
  /// Scaffold leaves the host free to add one with the back arrow.
  void _detectOwnChrome() {
    if (!mounted) return;
    final ctx = _extensionKey.currentContext;
    if (ctx == null) return;
    bool? rootScaffoldHasBar;
    void visit(Element e) {
      if (rootScaffoldHasBar != null) return;
      final w = e.widget;
      if (w is Scaffold) {
        rootScaffoldHasBar = w.appBar != null;
        return;
      }
      e.visitChildren(visit);
    }

    ctx.visitChildElements(visit);
    final found = rootScaffoldHasBar != null;
    final hasBar = rootScaffoldHasBar ?? false;
    if (found != _extensionOwnsChrome ||
        hasBar != _extensionHasBar ||
        _backInjected != _needsBack) {
      setState(() {
        _extensionOwnsChrome = found;
        _extensionHasBar = hasBar;
        _backInjected = _needsBack;
      });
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
      if (ext.manifest.contributions.firstInSlot('native.media') != null) {
        if (!mounted) return;
        setState(() {
          _nativeMedia = true;
          _nativeManifest = ext.manifest;
          _nativeSources = ext.sources;
          _nativeGrants = grants;
          _loading = false;
        });
        return;
      }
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
    if (_nativeMedia &&
        _nativeManifest != null &&
        _nativeSources != null &&
        _nativeGrants != null) {
      return NativeMediaCenterScreen(
        manifest: _nativeManifest!,
        sources: _nativeSources!,
        grants: _nativeGrants!,
        showBack: Navigator.canPop(context),
        initialRequest: widget.media,
      );
    }
    final showHostBar = !_extensionOwnsChrome || _loading || _error != null;
    Widget extension = _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
            ? _errorCard()
            : KeyedSubtree(
                key: _extensionKey,
                child: _extensionWidget ?? const SizedBox.shrink(),
              );
    // The extension brings its own Scaffold: give it a way back (when it is
    // a pushed page and has not provided one itself).
    if (!showHostBar && _backInjected) {
      extension = _WithBackButton(child: extension);
    }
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

/// Injects a back arrow into an extension's own chrome when it was opened as
/// a pushed page but draws no way back.
///
/// It walks the built widget tree and, wherever it finds an [AppBar] without
/// a leading widget, gives it an automatic back button (or replaces a useless
/// one when the page cannot pop). A [Scaffold] with no app bar at all gets a
/// transparent one holding just the arrow. Everything else is returned as is.
class _WithBackButton extends StatelessWidget {
  const _WithBackButton({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _inject(child, context) ?? const SizedBox.shrink();
}

/// Like [_inject], for a child slot that must not be null.
Widget _injectChild(Widget? child, BuildContext context) =>
    _inject(child, context) ?? child ?? const SizedBox.shrink();

Widget? _inject(Widget? widget, BuildContext context) {
  if (widget == null) return null;
  if (widget is AppBar) {
    final canPop = Navigator.canPop(context);
    final leading = widget.leading;
    if (leading != null || canPop) {
      return AppBar(
        leading: leading != null
            ? (canPop
                ? leading
                : const SizedBox.shrink()) // hard-coded back with nowhere to go
            : (widget.automaticallyImplyLeading
                ? const BackButton()
                : IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.maybePop(context),
                  )),
        title: widget.title,
        actions: widget.actions,
        backgroundColor: widget.backgroundColor,
        elevation: widget.elevation,
        scrolledUnderElevation: widget.scrolledUnderElevation,
        foregroundColor: widget.foregroundColor,
        centerTitle: widget.centerTitle,
        bottom: widget.bottom,
        toolbarHeight: widget.toolbarHeight,
      );
    }
    return widget;
  }
  // A Scaffold with no bar gets a transparent one holding only the arrow.
  if (widget is Scaffold && widget.appBar == null) {
    return Scaffold(
      backgroundColor: widget.backgroundColor,
      resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.maybePop(context),
              )
            : null,
      ),
      body: widget.body,
      floatingActionButton: widget.floatingActionButton,
      bottomNavigationBar: widget.bottomNavigationBar,
      floatingActionButtonLocation: widget.floatingActionButtonLocation,
      drawer: widget.drawer,
      endDrawer: widget.endDrawer,
    );
  }
  // Common containers, so the walk can reach a bar nested inside them.
  if (widget is Column) {
    return Column(
      key: widget.key,
      mainAxisAlignment: widget.mainAxisAlignment,
      mainAxisSize: widget.mainAxisSize,
      crossAxisAlignment: widget.crossAxisAlignment,
      textDirection: widget.textDirection,
      verticalDirection: widget.verticalDirection,
      textBaseline: widget.textBaseline,
      children: [for (final c in widget.children) _injectChild(c, context)],
    );
  }
  if (widget is Row) {
    return Row(
      key: widget.key,
      mainAxisAlignment: widget.mainAxisAlignment,
      mainAxisSize: widget.mainAxisSize,
      crossAxisAlignment: widget.crossAxisAlignment,
      textDirection: widget.textDirection,
      verticalDirection: widget.verticalDirection,
      textBaseline: widget.textBaseline,
      children: [for (final c in widget.children) _injectChild(c, context)],
    );
  }
  if (widget is Padding) {
    return Padding(
      padding: widget.padding,
      child: _injectChild(widget.child, context),
    );
  }
  if (widget is Expanded) {
    return Expanded(
      flex: widget.flex,
      child: _injectChild(widget.child, context),
    );
  }
  if (widget is Flexible) {
    return Flexible(
      flex: widget.flex,
      fit: widget.fit,
      child: _injectChild(widget.child, context),
    );
  }
  if (widget is SizedBox) {
    final c = widget.child;
    return c == null
        ? widget
        : SizedBox(
            width: widget.width,
            height: widget.height,
            child: _injectChild(c, context),
          );
  }
  if (widget is Container) {
    final c = widget.child;
    // Container has no width/height getters: they live in its constraints.
    final constraints = widget.constraints;
    return c == null
        ? widget
        : Container(
            key: widget.key,
            alignment: widget.alignment,
            padding: widget.padding,
            color: widget.color,
            decoration: widget.decoration,
            constraints: constraints,
            margin: widget.margin,
            child: _injectChild(c, context),
          );
  }
  if (widget is SafeArea) {
    return SafeArea(
      key: widget.key,
      top: widget.top,
      bottom: widget.bottom,
      left: widget.left,
      right: widget.right,
      minimum: widget.minimum,
      child: _injectChild(widget.child, context),
    );
  }
  if (widget is KeyedSubtree) {
    return KeyedSubtree(
        key: widget.key,
        child: _inject(widget.child, context) ?? widget.child);
  }
  return widget;
}
