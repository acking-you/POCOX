import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/syntax_highlighter.dart';
import 'package:pocox/src/widgets/code_block.dart';
import 'package:pocox/src/widgets/code_viewer.dart';

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

Future<void> _open(
  WidgetTester tester,
  String code, {
  String language = '',
  String? title,
}) async {
  await tester.pumpWidget(
    _app(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => CodeViewerPage.show(
            context,
            code: code,
            language: language,
            title: title,
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

final _viewer = find.byKey(const Key('code-viewer'));
final _body = find.byKey(const Key('code-viewer-body'));

Finder _line(int n) => find.byKey(Key('code-viewer-line-$n'));

Finder _number(int n) =>
    find.descendant(of: _line(n), matching: find.text('$n'));

/// The code of line [n], apart from its number.
Finder _code(int n) => find.descendant(
  of: _line(n),
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() != '$n',
  ),
);

/// The highlighted line [n], under the ambient style `Text.rich` adds.
TextSpan _span(WidgetTester tester, int n) =>
    (tester.widget<RichText>(_code(n)).text as TextSpan).children!.single
        as TextSpan;

double _size(WidgetTester tester, int n) => _span(tester, n).style!.fontSize!;

/// Two fingers about [center], [from] apart, moved [to] apart, in steps.
Future<void> _pinch(
  WidgetTester tester,
  Offset center, {
  required double from,
  required double to,
}) async {
  final a = await tester.startGesture(center - Offset(from / 2, 0));
  final b = await tester.startGesture(center + Offset(from / 2, 0), pointer: 7);
  for (var i = 1; i <= 10; i++) {
    final span = from + (to - from) * i / 10;
    await a.moveTo(center - Offset(span / 2, 0));
    await b.moveTo(center + Offset(span / 2, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await a.up();
  await b.up();
}

String _numbered(int count) =>
    [for (var i = 1; i <= count; i++) 'line $i'].join('\n');

void main() {
  tearDown(() => SyntaxHighlighter.shared = SyntaxHighlighter());

  testWidgets('a code block opens full screen, titled, its lines numbered', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const CodeBlock(
          code: 'fn main() {\n    println!("hi");\n}\n',
          language: 'rust',
          label: 'main.rs',
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('code-block-expand')));
    await tester.pumpAndSettle();

    expect(_viewer, findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('code-viewer-title'))).data,
      'main.rs',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('code-viewer-details'))).data,
      'rust · 3 lines',
    );
    for (var n = 1; n <= 3; n++) {
      expect(_number(n), findsOneWidget);
    }
    expect(_line(4), findsNothing, reason: 'a trailing newline ends line 3');
    expect(
      tester.widget<RichText>(_code(2)).text.toPlainText(),
      '    println!("hi");',
    );

    await tester.tap(find.byKey(const Key('code-viewer-close')));
    await tester.pumpAndSettle();
    expect(_viewer, findsNothing);
  });

  testWidgets('one line needs no number', (tester) async {
    await _open(tester, 'cargo test --workspace', title: 'shell');
    expect(_number(1), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('code-viewer-details'))).data,
      '1 line',
    );
  });

  testWidgets('each line is coloured from one parse of the whole source', (
    tester,
  ) async {
    final parsed = <String>[];
    // `fn` is a keyword; a run that crosses the line break splits with it.
    SyntaxHighlighter.shared = SyntaxHighlighter(
      loader: (inputs) async {
        parsed.addAll([for (final input in inputs) input.code]);
        return [
          for (final _ in inputs) Uint32List.fromList([2, 1, 5, 0, 7, 1, 9, 0]),
        ];
      },
    );
    await _open(tester, 'fn a\nfn b', language: 'rust');
    expect(parsed, ['fn a\nfn b']);
    for (final n in [1, 2]) {
      final parts = _span(tester, n).children!.cast<TextSpan>();
      expect(parts.map((p) => p.text), ['fn', n == 1 ? ' a' : ' b']);
      expect(parts.first.style!.color, isNotNull, reason: 'the keyword');
      expect(parts.last.style!.color, isNull);
    }
  });

  testWidgets('a long line scrolls sideways under its fixed number, or wraps', (
    tester,
  ) async {
    await _open(tester, 'short\n${'word ' * 80}\nend');
    final height = tester.getSize(_line(1)).height;
    expect(tester.getSize(_line(2)).height, height);
    final number = tester.getTopLeft(_number(2));
    final code = tester.getTopLeft(_code(2));

    await tester.drag(_body, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_number(2)), number, reason: 'the number stays');
    expect(tester.getTopLeft(_code(2)).dx, lessThan(code.dx - 250));

    await tester.tap(find.byKey(const Key('code-viewer-wrap')));
    await tester.pumpAndSettle();
    expect(tester.getSize(_line(2)).height, greaterThan(height * 3));
    expect(
      tester.getSize(_line(1)).height,
      moreOrLessEquals(height, epsilon: 0.5),
    );
    expect(
      tester.getTopLeft(_code(2)).dx,
      code.dx,
      reason: 'wrapping brings the code back to the start',
    );
    expect(
      tester.getTopLeft(_number(2)).dy,
      tester.getTopLeft(_code(2)).dy,
      reason: 'a wrapped line is numbered at its first row',
    );
    expect(
      tester.widget<IconButton>(find.byKey(const Key('code-viewer-wrap'))),
      isA<IconButton>().having((b) => b.isSelected, 'isSelected', isTrue),
    );
  });

  testWidgets('copy takes the whole source', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    const source = 'a\r\nb\n';
    await _open(tester, source);
    await tester.tap(find.byKey(const Key('code-viewer-copy')));
    await tester.pump();
    expect(copied, source);
    expect(find.text('Copied'), findsWidgets);
  });

  testWidgets('a pinch sizes the text about the fingers, past the limits like '
      'a rubber band, and says the size', (tester) async {
    await _open(tester, _numbered(200));
    final base = _size(tester, 1);
    final center = tester.getCenter(_body);
    final under = tester.getTopLeft(_line(20)).dy;
    // Line 20 is about a third of the way down: keep it near the fingers.
    final focal = Offset(center.dx, under + 5);

    await _pinch(tester, focal, from: 100, to: 200);
    expect(_size(tester, 20), moreOrLessEquals(base * 2, epsilon: 0.5));
    expect(
      tester.getTopLeft(_line(20)).dy,
      moreOrLessEquals(under, epsilon: 25),
      reason: 'the line under the fingers stays under them',
    );
    expect(find.text('200%'), findsOneWidget);

    // Far past the ceiling: it gives less and less, then settles on it.
    await _pinch(tester, focal, from: 40, to: 400);
    expect(_size(tester, 20), lessThan(base * 2 * 10));
    await tester.pumpAndSettle();
    expect(_size(tester, 20), 32);

    // Tapping the readout resets; it then fades away.
    await _pinch(tester, focal, from: 200, to: 190);
    await tester.tap(find.byKey(const Key('code-viewer-size')));
    await tester.pumpAndSettle();
    expect(_size(tester, 20), base);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.byKey(const Key('code-viewer-size')),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity,
      0,
    );
  });

  testWidgets('a pinch moves the code only as a zoom: no scroll, no pull, '
      'no fling', (tester) async {
    await _open(tester, _numbered(300));
    final top = tester.getTopLeft(_viewer).dy;
    final base = _size(tester, 20);
    final line = tester.getTopLeft(_line(20));
    final start = Offset(tester.getCenter(_body).dx, line.dy + 5);
    // Both fingers move down as they spread. A drag would scroll the code
    // down with them, or pull the page; a zoom keeps what was under the
    // fingers under them.
    final a = await tester.startGesture(start - const Offset(40, 0));
    final b = await tester.startGesture(
      start + const Offset(40, 0),
      pointer: 7,
    );
    for (var i = 1; i <= 8; i++) {
      await a.moveTo(start + Offset(-40.0 - i * 5, i * 15.0));
      await b.moveTo(start + Offset(40.0 + i * 5, i * 15.0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await b.up();
    await a.up();
    await tester.pump();
    final zoomed = _size(tester, 20);
    expect(zoomed, moreOrLessEquals(base * 2, epsilon: 0.5));
    final end = start.dy + 120;
    final after = tester.getTopLeft(_line(20)).dy;
    expect(after, moreOrLessEquals(end - 5 * zoomed / base, epsilon: 3));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_line(20)).dy, after, reason: 'no fling');
    expect(tester.getTopLeft(_viewer).dy, top, reason: 'nor a pull');
  });

  testWidgets('pulled down from the top the page lifts away and closes; a '
      'short pull springs back', (tester) async {
    await _open(tester, _numbered(100));
    final top = tester.getTopLeft(_viewer).dy;

    // Short and slow: it follows, then springs back.
    final gesture = await tester.startGesture(tester.getCenter(_body));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getTopLeft(_viewer).dy, greaterThan(top + 20));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_viewer).dy, top);
    expect(_viewer, findsOneWidget);

    // Far enough: it closes.
    await tester.timedDrag(
      _body,
      const Offset(0, 260),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(_viewer, findsNothing);
  });

  testWidgets('scrolled code scrolls back to its top before the page lifts', (
    tester,
  ) async {
    await _open(tester, _numbered(200));
    await tester.drag(_body, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(_line(1), findsNothing);
    final top = tester.getTopLeft(_viewer).dy;

    await tester.timedDrag(
      _body,
      const Offset(0, 250),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(_viewer, findsOneWidget, reason: 'the code took the pull');
    expect(tester.getTopLeft(_viewer).dy, top);
  });

  testWidgets('a long source is laid out a line at a time', (tester) async {
    await _open(tester, _numbered(20000));
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('code-viewer-line-'),
    );
    expect(rows, findsWidgets);
    expect(tester.widgetList(rows).length, lessThan(200));
    expect(
      tester.widget<Text>(find.byKey(const Key('code-viewer-details'))).data,
      '20000 lines',
    );
    // Lines are a fixed height apart, so the scrollbar's end is the end.
    await tester.fling(_body, const Offset(0, -20000), 20000);
    for (var i = 0; i < 40 && _line(20000).evaluate().isEmpty; i++) {
      await tester.fling(_body, const Offset(0, -20000), 20000);
      await tester.pumpAndSettle();
    }
    expect(_number(20000), findsOneWidget);
  });

  group('desktop', () {
    final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

    testWidgets(
      'keys and the size controls size the text; Escape closes',
      variant: desktop,
      (tester) async {
        await _open(tester, _numbered(40));
        final base = _size(tester, 1);
        Finder shown(String percent) => find.descendant(
          of: find.byKey(const Key('code-viewer-reset')),
          matching: find.text(percent),
        );
        expect(shown('100%'), findsOneWidget);
        expect(
          find.byKey(const Key('code-viewer-size')),
          findsNothing,
          reason: 'the bar says the size on desktop',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await tester.pumpAndSettle();
        expect(_size(tester, 1), moreOrLessEquals(base * 1.15));
        await tester.tap(find.byKey(const Key('code-viewer-larger')));
        await tester.pumpAndSettle();
        expect(shown('132%'), findsOneWidget);

        await tester.tap(find.byKey(const Key('code-viewer-reset')));
        await tester.pumpAndSettle();
        expect(_size(tester, 1), base);

        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.minus);
          await tester.pumpAndSettle();
        }
        expect(_size(tester, 1), 8);
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('code-viewer-smaller')))
              .onPressed,
          isNull,
          reason: 'at the floor the − button says so',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
        await tester.pumpAndSettle();
        expect(_size(tester, 1), base);

        // The code scrolls by keys too.
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pumpAndSettle();
        expect(_number(40), findsOneWidget);
        expect(_line(1), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.pumpAndSettle();
        expect(_number(1), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_viewer, findsNothing);
      },
    );

    testWidgets(
      'the wheel scrolls, and zooms with Ctrl held',
      variant: desktop,
      (tester) async {
        await _open(tester, _numbered(200));
        final base = _size(tester, 1);
        final mouse = TestPointer(1, PointerDeviceKind.mouse);
        final at = tester.getCenter(_body);
        await tester.sendEventToBinding(mouse.hover(at));
        final before = tester.getTopLeft(_line(20)).dy;
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 300)));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(_line(20)).dy,
          moreOrLessEquals(before - 300, epsilon: 1),
          reason: 'a plain wheel scrolls',
        );
        // Line 28 is under the pointer, where a zoom keeps it.
        expect(_size(tester, 28), base);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, -200)));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(_size(tester, 28), greaterThan(base * 1.4));
      },
    );

    testWidgets('pulling never closes on desktop', variant: desktop, (
      tester,
    ) async {
      await _open(tester, _numbered(20));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
      await gesture.down(tester.getCenter(_body));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });
  });
}
