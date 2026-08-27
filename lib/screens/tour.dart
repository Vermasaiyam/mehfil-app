import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/glass.dart';

/// One stop on the tour. [target] is a key on a real on-screen widget to
/// spotlight; null means a centred card (welcome / a feature that lives on
/// another screen / the end).
class TourStep {
  const TourStep({this.target, required this.title, required this.body});
  final GlobalKey? target;
  final String title;
  final String body;
}

/// A short guided tour — a spotlight over the thing being described and a glass
/// card next to it, the website's tour in app form. Steps whose target isn't on
/// screen just centre their card.
Future<void> showTour(BuildContext context, List<TourStep> steps) {
  return Navigator.of(context).push(PageRouteBuilder(
    opaque: false,
    barrierColor: Colors.transparent,
    pageBuilder: (_, __, ___) => _TourOverlay(steps: steps),
  ));
}

class _TourOverlay extends StatefulWidget {
  const _TourOverlay({required this.steps});
  final List<TourStep> steps;

  @override
  State<_TourOverlay> createState() => _TourOverlayState();
}

class _TourOverlayState extends State<_TourOverlay> {
  int _i = 0;

  void _next() {
    if (_i >= widget.steps.length - 1) {
      Navigator.of(context).pop();
    } else {
      setState(() => _i++);
    }
  }

  void _back() {
    if (_i > 0) setState(() => _i--);
  }

  Rect? _targetRect(TourStep step) {
    final ctx = step.target?.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final offset = box.localToGlobal(Offset.zero);
    return offset & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.steps[_i];
    final screen = MediaQuery.of(context).size;
    final raw = _targetRect(step);
    // Pad the spotlight a touch; ignore an off-screen/zero target.
    final rect = (raw == null || raw.isEmpty)
        ? null
        : raw.inflate(8).intersect(Offset.zero & screen);
    final spotlight = (rect == null || rect.isEmpty) ? null : rect;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Dim everything except the spotlight. Tapping the dim advances.
          Positioned.fill(
            child: GestureDetector(
              onTap: _next,
              child: CustomPaint(painter: _SpotlightPainter(spotlight)),
            ),
          ),
          if (spotlight != null)
            Positioned(
              left: spotlight.left,
              top: spotlight.top,
              width: spotlight.width,
              height: spotlight.height,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Gold.c400, width: 1.5),
                  ),
                ),
              ),
            ),
          _card(context, screen, spotlight, step),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, Size screen, Rect? spotlight, TourStep step) {
    // Sit below the spotlight if there's room, else above; centre when no target.
    const cardH = 200.0;
    double top;
    if (spotlight == null) {
      top = (screen.height - cardH) / 2;
    } else if (spotlight.bottom + cardH + 24 < screen.height) {
      top = spotlight.bottom + 16;
    } else {
      top = (spotlight.top - cardH - 16).clamp(40.0, screen.height - cardH);
    }

    return Positioned(
      left: 20,
      right: 20,
      top: top,
      child: GlassPanel(
        radius: 20,
        strong: true,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('STEP ${_i + 1} OF ${widget.steps.length}',
                style: TextStyle(
                    color: Gold.c400.withValues(alpha: 0.8),
                    fontSize: 10,
                    letterSpacing: 2)),
            const SizedBox(height: 8),
            Text(step.title,
                style: const TextStyle(
                    color: Cream.c50, fontSize: 19, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(step.body,
                style: const TextStyle(color: Cream.c200, fontSize: 13.5, height: 1.5)),
            const SizedBox(height: 14),
            Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('Skip', style: TextStyle(color: Cream.c400, fontSize: 13)),
                ),
                const Spacer(),
                if (_i > 0)
                  TextButton(
                    onPressed: _back,
                    child: Text('Back', style: TextStyle(color: Cream.c200, fontSize: 13)),
                  ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: _next,
                  style: FilledButton.styleFrom(
                    backgroundColor: Cream.c50,
                    foregroundColor: AppInk.c900,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  ),
                  child: Text(_i == widget.steps.length - 1 ? 'Done' : 'Next'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  _SpotlightPainter(this.hole);
  final Rect? hole;

  @override
  void paint(Canvas canvas, Size size) {
    final scrim = Paint()..color = const Color(0xD1040508); // ink, ~82%
    final full = Offset.zero & size;
    if (hole == null) {
      canvas.drawRect(full, scrim);
      return;
    }
    // Even-odd fill: the rounded rect becomes a hole in the scrim.
    final path = Path()
      ..addRect(full)
      ..addRRect(RRect.fromRectAndRadius(hole!, const Radius.circular(14)))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, scrim);
  }

  @override
  bool shouldRepaint(_SpotlightPainter old) => old.hole != hole;
}
