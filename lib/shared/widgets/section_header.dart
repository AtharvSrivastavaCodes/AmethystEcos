import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// Page title block with an eyebrow, a title, a subtitle and an optional
/// trailing widget.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.eyebrow,
    this.subtitle,
    this.trailing,
    this.compact = false,
  });

  final String title;
  final String? eyebrow;
  final String? subtitle;
  final Widget? trailing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final Widget titles = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (eyebrow != null) ...[
          Row(
            children: [
              Container(
                width: 18,
                height: 2,
                color: AmethystColors.amethyst,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  eyebrow!.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall?.copyWith(
                    color: AmethystColors.amethystLight,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        Text(
          title,
          style: (compact ? text.headlineMedium : text.headlineLarge)
              ?.copyWith(fontSize: compact ? 26 : 34),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: text.bodyMedium?.copyWith(
              color: AmethystColors.textSecondary,
            ),
          ),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // On narrow screens the action moves below the title block.
        if (constraints.maxWidth < 560 && trailing != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [titles, const SizedBox(height: 18), trailing!],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: titles),
            if (trailing != null) ...[const SizedBox(width: 16), trailing!],
          ],
        );
      },
    );
  }
}

/// Small uppercase label used above values inside cards.
class MicroLabel extends StatelessWidget {
  const MicroLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: AmethystColors.textMuted,
        fontSize: 10,
        letterSpacing: 1.6,
      ),
    );
  }
}
