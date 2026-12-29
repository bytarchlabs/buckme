import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:buckme_savings/extensions/access_code.dart';
import 'package:buckme_savings/extensions/access_store.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/online_access.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/runtime.dart';
import 'package:buckme_savings/extensions/ui_mode.dart';
import 'package:buckme_savings/models/media_link.dart';
import 'package:buckme_savings/screens/native_media_center.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/extension_access_dialog.dart';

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

class _ExtensionScreenState extends State<ExtensionScreen>
    with WidgetsBindingObserver {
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

  // Subscription gate: the manifest has an `access` block and no valid code
  // is stored, so the extension must not be built at all.
  bool _accessLocked = false;
  ExtensionAccessStatus? _accessStatus;

  // Live online verification for subscription extensions. While it is not
  // verified, provider/network calls are blocked by the host API and the
  // native media center only shows the downloads tab.
  ExtensionOnlineSession? _onlineSession;
  ExtensionOnlinePhase _onlinePhase = ExtensionOnlinePhase.verifying;
  String _onlineMessage = '';
  ExtensionGrants? _onlineGrants;

  final GlobalKey _extensionKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ExtensionUiModeStore.revision.addListener(_onUiModeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    ExtensionUiModeStore.revision.removeListener(_onUiModeChanged);
    WidgetsBinding.instance.removeObserver(this);
    _stopOnlineSession();
    super.dispose();
  }

  /// The extension picked a different screen (hostSetUiMode).
  void _onUiModeChanged() {
    if (!mounted) return;
    _applyUiMode();
  }

  /// Shows the screen the extension asked for: its native media center or its
  /// own widget tree. Only extensions that can do both need this.
  Future<void> _applyUiMode() async {
    final ext = ExtensionManager.instance.byId(widget.extensionId);
    if (ext == null || !mounted) return;
    if (ext.manifest.contributions.firstInSlot('native.media') == null) return;
    if (ext.manifest.access != null &&
        !ExtensionOnlineAccess.instance.isVerified(ext.manifest.id)) {
      return;
    }
    final grants =
        await ExtensionManager.instance.grantsFor(ext.manifest.id);
    if (!mounted) return;
    final native = await _prefersNativeMedia(ext.manifest);
    if (!mounted) return;
    if (native) {
      setState(() {
        _extensionWidget = null;
        _nativeMedia = true;
        _nativeManifest = ext.manifest;
        _nativeSources = ext.sources;
        _nativeGrants = grants;
        _loading = false;
        _error = null;
      });
    } else {
      setState(() {
        _nativeMedia = false;
        _nativeManifest = null;
        _nativeSources = null;
        _nativeGrants = null;
      });
      _onlineGrants = grants;
      _buildExtension(ext.manifest, ext.sources, grants);
    }
  }

  /// True when the host should draw the native media center. An extension
  /// that also ships its own UI is asked with `{"op":"ui"}`: replying
  /// `{"ui":"own"}` shows its own widget tree instead.
  Future<bool> _prefersNativeMedia(ExtensionManifest manifest) async {
    if (manifest.contributions.firstInSlot('native.media') == null) {
      return false;
    }
    final chosen = ExtensionUiModeStore.modeFor(manifest.id);
    if (chosen == 'own') return false;
    if (chosen == 'native') return true;
    final ext = ExtensionManager.instance.byId(manifest.id);
    if (ext == null) return true;
    try {
      final grants = await ExtensionManager.instance.grantsFor(manifest.id);
      final raw = await ExtensionRuntime.instance.invokeMedia(
        manifest: manifest,
        sources: ext.sources,
        grants: grants,
        requestJson: '{"op":"ui"}',
      );
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['ui'] == 'own') return false;
    } catch (_) {}
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onlineSession?.recheckNow();
    }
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

  void _stopOnlineSession() {
    final session = _onlineSession;
    if (session == null) return;
    session.removeListener(_onOnlineChanged);
    _onlineSession = null;
    _onlinePhase = ExtensionOnlinePhase.verifying;
    _onlineMessage = '';
    ExtensionOnlineAccess.instance.end(widget.extensionId, session);
  }

  void _onOnlineChanged() {
    final session = _onlineSession;
    if (!mounted || session == null) return;
    final phase = session.phase;
    final message = session.message;
    if (phase == _onlinePhase && message == _onlineMessage) return;
    setState(() {
      _onlinePhase = phase;
      _onlineMessage = message;
    });
    if (phase == ExtensionOnlinePhase.verified) {
      if (!_nativeMedia && _extensionWidget == null && _error == null) {
        final ext = ExtensionManager.instance.byId(widget.extensionId);
        final grants = _onlineGrants;
        if (ext != null && grants != null) {
          _buildExtension(ext.manifest, ext.sources, grants);
        }
      }
    } else if (!_nativeMedia && _extensionWidget != null) {
      // Subscription extension is no longer verified: take its UI down and
      // let the host API gate reject anything it might still try to call.
      setState(() {
        _extensionWidget = null;
        _extensionOwnsChrome = false;
        _extensionHasBar = false;
        _backInjected = false;
      });
    }
  }

  void _buildExtension(
    ExtensionManifest manifest,
    Map<String, String> sources,
    ExtensionGrants grants,
  ) {
    if (!mounted) return;
    if (manifest.access != null &&
        !ExtensionOnlineAccess.instance.isVerified(manifest.id)) {
      return;
    }
    try {
      final widget = ExtensionRuntime.instance.build(
        manifest: manifest,
        sources: sources,
        grants: grants,
        context: context,
      );
      if (!mounted) return;
      setState(() {
        _extensionWidget = widget;
        _loading = false;
        _error = null;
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

  /// After an update installed from inside the extension: leave its page so
  /// the next open builds a fresh runtime against the new bundle. Reloading
  /// in place can leave the old extension state and widgets running.
  Future<void> _closeAfterUpdate() async {
    final ext = ExtensionManager.instance.byId(widget.extensionId);
    if (!mounted) return;
    final version = ext?.manifest.version;
    final name = ext?.manifest.name ?? 'Extension';
    AppToast.success(
      context,
      version == null
          ? '$name updated. Reopen it to use the new version.'
          : '$name $version updated. Reopen it to use the new version.',
    );
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    // A nav-bar extension tab has no page to close; rebuild it in place.
    await _load();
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
    _stopOnlineSession();
    setState(() {
      _title = ext.manifest.name;
      _loading = true;
      _error = null;
      _accessLocked = false;
      _accessStatus = null;
      _extensionWidget = null;
      _extensionOwnsChrome = false;
      _extensionHasBar = false;
      _backInjected = false;
      _nativeMedia = false;
      _nativeManifest = null;
      _nativeSources = null;
      _nativeGrants = null;
      _onlineGrants = null;
      _onlinePhase = ExtensionOnlinePhase.verifying;
      _onlineMessage = '';
    });
    // A subscription extension stays locked until a valid, unexpired code
    // is stored. Nothing from the bundle runs while locked.
    final access = await ExtensionAccessStore.instance.statusFor(ext.manifest);
    if (!mounted) return;
    if (access.required && !access.unlocked) {
      setState(() {
        _accessStatus = access;
        _accessLocked = true;
        _loading = false;
      });
      return;
    }
    ExtensionOnlineSession? session;
    if (ext.manifest.access != null) {
      final code = await ExtensionAccessStore.instance.codeFor(ext.manifest.id);
      if (!mounted) return;
      if (code == null) {
        setState(() {
          _accessStatus = access;
          _accessLocked = true;
          _loading = false;
        });
        return;
      }
      // Online subscription: the extension stays locked to downloads-only
      // until the portal confirms the code twice, then keeps re-checking.
      session = ExtensionOnlineAccess.instance
          .start(manifest: ext.manifest, code: code);
      session.addListener(_onOnlineChanged);
      _onlineSession = session;
      _onlinePhase = session.phase;
      _onlineMessage = session.message;
    }
    try {
      final grants =
          await ExtensionManager.instance.grantsFor(ext.manifest.id);
      if (!mounted) return;
      if (await _prefersNativeMedia(ext.manifest)) {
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
      _onlineGrants = grants;
      if (session == null || session.isVerified) {
        _buildExtension(ext.manifest, ext.sources, grants);
      } else {
        setState(() {
          _loading = false;
        });
      }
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

  /// Opens the access-code dialog and reloads the extension when a code is
  /// accepted, so the paywall turns into the extension without a restart.
  Future<void> _enterCode() async {
    final ext = ExtensionManager.instance.byId(widget.extensionId);
    if (ext == null) return;
    final expiry = await showExtensionAccessDialog(
      context,
      manifest: ext.manifest,
      initialMessage: _accessStatus?.message ?? '',
    );
    if (expiry == null || !mounted) return;
    AppToast.success(
        context, 'Access activated until ${formatAccessDate(expiry)}');
    await _load();
  }

  /// Clears this extension's access code, stops its online session and shows
  /// the access gate again so the user can enter a different account's code.
  Future<void> _signOutAccount() async {
    _stopOnlineSession();
    await ExtensionAccessStore.instance.clearCode(widget.extensionId);
    if (!mounted) return;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_accessLocked) {
      final ext = ExtensionManager.instance.byId(widget.extensionId);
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
        body: SafeArea(
          top: false,
          child: _AccessGate(
            manifest: ext?.manifest,
            status: _accessStatus,
            onEnterCode: _enterCode,
          ),
        ),
      );
    }
    final installed = ExtensionManager.instance.byId(widget.extensionId);
    if (_onlineSession != null &&
        _onlinePhase == ExtensionOnlinePhase.rejected) {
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
        body: SafeArea(
          top: false,
          child: _AccessGate(
            manifest: _nativeManifest ?? installed?.manifest,
            status: _accessStatus,
            heading: 'Subscription unavailable',
            message: _onlineMessage,
            onEnterCode: _enterCode,
          ),
        ),
      );
    }
    if (_onlineSession != null &&
        !_nativeMedia &&
        _onlinePhase != ExtensionOnlinePhase.verified) {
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
        body: SafeArea(
          top: false,
          child: _OnlineWaitingView(
            phase: _onlinePhase,
            message: _onlineMessage,
            onRetry: () => _onlineSession?.recheckNow(),
          ),
        ),
      );
    }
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
        onSignOut: _signOutAccount,
        onExtensionUpdated: _closeAfterUpdate,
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

/// The paywall shown instead of a subscription extension's UI while it is
/// locked. The extension's Dart source is never loaded, so a locked bundle
/// cannot run anything.
class _AccessGate extends StatelessWidget {
  const _AccessGate({
    required this.manifest,
    required this.status,
    required this.onEnterCode,
    this.heading = 'Access code required',
    this.message,
  });

  final ExtensionManifest? manifest;
  final ExtensionAccessStatus? status;
  final VoidCallback onEnterCode;
  final String heading;
  final String? message;

  Future<void> _openStore(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final access = manifest?.access;
    final name = manifest?.name ?? 'This extension';
    final shownMessage = message ?? status?.message ?? '';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.lock_outline_rounded,
                  color: AppTheme.primary, size: 32),
            ),
            const SizedBox(height: 18),
            Text(
              heading,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 19,
                  fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              '$name is a subscription extension. Enter your access code to '
              'unlock it on this phone.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppTheme.textMuted, fontSize: 13, height: 1.45),
            ),
            if (access != null && access.hint.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: AppTheme.card,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  access.hint,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 12.5, height: 1.4),
                ),
              ),
            ],
            if (shownMessage.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                shownMessage,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppTheme.warning, fontSize: 12.5, height: 1.4),
              ),
            ],
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onEnterCode,
                style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    padding: const EdgeInsets.symmetric(vertical: 13)),
                icon: const Icon(Icons.vpn_key_rounded, size: 18),
                label: const Text('Enter access code'),
              ),
            ),
            if (access != null && access.url.isNotEmpty) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => _openStore(access.url),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Get access'),
              ),
            ],
            const SizedBox(height: 14),
            const Text(
              'Codes are verified online while in use and expire automatically.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown instead of a non-media subscription extension while the portal is
/// being contacted or cannot be reached. It keeps retrying automatically, and
/// no extension code runs behind it.
class _OnlineWaitingView extends StatelessWidget {
  const _OnlineWaitingView({
    required this.phase,
    required this.message,
    required this.onRetry,
  });

  final ExtensionOnlinePhase phase;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final offline = phase == ExtensionOnlinePhase.offline;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(
                offline ? Icons.cloud_off_rounded : Icons.verified_user_outlined,
                color: AppTheme.primary,
                size: 32,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              offline ? 'Waiting for connection' : 'Checking your subscription',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 19,
                  fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              offline
                  ? 'This is an online subscription extension. Connect to the '
                      'internet to use it; retrying automatically.'
                  : 'Verifying your access with the subscription server…',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppTheme.textMuted, fontSize: 13, height: 1.45),
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppTheme.warning, fontSize: 12.5, height: 1.4),
              ),
            ],
            const SizedBox(height: 20),
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(height: 14),
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Retry now'),
            ),
          ],
        ),
      ),
    );
  }
}
