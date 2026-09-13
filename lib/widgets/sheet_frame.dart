import 'package:flutter/material.dart';

import '../theme.dart';

/// The frame a modal bottom sheet's content sits in: the rounded dark panel, a
/// drag handle, room above the keyboard — and a CAP. The sheet never grows past
/// [maxFraction] of the screen; past that its content scrolls inside, with a
/// scrollbar the whole time there is more, and a soft fade along the bottom
/// edge until the end is reached. So a long sheet (the profile with its cards,
/// a sign-in form with the keyboard up, a big artist credit) reads as
/// scrollable rather than as cut off — or, before this, as a sheet that had
/// silently grown to cover the entire screen.
///
/// Use: `return SheetFrame(child: Column(mainAxisSize: MainAxisSize.min, ...))`.
class SheetFrame extends StatefulWidget {
  const SheetFrame({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(20, 8, 20, 24),
    this.maxFraction = 0.88,
    this.handle = true,
  });

  final Widget child;

  /// Around the content, inside the scroll area.
  final EdgeInsets padding;

  /// The most of the screen (above the keyboard) the sheet may take.
  final double maxFraction;

  /// The drag handle at the top; off for a sheet that draws its own header.
  final bool handle;

  @override
  State<SheetFrame> createState() => _SheetFrameState();
}

class _SheetFrameState extends State<SheetFrame> {
  final _scroll = ScrollController();
  bool _more = false; // content continues below the visible edge

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted || !_scroll.hasClients) return;
    final more = _scroll.position.extentAfter > 12;
    if (more != _more) setState(() => _more = more);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    final maxHeight = (mq.size.height - keyboard) * widget.maxFraction;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Container(
            decoration: const BoxDecoration(
              color: AppInk.c800,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.handle)
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 10),
                    child: Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                            color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                  ),
                Flexible(
                  child: Stack(
                    children: [
                      // The metrics change whenever the content or the keyboard
                      // does — that is when "is there more below?" changes too.
                      NotificationListener<ScrollMetricsNotification>(
                        onNotification: (_) {
                          _update();
                          return false;
                        },
                        child: ScrollbarTheme(
                          data: ScrollbarThemeData(
                            thumbColor: const WidgetStatePropertyAll(Colors.white24),
                            thickness: const WidgetStatePropertyAll(3),
                            radius: const Radius.circular(2),
                            mainAxisMargin: 8,
                            crossAxisMargin: 3,
                          ),
                          // Shown the whole time there is something to scroll
                          // (nothing is painted when the content fits).
                          child: Scrollbar(
                            controller: _scroll,
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              controller: _scroll,
                              padding: widget.padding,
                              child: widget.child,
                            ),
                          ),
                        ),
                      ),
                      // The fade says "more below" the way a shadow would; it
                      // lifts as the last row scrolls into view.
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: _more ? 1 : 0,
                            duration: const Duration(milliseconds: 160),
                            child: Container(
                              height: 44,
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Color(0x000B0C10), AppInk.c800],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
