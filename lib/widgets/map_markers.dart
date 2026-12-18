import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Pulsing light-blue dot showing the live GPS position, styled like the
/// player blip on the GTA map.
class LiveUserMarker extends StatefulWidget {
  final double size;
  const LiveUserMarker({super.key, this.size = 22});

  @override
  State<LiveUserMarker> createState() => _LiveUserMarkerState();
}

class _LiveUserMarkerState extends State<LiveUserMarker>
    with SingleTickerProviderStateMixin {
  /// GTA player blip blue.
  static const Color _blip = Color(0xFF5BC8F5);

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final phase = _ctrl.value;
        return Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: widget.size * (1 + phase * 0.85),
              height: widget.size * (1 + phase * 0.85),
              decoration: BoxDecoration(
                color: _blip.withValues(alpha: 0.24 * (1 - phase)),
                shape: BoxShape.circle,
              ),
            ),
            Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: _blip,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 7)],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Numbered waypoint marker that springs into place when it appears.
class WaypointMarker extends StatelessWidget {
  final int number;
  final Color color;
  final bool selected;
  final double size;
  final VoidCallback? onTap;

  const WaypointMarker({
    super.key,
    required this.number,
    required this.color,
    this.selected = false,
    this.size = 38,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.55, end: 1),
      duration: Duration(milliseconds: 360 + (number % 4) * 70),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) => Transform.scale(
        scale: scale,
        child: child,
      ),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: selected ? AppTheme.warning : color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: selected ? 3 : 2),
            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 5)],
          ),
          child: Center(
            child: Text(
              '$number',
              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ),
    );
  }
}

/// Polyline that fades in when a route becomes available.
class AnimatedPolylineLayer extends StatelessWidget {
  final List<LatLng> points;
  final Color color;
  final double strokeWidth;
  final Color? borderColor;

  const AnimatedPolylineLayer({
    super.key,
    required this.points,
    required this.color,
    this.strokeWidth = 5,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      key: ValueKey(points.length),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOut,
      builder: (context, t, _) => PolylineLayer(
        polylines: [
          Polyline(
            points: points,
            color: color.withValues(alpha: t),
            strokeWidth: strokeWidth,
            borderColor: borderColor?.withValues(alpha: t) ?? Colors.transparent,
            borderStrokeWidth: borderColor == null ? 0 : 1.5,
          ),
        ],
      ),
    );
  }
}
