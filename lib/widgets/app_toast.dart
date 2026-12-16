import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';

class AppToast {
  static void show(
    BuildContext context, {
    required String message,
    IconData icon = Icons.check_circle_rounded,
    Color color = AppTheme.savings,
    Duration duration = const Duration(seconds: 3),
    bool top = false,
  }) {
    final overlay = Overlay.of(context);
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _Toast(
        message: message,
        icon: icon,
        color: color,
        onDismiss: () => entry.remove(),
        duration: duration,
        top: top,
      ),
    );
    overlay.insert(entry);
  }

  static void success(BuildContext context, String message, {bool top = false}) =>
      show(context, message: message, icon: Icons.check_circle_rounded, color: AppTheme.savings, top: top);
  static void info(BuildContext context, String message, {bool top = false}) =>
      show(context, message: message, icon: Icons.info_rounded, color: AppTheme.primary, top: top);
  static void warning(BuildContext context, String message, {bool top = false}) =>
      show(context, message: message, icon: Icons.warning_amber_rounded, color: AppTheme.warning, top: top);
  static void error(BuildContext context, String message, {bool top = false}) =>
      show(context, message: message, icon: Icons.error_rounded, color: Colors.redAccent, top: top);
}

class _Toast extends StatefulWidget {
  final String message;
  final IconData icon;
  final Color color;
  final VoidCallback onDismiss;
  final Duration duration;
  final bool top;

  const _Toast({
    required this.message,
    required this.icon,
    required this.color,
    required this.onDismiss,
    required this.duration,
    required this.top,
  });

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<Offset> _slide;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
    final begin = widget.top ? const Offset(0, -1) : const Offset(0, 1);
    _slide = Tween<Offset>(begin: begin, end: Offset.zero).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic),
    );
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _ctrl.forward();
    Future.delayed(widget.duration, _dismiss);
  }

  void _dismiss() {
    if (!mounted) return;
    _ctrl.reverse().then((_) {
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.of(context).padding;
    final position = widget.top ? pad.top + 12 : null;
    final bottom = widget.top ? null : pad.bottom + 12;
    return Positioned(
      top: position,
      bottom: bottom,
      left: 16,
      right: 16,
      child: SlideTransition(
        position: _slide,
        child: FadeTransition(
          opacity: _fade,
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: widget.color.withValues(alpha: 0.4)),
                boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 20, offset: Offset(0, 8))],
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: widget.color.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(widget.icon, color: widget.color, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.message,
                      style: const TextStyle(color: AppTheme.textDark, fontSize: 14, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}