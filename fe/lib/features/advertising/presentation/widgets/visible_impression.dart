import 'package:flutter/widgets.dart';

/// Calls [onVisible] once, when at least half of [child] is on screen inside
/// every enclosing scroll view. Building in a list's cache area does not count.
class VisibleImpression extends StatefulWidget {
  final VoidCallback onVisible;
  final Widget child;

  const VisibleImpression({
    super.key,
    required this.onVisible,
    required this.child,
  });

  @override
  State<VisibleImpression> createState() => _VisibleImpressionState();
}

class _VisibleImpressionState extends State<VisibleImpression> {
  final List<ScrollableState> _scrollables = [];
  bool _seen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unlisten();
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      _scrollables.add(scrollable);
      scrollable.position.addListener(_schedule);
      scrollable = scrollable.context
          .findAncestorStateOfType<ScrollableState>();
    }
    _schedule();
  }

  @override
  void dispose() {
    _unlisten();
    super.dispose();
  }

  void _unlisten() {
    for (final scrollable in _scrollables) {
      scrollable.position.removeListener(_schedule);
    }
    _scrollables.clear();
  }

  void _schedule() {
    if (_seen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _check() {
    if (_seen || !mounted) return;
    final bounds = _boundsOf(context);
    if (bounds == null || bounds.isEmpty) return;
    var clip = Offset.zero & MediaQuery.sizeOf(context);
    for (final scrollable in _scrollables) {
      final viewport = _boundsOf(scrollable.context);
      if (viewport != null) clip = clip.intersect(viewport);
    }
    final shown = bounds.intersect(clip);
    if (shown.width <= 0 || shown.height <= 0) return;
    if (shown.width * shown.height < bounds.width * bounds.height / 2) return;
    _seen = true;
    widget.onVisible();
  }

  Rect? _boundsOf(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
