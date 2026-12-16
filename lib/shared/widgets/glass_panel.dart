import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// A frosted glass surface with a light border and a soft specular edge.
class GlassPanel extends StatefulWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.borderRadius = 24,
    this.blur = 20,
    this.tint,
    this.onTap,
    this.hoverable = true,
    this.glowColor,
    this.height,
    this.width,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double blur;
  final Color? tint;
  final VoidCallback? onTap;
  final bool hoverable;

  /// Adds a coloured outer shadow. Defaults to amethyst when tappable.
  final Color? glowColor;
  final double? height;
  final double? width;

  @override
  State<GlassPanel> createState() => _GlassPanelState();
}

class _GlassPanelState extends State<GlassPanel> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(widget.borderRadius);
    final bool interactive = widget.hoverable && widget.onTap != null;
    final bool active = interactive && (_hovered || _focused);
    final Color glow =
        widget.glowColor ??
        (interactive ? AmethystColors.amethyst : Colors.black);

    return MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => _setHover(true),
      onExit: (_) => _setHover(false),
      child: Focus(
        canRequestFocus: interactive,
        onFocusChange: (bool value) => setState(() => _focused = value),
        onKeyEvent: (node, event) {
          if (interactive &&
              event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.space)) {
            widget.onTap!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Semantics(
          button: interactive,
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedScale(
              scale: _hovered && interactive ? 1.012 : 1,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                height: widget.height,
                width: widget.width,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 32,
                      offset: const Offset(0, 18),
                    ),
                    if (active)
                      BoxShadow(
                        color: glow.withValues(alpha: _focused ? 0.4 : 0.28),
                        blurRadius: 42,
                        spreadRadius: -6,
                      ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: widget.blur,
                      sigmaY: widget.blur,
                    ),
                    child: Container(
                      padding: widget.padding,
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            (widget.tint ?? Colors.white).withValues(
                              alpha: 0.10,
                            ),
                            (widget.tint ?? Colors.white).withValues(
                              alpha: 0.025,
                            ),
                          ],
                        ),
                        border: Border.all(
                          color: active
                              ? AmethystColors.amethyst.withValues(
                                  alpha: _focused ? 0.8 : 0.55,
                                )
                              : Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Stack(
                        children: [
                          // Top specular edge.
                          Positioned(
                            top: 0,
                            left: 14,
                            right: 14,
                            child: Container(
                              height: 1,
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Colors.transparent,
                                    Color(0x66FFFFFF),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                          widget.child,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _setHover(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }
}
