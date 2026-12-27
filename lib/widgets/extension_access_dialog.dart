// The "enter access code" dialog shared by the extension lock screen, the
// extension details page and the marketplace.
//
// The code is verified here (offline Ed25519 + expiry) and only stored when
// it unlocks this exact extension. Returns the expiry date so the caller can
// confirm "active until ...", or null when the user cancelled.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:buckme_savings/extensions/access_code.dart';
import 'package:buckme_savings/extensions/access_store.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Shows the code dialog for [manifest]. Returns the new expiry when a code
/// was accepted, or null when nothing changed.
Future<DateTime?> showExtensionAccessDialog(
  BuildContext context, {
  required ExtensionManifest manifest,
  String initialMessage = '',
}) {
  return showDialog<DateTime>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AccessCodeDialog(
      manifest: manifest,
      initialMessage: initialMessage,
    ),
  );
}

class _AccessCodeDialog extends StatefulWidget {
  const _AccessCodeDialog({
    required this.manifest,
    this.initialMessage = '',
  });

  final ExtensionManifest manifest;
  final String initialMessage;

  @override
  State<_AccessCodeDialog> createState() => _AccessCodeDialogState();
}

class _AccessCodeDialogState extends State<_AccessCodeDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _busy = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _error = widget.initialMessage;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty || !mounted) return;
    setState(() {
      _controller.text = text.trim();
      _error = '';
    });
  }

  Future<void> _activate() async {
    if (_busy) return;
    final access = widget.manifest.access;
    if (access == null) return;
    final code = _controller.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Paste or type your access code first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    final check = await verifyAccessCode(
      code: code,
      extensionId: widget.manifest.id,
      publicKey: access.publicKey,
    );
    if (!mounted) return;
    if (!check.isValid) {
      setState(() {
        _busy = false;
        _error = check.message;
      });
      return;
    }
    await ExtensionAccessStore.instance.saveCode(widget.manifest.id, code);
    if (!mounted) return;
    Navigator.pop(context, check.payload!.expiresAt);
  }

  @override
  Widget build(BuildContext context) {
    final access = widget.manifest.access;
    return AlertDialog(
      backgroundColor: AppTheme.card,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.vpn_key_rounded,
                color: AppTheme.primary, size: 19),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Access code',
              style: TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 17,
                  fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.manifest.name} is a subscription extension. Paste '
              'the code from your purchase to unlock it on this phone.',
              style: const TextStyle(
                  color: AppTheme.textMuted, fontSize: 12.5, height: 1.4),
            ),
            if (access != null && access.hint.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  access.hint,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 12, height: 1.35),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              minLines: 1,
              maxLines: 3,
              style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 12.5,
                  fontFamily: 'monospace',
                  height: 1.35),
              decoration: InputDecoration(
                hintText: 'BM1.…',
                hintStyle:
                    const TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.35),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (_) {
                if (_error.isNotEmpty) setState(() => _error = '');
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : _paste,
                  icon: const Icon(Icons.content_paste_rounded, size: 15),
                  label: const Text('Paste',
                      style: TextStyle(fontSize: 12.5)),
                ),
                const Spacer(),
                const Text(
                  'Expires automatically',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
                ),
              ],
            ),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                _error,
                style: const TextStyle(
                    color: AppTheme.warning, fontSize: 12, height: 1.35),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _activate,
          style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Text('Activate'),
        ),
      ],
    );
  }
}
