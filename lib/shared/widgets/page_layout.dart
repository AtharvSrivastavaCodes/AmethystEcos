import 'package:material_ui/material_ui.dart';

/// Scrollable page body with a centred maximum width and consistent padding.
class PageLayout extends StatefulWidget {
  const PageLayout({
    super.key,
    required this.header,
    required this.children,
    this.maxWidth = 1180,
  });

  final Widget header;
  final List<Widget> children;
  final double maxWidth;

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
        padding: EdgeInsets.fromLTRB(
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
