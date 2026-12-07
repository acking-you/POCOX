part of 'code_viewer.dart';

/// Where each line of a source starts and ends. A trailing newline closes
/// the last line rather than opening an empty one, and a `\r` before a
/// newline is not shown.
class _Lines {
  _Lines(String code) {
    var start = 0;
    for (var i = 0; i < code.length; i++) {
      if (code.codeUnitAt(i) != 0x0a) continue;
      _add(code, start, i);
      start = i + 1;
    }
    if (start < code.length || starts.isEmpty) _add(code, start, code.length);
  }

  /// Each line's first character.
  final List<int> starts = [];

  /// Each line's end, exclusive.
  final List<int> ends = [];

  /// The lines most likely to be the widest, widest first by estimate.
  final List<int> widest = [];
  final List<int> _columns = [];

  int get length => starts.length;

  void _add(String code, int start, int end) {
    if (end > start && code.codeUnitAt(end - 1) == 0x0d) end--;
    starts.add(start);
    ends.add(end);
    // Columns a monospace face gives the line: a wide (CJK, emoji) or tab
    // character takes more than one. Only an estimate, to pick which lines
    // to measure.
    var columns = end - start;
    for (var i = start; i < end; i++) {
      final unit = code.codeUnitAt(i);
      if (unit == 0x09) {
        columns += 3;
      } else if (unit >= 0x1100) {
        columns++;
      }
    }
    final line = starts.length - 1;
    var at = widest.length;
    while (at > 0 && _columns[at - 1] < columns) {
      at--;
    }
    if (at >= 3) return;
    widest.insert(at, line);
    _columns.insert(at, columns);
    if (widest.length > 3) {
      widest.removeLast();
      _columns.removeLast();
    }
  }
}

/// A line number that keeps to the left edge while its line scrolls under
/// it, edged once the code has moved.
class _StickyGutter extends StatelessWidget {
  const _StickyGutter({
    required this.controller,
    required this.surface,
    required this.edge,
    required this.child,
  });

  final ScrollController controller;
  final Color surface;
  final Color edge;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    child: child,
    builder: (context, child) {
      final offset = controller.hasClients ? controller.offset : 0.0;
      final shown = (offset / 16).clamp(0.0, 1.0);
      return Transform.translate(
        offset: Offset(offset, 0),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: surface,
            border: Border(
              right: BorderSide(color: edge.withValues(alpha: shown)),
            ),
          ),
          child: child,
        ),
      );
    },
  );
}
