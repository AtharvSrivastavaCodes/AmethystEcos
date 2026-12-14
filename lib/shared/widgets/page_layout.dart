import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// Scrollable page body with a centred maximum width and consistent padding.
class PageLayout extends StatelessWidget {
  const PageLayout({
    super.key,
    required this.header,
    required this.children,
    this.maxWidth = 1180,
    this.padding,
  });

  final Widget header;
  final List<Widget> children;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final bool compact = MediaQuery.sizeOf(context).width < 640;
    return Scrollbar(
      child: SingleChildScrollView(
        padding: padding ??
            EdgeInsets.fromLTRB(
              compact ? 18 : 36,
              compact ? 22 : 32,
              compact ? 18 : 36,
              compact ? 110 : 40,
            ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                SizedBox(height: compact ? 22 : 30),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A thin divider line with an amethyst gradient.
class GlowDivider extends StatelessWidget {
  const GlowDivider({super.key, this.margin = const EdgeInsets.symmetric(vertical: 18)});

  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Container(
        height: 1,
        decoration: const BoxDecoration(gradient: AmethystColors.accentLine),
      ),
    );
  }
}
