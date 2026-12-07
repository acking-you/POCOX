import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocox/src/widgets/image_viewer_motion.dart';

void main() {
  const viewport = Size(400, 800);

  test('a picture fits its viewport, centred, keeping its shape', () {
    expect(
      fittedRect(viewport, 2),
      const Rect.fromLTWH(0, 300, 400, 200),
      reason: 'a wide picture spans the width',
    );
    expect(
      fittedRect(viewport, 0.25),
      const Rect.fromLTWH(100, 0, 200, 800),
      reason: 'a tall one spans the height',
    );
    expect(fittedRect(viewport, null), Offset.zero & viewport);
  });

  test('a zoomed picture covers the screen where it is larger and is '
      'centred where it is smaller', () {
    final picture = fittedRect(viewport, 2); // 400 × 200 at y 300
    final bounds = offsetBounds(viewport, picture, 3); // 1200 × 600
    // Its left edge may go no further right than the screen's, its right
    // edge no further left.
    expect(bounds.left, -800);
    expect(bounds.right, 0);
    // 600 tall in 800: one place only, centred.
    expect(bounds.top, bounds.bottom);
    final shown = MatrixUtils.transformRect(
      ViewerTransform(scale: 3, offset: Offset(0, bounds.top)).matrix,
      picture,
    );
    expect(shown.center.dy, 400);

    // Clamping a stray offset lands on the nearest allowed one.
    expect(clampOffset(const Offset(50, -900), bounds), Offset(0, bounds.top));
  });

  test('zooming about a point keeps what is under it', () {
    const view = ViewerTransform(scale: 1.5, offset: Offset(-40, 10));
    const at = Offset(120, 300);
    final zoomed = view.zoomedAbout(at, 4);
    expect(zoomed.scale, 4);
    expect(
      MatrixUtils.transformPoint(zoomed.matrix, view.toContent(at)),
      offsetMoreOrLessEquals(at),
    );
  });

  test('past a limit things give less the further they go, never past the '
      'dimension', () {
    expect(rubberBand(0, 100), 0);
    var last = 0.0;
    for (final over in <double>[10, 50, 100, 500, 5000]) {
      final shown = rubberBand(over, 100);
      expect(shown, greaterThan(last));
      expect(shown, lessThan(over));
      expect(shown, lessThan(100));
      expect(rubberBand(-over, 100), -shown, reason: 'either way alike');
      last = shown;
    }
    expect(rubberScale(3, 1, 6), 3, reason: 'within the limits as is');
    expect(rubberScale(9, 1, 6), inExclusiveRange(6, 9));
    expect(rubberScale(0.2, 1, 6), inExclusiveRange(0.6, 1));
  });
}
