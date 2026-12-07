part of 'code_viewer.dart';

/// A scroll controller whose positions defer to the viewer: a zoom holds
/// them still, Ctrl or ⌘ turns the wheel into a zoom, and the vertical one
/// hands a pull down past its top to the page, to close it.
class _ViewerScrollController extends ScrollController {
  _ViewerScrollController(this._viewer, {required this.pulls});

  final _CodeViewerPageState _viewer;

  /// Whether pulling down past the top lifts the page.
  final bool pulls;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ViewerScrollPosition(
    this,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );

  /// Moves to [pixels] at once, as a zoom does, without the settle a jump
  /// starts: the new extent is only laid out in the coming frame.
  void zoomTo(double pixels) {
    if (!hasClients) return;
    final position = this.position;
    if (position is _ViewerScrollPosition) position.zoomTo(pixels);
  }
}

class _ViewerScrollPosition extends ScrollPositionWithSingleContext {
  _ViewerScrollPosition(
    this._controller, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  final _ViewerScrollController _controller;

  _CodeViewerPageState get _viewer => _controller._viewer;

  void zoomTo(double value) {
    if (hasPixels && value != pixels) forcePixels(value);
  }

  @override
  ScrollHoldController hold(VoidCallback holdCancelCallback) {
    if (_controller.pulls) _viewer._catchLift();
    return super.hold(holdCancelCallback);
  }

  @override
  void applyUserOffset(double delta) {
    if (_viewer._zooming) return;
    if (_controller.pulls) {
      delta = _viewer._pull(delta, room: math.max(0, pixels - minScrollExtent));
    }
    if (delta != 0) super.applyUserOffset(delta);
  }

  @override
  void goBallistic(double velocity) {
    if (_viewer._zooming) velocity = 0;
    if (_controller.pulls && _viewer._pulling) {
      // A scroll velocity: positive moves the code up, the finger up.
      _viewer._release(-velocity);
      velocity = 0;
    }
    super.goBallistic(velocity);
  }

  @override
  void pointerScroll(double delta) {
    if (_viewer._wheelZoom(delta)) return;
    super.pointerScroll(delta);
  }
}
