import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// Scrollable page body with a centred maximum width and consistent padding.
class PageLayout extends StatefulWidget {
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
  State<PageLayout> createState() => _PageLayoutState();
}

class _PageLayoutState extends State<PageLayout> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final bool compact = size.width < 640;
    final bool showThumb = size.width >= 900;
    return Scrollbar(
      controller: _scroll,
      thumbVisibility: showThumb,
      child: SingleChildScrollView(
        controller: _scroll,
        padding:
            widget.padding ??
            EdgeInsets.fromLTRB(
              compact ? 18 : 36,
              compact ? 22 : 32,
              compact ? 18 : 36,
              compact ? 110 : 40,
            ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.header,
                SizedBox(height: compact ? 22 : 30),
                ...widget.children,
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
  const GlowDivider({
    super.key,
    this.margin = const EdgeInsets.symmetric(vertical: 18),
  });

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
