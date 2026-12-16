import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

enum GlowButtonVariant { primary, ghost }

/// A pill button with an amethyst glow, a busy state and a hover lift.
class GlowButton extends StatefulWidget {
  const GlowButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.busy = false,
    this.variant = GlowButtonVariant.primary,
    this.expand = false,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool busy;
  final GlowButtonVariant variant;
  final bool expand;
  final bool compact;

  @override
  State<GlowButton> createState() => _GlowButtonState();
}

class _GlowButtonState extends State<GlowButton> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onPressed != null && !widget.busy;
    final bool primary = widget.variant == GlowButtonVariant.primary;
    final EdgeInsets padding = EdgeInsets.symmetric(
      horizontal: widget.compact ? 16 : 22,
      vertical: widget.compact ? 11 : 15,
    );

    final Widget content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.busy)
          const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AmethystColors.amethystPale,
            ),
          )
        else if (widget.icon != null)
          Icon(
            widget.icon,
            size: 18,
            color: primary
                ? const Color(0xFF1A0B33)
                : AmethystColors.amethystLight,
          ),
        if (widget.busy || widget.icon != null) const SizedBox(width: 10),
        Flexible(
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
              color: primary
                  ? const Color(0xFF1A0B33)
                  : AmethystColors.amethystLight,
            ),
          ),
        ),
      ],
    );

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.forbidden,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: enabled,
        onFocusChange: (bool value) => setState(() => _focused = value),
        onKeyEvent: (node, event) {
          if (enabled &&
              event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.space)) {
            widget.onPressed!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Semantics(
          button: true,
          enabled: enabled,
          label: widget.label,
          child: GestureDetector(
            onTap: enabled ? widget.onPressed : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(
                0,
                _hovered && enabled ? -2 : 0,
                0,
              ),
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: primary
                    ? const LinearGradient(
                        colors: [
                          AmethystColors.amethystPale,
                          AmethystColors.amethystBright,
                        ],
                      )
                    : null,
                color: primary
                    ? null
                    : (_hovered
                          ? Colors.white.withValues(alpha: 0.09)
                          : Colors.white.withValues(alpha: 0.04)),
                border: Border.all(
                  color: primary
                      ? Colors.white.withValues(alpha: _focused ? 0.9 : 0.55)
                      : Colors.white.withValues(
                          alpha: _focused
                              ? 0.5
                              : _hovered
                              ? 0.24
                              : 0.12,
                        ),
                ),
                boxShadow: primary
                    ? [
                        BoxShadow(
                          color: AmethystColors.amethyst.withValues(
                            alpha: enabled ? (_hovered ? 0.55 : 0.35) : 0.12,
                          ),
                          blurRadius: _hovered ? 30 : 20,
                          spreadRadius: -4,
                          offset: const Offset(0, 8),
                        ),
                      ]
                    : null,
              ),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
