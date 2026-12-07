/// The geometry of the image viewer's gestures: where a zoomed picture may
/// sit, and how it gives past its limits (as the code viewer's text size
/// does).
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

/// The zoom and pan of one picture: a point `p` of the picture as laid out
/// at fit shows at `offset + p * scale`.
@immutable
class ViewerTransform {
  /// Creates a transform; the defaults are the picture at fit.
  const ViewerTransform({this.scale = 1, this.offset = Offset.zero});

  /// The picture at fit.
  static const fit = ViewerTransform();

  /// How much larger than at fit the picture shows.
  final double scale;

  /// Where the fitted layout's origin shows.
  final Offset offset;

  /// Whether the picture is magnified, so a drag pans it.
  bool get zoomedIn => scale > 1.01;

  /// The same transform for painting.
  Matrix4 get matrix => Matrix4.identity()
    ..translateByDouble(offset.dx, offset.dy, 0, 1)
    // Uniform, so the matrix reads back its zoom on any axis.
    ..scaleByDouble(scale, scale, scale, 1);

  /// The point of the fitted layout showing at [screen].
  Offset toContent(Offset screen) => (screen - offset) / scale;

  /// This transform at [scale], keeping what shows at [focal] there.
  ViewerTransform zoomedAbout(Offset focal, double scale) =>
      ViewerTransform(scale: scale, offset: focal - toContent(focal) * scale);

  /// The transform [t] of the way from [a] to [b].
  static ViewerTransform lerp(ViewerTransform a, ViewerTransform b, double t) =>
      ViewerTransform(
        scale: lerpDouble(a.scale, b.scale, t)!,
        offset: Offset.lerp(a.offset, b.offset, t)!,
      );

  @override
  bool operator ==(Object other) =>
      other is ViewerTransform &&
      other.scale == scale &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(scale, offset);

  @override
  String toString() => 'ViewerTransform($scale, $offset)';
}

/// The rect of a picture of [aspect] (width / height) fitted and centred in
/// [viewport]; the whole viewport while the aspect is unknown.
Rect fittedRect(Size viewport, double? aspect) {
  if (aspect == null || !viewport.isFinite || viewport.isEmpty) {
    return Offset.zero & viewport;
  }
  final width = math.min(viewport.width, viewport.height * aspect);
  final size = Size(width, width / aspect);
  return Alignment.center.inscribe(size, Offset.zero & viewport);
}

/// The offsets at which a picture laid out at [picture] and shown at [scale]
/// sits well in [viewport]: along an axis where it is larger it covers the
/// viewport edge to edge, and where it is smaller it is centred. The rect's
/// left and right bound `offset.dx`, its top and bottom `offset.dy`.
Rect offsetBounds(Size viewport, Rect picture, double scale) {
  (double, double) axis(double view, double start, double end) {
    final length = (end - start) * scale;
    if (length <= view) {
      final centred = (view - length) / 2 - start * scale;
      return (centred, centred);
    }
    return (view - end * scale, -start * scale);
  }

  final (minX, maxX) = axis(viewport.width, picture.left, picture.right);
  final (minY, maxY) = axis(viewport.height, picture.top, picture.bottom);
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

/// [offset] brought inside [bounds] ([offsetBounds]).
Offset clampOffset(Offset offset, Rect bounds) => Offset(
  offset.dx.clamp(bounds.left, bounds.right),
  offset.dy.clamp(bounds.top, bounds.bottom),
);

/// How far something dragged [overshoot] past its limit shows, giving less
/// the further it goes and never more than [dimension]: iOS's rubber band.
double rubberBand(double overshoot, double dimension) {
  if (overshoot == 0 || dimension <= 0) return 0;
  final magnitude = overshoot.abs();
  final shown = (1 - 1 / (magnitude * 0.55 / dimension + 1)) * dimension;
  return shown * overshoot.sign;
}

/// [scale] between [min] and [max], where a pinch past them gives like a
/// rubber band.
double rubberScale(double scale, double min, double max) {
  if (scale > max) return max + rubberBand(scale - max, max * 0.5);
  if (scale < min) return min + rubberBand(scale - min, min * 0.4);
  return scale;
}
