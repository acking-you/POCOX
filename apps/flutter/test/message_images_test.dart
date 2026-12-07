import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/ide_context.dart';
import 'package:pocox/src/widgets/message_images.dart';
import 'package:pocox/src/app_icons.dart';

Uint8List _png({int w = 8, int h = 8}) =>
    img.encodePng(img.Image(width: w, height: h, numChannels: 3));

String _dataUrl() => 'data:image/png;base64,${base64Encode(_png())}';

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

Future<void> _openViewer(WidgetTester tester, Uint8List bytes) async {
  await tester.pumpWidget(
    _wrap(
      Builder(
        builder: (context) => ElevatedButton(
          onPressed: () => ImageViewerPage.show(context, [bytes], 0),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// Opens the viewer over [images] at [index].
Future<void> _openGallery(
  WidgetTester tester,
  List<Uint8List> images, {
  int index = 0,
}) async {
  await tester.pumpWidget(
    _wrap(
      Builder(
        builder: (context) => ElevatedButton(
          onPressed: () => ImageViewerPage.show(context, images, index),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// The zoom and pan of the picture on page [page].
Matrix4 _viewOf(WidgetTester tester, [int page = 0]) =>
    tester.widget<Transform>(find.byKey(Key('image-viewer-$page'))).transform;

double _scaleOf(WidgetTester tester, [int page = 0]) =>
    _viewOf(tester, page).getMaxScaleOnAxis();

Future<void> _doubleTap(WidgetTester tester, Offset at) async {
  await tester.tapAt(at);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tapAt(at);
  await tester.pumpAndSettle();
}

/// A single tap, once the viewer has stopped waiting for a second one.
Future<void> _tapOnce(WidgetTester tester, {required Offset at}) async {
  await tester.tapAt(at);
  await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 10));
  await tester.pumpAndSettle();
}

void main() {
  for (final scale in [1.0, 2.0, 3.0]) {
    testWidgets(
      'multiple image loading and retry tiles fit at text scale $scale',
      (t) async {
        var request = Completer<Uint8List?>();
        var reads = 0;
        Future<Uint8List?> load(String path) {
          reads++;
          return request.future;
        }

        await t.pumpWidget(
          _wrap(
            MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: 230,
                child: MessageImagesView(
                  images: resolveImageUrls([
                    '/host/very-long-generated-image-name.png',
                    '/host/second-image.png',
                  ]),
                  hostImageLoader: load,
                ),
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 100));
        expect(find.byType(ImageLoadingPlaceholder), findsNWidgets(2));
        expect(t.takeException(), isNull);
        request.complete(null);
        await t.pumpAndSettle();
        expect(find.text('Retry'), findsNWidgets(2));
        expect(t.takeException(), isNull);
        request = Completer<Uint8List?>();
        await t.tap(find.text('Retry').first);
        await t.pump();
        expect(reads, 3);
        request.complete(_png());
        await t.pumpAndSettle();
        expect(find.byKey(const Key('msg-image-0')), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('host image loading, failure and retry use explicit states', (
    t,
  ) async {
    var request = Completer<Uint8List?>();
    var calls = 0;
    Future<Uint8List?> load(String path) {
      calls++;
      return request.future;
    }

    await t.pumpWidget(
      _wrap(
        MessageImagesView(
          images: resolveImageUrls(['/tmp/generated.png']),
          hostImageLoader: load,
        ),
      ),
    );
    expect(find.byType(ImageLoadingPlaceholder), findsOneWidget);
    request.complete(null);
    await t.pumpAndSettle();
    expect(find.byType(ImageLoadingPlaceholder), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(
      calls,
      1,
      reason: 'failures must not trigger an automatic read loop',
    );
    request = Completer<Uint8List?>();
    await t.tap(find.text('Retry'));
    await t.pump();
    expect(calls, 2);
    expect(find.byType(ImageLoadingPlaceholder), findsOneWidget);
    request.complete(_png());
    await t.pumpAndSettle();
    expect(find.byKey(const Key('msg-image-0')), findsOneWidget);
  });

  testWidgets(
    'same paths on different hosts do not share bytes or pending reads',
    (t) async {
      final old = Completer<Uint8List?>();
      final current = Completer<Uint8List?>();
      var calls = 0;
      Future<Uint8List?> load(String path) =>
          calls++ == 0 ? old.future : current.future;
      Widget strip(String scope) => _wrap(
        MessageImagesView(
          images: resolveImageUrls(['/tmp/same.png']),
          hostImageLoader: load,
          cacheScope: scope,
        ),
      );
      await t.pumpWidget(strip('host-a:thread-a'));
      await t.pumpWidget(strip('host-b:thread-b'));
      expect(calls, 2);
      old.complete(_png());
      await t.pump();
      expect(find.byKey(const Key('msg-image-0')), findsNothing);
      expect(find.byType(ImageLoadingPlaceholder), findsOneWidget);
      current.complete(_png(w: 12));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('msg-image-0')), findsOneWidget);
    },
  );

  testWidgets('opaque image references stay visible without host reads', (
    tester,
  ) async {
    final reads = <String>[];
    final images = resolveImageUrls(['codex-file:file-123']);
    await tester.pumpWidget(
      _wrap(
        MessageImagesView(
          images: images,
          hostImageLoader: (path) async {
            reads.add(path);
            return null;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(AppIcons.broken_image_outlined), findsOneWidget);
    expect(images.single.hostPath, isNull);
    expect(reads, isEmpty);
  });

  test('a pathless inline copy stands for a flagged mention only', () {
    final inline = resolveImageUrls([_dataUrl()]);
    const shot = IdeMentionedFile(name: 'shot.png', path: '/w/shot.png');
    const sent = IdeMentionedFile(
      name: 'sent.png',
      path: '/w/sent.png',
      attachedImage: true,
    );
    // The unflagged mention is a file on the host, not the inline copy.
    expect(unattachedImageMentions([shot, sent], inline), ['/w/shot.png']);
    // Text from before the flag existed pairs image mentions in order.
    const old = IdeMentionedFile(name: 'old.png', path: '/w/old.png');
    expect(unattachedImageMentions([old, shot], inline), ['/w/shot.png']);
  });

  test(
    'resolveImageUrls keeps a placeholder for an undecodable data image',
    () {
      final out = resolveImageUrls([
        _dataUrl(), // good
        'data:image/png;base64,!!!', // corrupt payload
        '/host/path/pic.png', // host reference
      ]);
      expect(out.length, 3, reason: 'the broken image is kept, not dropped');
      expect(out[0].bytes, isNotNull);
      expect(out[0].broken, isFalse);
      expect(out[1].bytes, isNull);
      expect(out[1].broken, isTrue);
      expect(out[2].hostPath, '/host/path/pic.png');
      expect(out[2].broken, isFalse);
    },
  );

  testWidgets(
    'MessageImagesView shows a broken placeholder for a failed image',
    (tester) async {
      final images = resolveImageUrls(['data:image/png;base64,!!!']);
      await tester.pumpWidget(_wrap(MessageImagesView(images: images)));
      expect(find.byIcon(AppIcons.broken_image_outlined), findsOneWidget);
    },
  );

  testWidgets(
    'a desktop click anywhere closes the viewer',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      await _openViewer(tester, _png(w: 20, h: 20));
      expect(find.byType(ImageViewerPage), findsOneWidget);
      // Bottom-LEFT, away from the centred image and the zoom pill.
      await _tapOnce(tester, at: const Offset(80, 550));
      expect(find.byType(ImageViewerPage), findsNothing);

      // Over the picture too: a mouse has no swipe to close with.
      await _openViewer(tester, _png(w: 400, h: 400));
      await _tapOnce(tester, at: tester.getCenter(find.byType(Image).last));
      expect(find.byType(ImageViewerPage), findsNothing);
    },
  );

  testWidgets('a tap on a touch screen hides and shows the controls', (
    tester,
  ) async {
    await _openViewer(tester, _png(w: 400, h: 400));
    double closeOpacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byKey(const Key('image-viewer-close')),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(closeOpacity(), 1);
    // No zoom pill on a phone: pinch and double-tap zoom there.
    expect(find.byKey(const Key('image-zoom-bar')), findsNothing);

    await _tapOnce(tester, at: const Offset(200, 300));
    expect(find.byType(ImageViewerPage), findsOneWidget, reason: 'not closed');
    expect(closeOpacity(), 0);

    await _tapOnce(tester, at: const Offset(200, 300));
    expect(closeOpacity(), 1);

    await tester.tap(find.byKey(const Key('image-viewer-close')));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
  });

  testWidgets('swiping down closes the viewer; a short drag springs back', (
    tester,
  ) async {
    await _openViewer(tester, _png(w: 400, h: 400));
    final page = find.byKey(const Key('image-viewer-0'));

    await tester.timedDrag(
      page,
      const Offset(0, 80),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(
      tester.getCenter(page).dy,
      closeTo(300, 1),
      reason: 'the picture settles back where it was',
    );

    await tester.drag(page, const Offset(0, 260));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
  });

  testWidgets('double-tap zooms in about the tap and back out; zoomed '
      'pictures pan instead of paging', (tester) async {
    await _openGallery(tester, [_png(w: 40, h: 40), _png(w: 40, h: 40)]);
    expect(find.text('1 / 2'), findsOneWidget);

    await _doubleTap(tester, const Offset(200, 300));
    expect(_scaleOf(tester), closeTo(2.5, 0.01));
    // About the tap: what was under it still is.
    final view = _viewOf(tester);
    expect(
      MatrixUtils.transformPoint(view, const Offset(200, 300)),
      offsetMoreOrLessEquals(const Offset(200, 300), epsilon: 0.5),
    );

    // A sideways drag now moves the picture, not to the next one.
    await tester.drag(
      find.byKey(const Key('image-viewer-0')),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(
      _viewOf(tester).getTranslation().x,
      lessThan(view.getTranslation().x),
    );

    await _doubleTap(tester, const Offset(200, 300));
    expect(_scaleOf(tester), closeTo(1, 0.01));

    await tester.drag(
      find.byKey(const Key('image-viewer-0')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('a pinch zooms about the fingers, and one below fit springs '
      'back', (tester) async {
    await _openViewer(tester, _png(w: 40, h: 40));
    Future<void> pinch(double from, double to) async {
      const centre = Offset(400, 300);
      final a = await tester.startGesture(centre - Offset(from, 0));
      final b = await tester.startGesture(centre + Offset(from, 0));
      for (var i = 1; i <= 10; i++) {
        final gap = from + (to - from) * i / 10;
        await a.moveTo(centre - Offset(gap, 0));
        await b.moveTo(centre + Offset(gap, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
    }

    await pinch(50, 150);
    // Spread to about three times the span (counted from where the pinch
    // was recognised); the centre between the fingers holds.
    final spread = _scaleOf(tester);
    expect(spread, greaterThan(2));
    // About the fingers, not the corner: the middle stays near the middle
    // (it moved only as far as the fingers' centre did while the pinch was
    // being recognised), where a corner-anchored zoom would throw it 500 px.
    expect(
      MatrixUtils.transformPoint(_viewOf(tester), const Offset(400, 300)),
      offsetMoreOrLessEquals(const Offset(400, 300), epsilon: 15),
    );
    await tester.pumpAndSettle();
    expect(_scaleOf(tester), closeTo(spread, 0.001), reason: 'it stays');

    await pinch(150, 20);
    // Pinched well below fit, it gives less and less, then springs back.
    expect(_scaleOf(tester), greaterThan(0.6));
    expect(_scaleOf(tester), lessThan(1));
    await tester.pumpAndSettle();
    expect(_scaleOf(tester), closeTo(1, 0.001));
    expect(_viewOf(tester).getTranslation().x, closeTo(0, 0.5));
  });

  testWidgets('a short flick turns the page; a flick back does not', (
    tester,
  ) async {
    final pictures = [for (var i = 0; i < 3; i++) _png(w: 40, h: 40)];
    await _openGallery(tester, pictures, index: 1);
    expect(find.text('2 / 3'), findsOneWidget);

    // Pulled most of the way toward the first, then flicked back the other
    // way: it returns to where it was, not on past it.
    final finger = await tester.startGesture(const Offset(200, 300));
    for (var i = 0; i < 20; i++) {
      await finger.moveBy(const Offset(15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 4; i++) {
      await finger.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    // A quick 80 px flick is enough to turn it.
    await tester.fling(
      find.byKey(const Key('image-viewer-1')),
      const Offset(-80, 0),
      1500,
    );
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
  });

  testWidgets('a zoomed picture stays within its edges, and pulled past its '
      'side hands over to the next', (tester) async {
    await _openGallery(tester, [_png(w: 40, h: 40), _png(w: 40, h: 40)]);
    await _doubleTap(tester, const Offset(400, 300));
    final page = find.byKey(const Key('image-viewer-0'));

    // Pulled right, past the left edge: there is no picture before this one,
    // so it gives and springs back to the edge.
    await tester.drag(page, const Offset(2000, 0));
    await tester.pumpAndSettle();
    final edge = MatrixUtils.transformRect(
      _viewOf(tester),
      Offset.zero & const Size(800, 600),
    );
    expect(edge.left, closeTo(0, 0.5), reason: 'flush with the screen edge');
    expect(find.text('1 / 2'), findsOneWidget);

    // Pulled left past its right edge, the next picture comes in.
    await tester.drag(page, const Offset(-3500, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    // The one left behind opens at fit again.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(_scaleOf(tester), closeTo(1, 0.001));
  });

  testWidgets('a lifted picture follows the finger any way, and springs '
      'back when let go near', (tester) async {
    await _openViewer(tester, _png(w: 40, h: 40));
    final page = find.byKey(const Key('image-viewer-0'));
    double backdrop() => tester
        .widget<ColoredBox>(
          find
              .descendant(
                of: find.byType(ImageViewerPage),
                matching: find.byType(ColoredBox),
              )
              .first,
        )
        .color
        .a;

    final finger = await tester.startGesture(const Offset(400, 300));
    await finger.moveBy(const Offset(0, 30));
    await tester.pump();
    await finger.moveBy(const Offset(60, 50));
    await tester.pump();
    // Wherever the finger goes from there, the picture's centre goes.
    final lifted = tester.getCenter(page) - const Offset(400, 300);
    expect(lifted.dx, closeTo(60, 1));
    expect(lifted.dy, closeTo(50, 1));
    expect(backdrop(), lessThan(1), reason: 'the conversation shows through');
    // The controls step aside while it is lifted.
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: find.byKey(const Key('image-viewer-close')),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isTrue,
    );

    await finger.up();
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(
      tester.getCenter(page),
      offsetMoreOrLessEquals(const Offset(400, 300), epsilon: 0.5),
    );
    expect(backdrop(), 1);

    // Sideways and up, far enough: it closes.
    await tester.drag(page, const Offset(-90, -200));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
  });

  testWidgets(
    'desktop pages with arrows and zooms with the wheel about the pointer',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      await _openGallery(tester, [_png(w: 40, h: 40), _png(w: 40, h: 40)]);
      Finder arrow(String which) => find.byKey(Key('image-viewer-$which'));
      bool shown(String which) => !tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: arrow(which),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring;
      expect(shown('prev'), isFalse, reason: 'nothing before the first');
      expect(shown('next'), isTrue);

      await tester.tap(arrow('next'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(shown('next'), isFalse);
      expect(shown('prev'), isTrue);

      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      const at = Offset(300, 200);
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -300)));
      await tester.pump();
      expect(_scaleOf(tester, 1), greaterThan(2));
      expect(
        MatrixUtils.transformPoint(_viewOf(tester, 1), at),
        offsetMoreOrLessEquals(at, epsilon: 0.5),
        reason: 'what was under the pointer still is',
      );
      expect(find.byType(ImageViewerPage), findsOneWidget);
    },
  );

  testWidgets('arrow keys page and Escape closes', (tester) async {
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => ImageViewerPage.show(context, [_png(), _png()], 0),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
  });

  testWidgets('a thumbnail flies into the viewer and back', (tester) async {
    final images = resolveImageUrls([_dataUrl()]);
    await tester.pumpWidget(_wrap(MessageImagesView(images: images)));
    await tester.tap(find.byKey(const Key('msg-image-0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Mid-flight, the picture is in the overlay between the two places.
    expect(find.byType(Hero), findsNWidgets(2));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    await tester.tap(find.byKey(const Key('image-viewer-close')));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('desktop zoom bar', () {
    final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

    testWidgets('steps, clamps and resets', variant: desktop, (tester) async {
      await _openViewer(tester, _png(w: 40, h: 40));
      expect(find.byKey(const Key('image-zoom-bar')), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);

      // Zooming out is disabled only at the floor, so it works from 100%.
      await tester.tap(find.byKey(const Key('image-zoom-out')));
      await tester.pumpAndSettle();
      expect(find.text('80%'), findsOneWidget);

      // In twice: 80 → 100 → 125.
      await tester.tap(find.byKey(const Key('image-zoom-in')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('image-zoom-in')));
      await tester.pumpAndSettle();
      expect(find.text('125%'), findsOneWidget);

      // Tapping the readout snaps back to 100% — the fast way out of a
      // deep zoom.
      await tester.tap(find.byKey(const Key('image-zoom-reset')));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
    });

    testWidgets('disables its buttons at the limits', variant: desktop, (
      tester,
    ) async {
      await _openViewer(tester, _png(w: 40, h: 40));
      // Walk to the ceiling; the step is multiplicative so this terminates
      // well before the loop bound.
      for (var i = 0; i < 12; i++) {
        final btn = tester.widget<IconButton>(
          find.byKey(const Key('image-zoom-in')),
        );
        if (btn.onPressed == null) break;
        await tester.tap(find.byKey(const Key('image-zoom-in')));
        await tester.pumpAndSettle();
      }
      expect(find.text('600%'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('image-zoom-in')))
            .onPressed,
        isNull,
        reason: 'at max zoom the + button must say so, not silently no-op',
      );
    });
  });

  testWidgets('thumbnail reveals a save button on hover (desktop)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final images = resolveImageUrls([_dataUrl()]);
      await tester.pumpWidget(_wrap(MessageImagesView(images: images)));
      await tester.pumpAndSettle();

      // No save affordance until the pointer hovers the thumbnail.
      expect(find.byIcon(AppIcons.download_outlined), findsNothing);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.byType(Image)));
      await tester.pumpAndSettle();

      expect(find.byIcon(AppIcons.download_outlined), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('the viewer keeps the Windows caption buttons', (tester) async {
    // The viewer fills the window, so it replaces the title bar. On Windows the
    // native caption buttons are gone (TitleBarStyle.hidden), so a viewer that
    // doesn't redraw them leaves the window with no way to be closed, minimised
    // or maximised for as long as an image is open.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _openViewer(tester, _png());
      // Asserted by tooltip, not by icon: the zoom bar's own −/+ controls reuse
      // AppIcons.remove, so an icon finder can't tell them from a caption button.
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(find.byTooltip(l10n.windowMinimize), findsOneWidget);
      expect(find.byTooltip(l10n.windowMaximize), findsOneWidget);
      expect(find.byTooltip(l10n.windowClose), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
