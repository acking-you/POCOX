import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/screens/app_session/activity_cards.dart';
import 'package:pocox/src/screens/app_session/transcript_context.dart';
import 'package:pocox/src/screens/app_session/transcript_model.dart';
import 'package:pocox/src/widgets/turn_minimap.dart';
import 'package:pocox/src/widgets/turn_outline.dart';

Widget host(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

/// Frames enough for a sheet to open or a list to settle, where a spinner
/// would keep `pumpAndSettle` waiting for good.
Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  for (final desktop in [false, true]) {
    testWidgets('searchable 10000-turn outline stays lazy, desktop=$desktop', (
      t,
    ) async {
      debugDefaultTargetPlatformOverride = desktop
          ? TargetPlatform.macOS
          : TargetPlatform.android;
      t.view.physicalSize = desktop
          ? const Size(1200, 900)
          : const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final items = List.generate(
        10000,
        (i) => TurnMinimapItem(
          rowIndex: -1,
          turnId: 'turn-$i',
          userText: 'Request ${i + 1}',
          assistantText: 'Response ${i + 1}',
        ),
      );
      TurnMinimapItem? selected;
      await t.pumpWidget(
        host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => selected = await showTurnOutline(
                context,
                items: items,
                current: 5000,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      expect(t.widgetList(find.byType(ListTile)).length, lessThan(20));
      expect(find.text('Request 5001'), findsOneWidget);
      await t.enterText(find.byKey(const Key('turn-outline-search')), '9999');
      await t.pumpAndSettle();
      expect(find.byType(ListTile), findsOneWidget);
      expect(find.text('Request 9999'), findsOneWidget);
      expect(selected, isNull);
      await t.tap(find.text('Request 9999'));
      await t.pumpAndSettle();
      expect(selected?.turnId, 'turn-9998');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  group('a turn\'s steps open in a sheet that follows them', () {
    late List<TranscriptItem> steps;
    late ValueNotifier<int> changes;

    TranscriptItem step(int i, {bool streaming = false}) => TranscriptItem(
      id: 's-$i',
      type: 'commandExecution',
      title: 'pwd $i',
      text: '/project',
      turnId: 'turn',
      streaming: streaming,
    );

    /// The fold in a conversation whose rows are [steps]: the sheet reads
    /// them again whenever [changes] says they changed.
    Future<void> mount(WidgetTester t, {bool active = false}) async {
      changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      await t.pumpWidget(
        host(
          TranscriptContext(
            changes: changes,
            workFrom: (first) => first == steps.first.id ? [...steps] : null,
            child: SingleChildScrollView(
              child: TurnWorkCard(work: TurnWork([...steps]), active: active),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const Key('turn-work-toggle')));
      await frames(t);
    }

    Future<void> append(WidgetTester t, int count) async {
      for (var i = 0; i < count; i++) {
        steps.add(step(steps.length));
      }
      changes.value++;
      await frames(t);
    }

    Finder row(int i) => find.byKey(ValueKey('steps-row-s-$i'));

    bool onScreen(WidgetTester t, int i) {
      if (row(i).evaluate().isEmpty) return false;
      final rect = t.getRect(row(i));
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      return rect.top >= 0 && rect.bottom <= screen.height;
    }

    testWidgets('1000 steps build only what is on screen', (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      steps = List.generate(1000, step);
      await mount(t);
      expect(find.byKey(const Key('turn-steps')), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget, reason: 'a phone');
      expect(t.widgetList(row(0)).length, 1);
      final built = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('steps-row-'),
      );
      expect(built.evaluate().length, lessThan(60));
      expect(t.takeException(), isNull);
    });

    testWidgets('a running turn opens on its newest step and follows it', (
      t,
    ) async {
      steps = [...List.generate(149, step), step(149, streaming: true)];
      await mount(t, active: true);
      expect(find.byType(Dialog), findsOneWidget, reason: 'a wide window');
      expect(onScreen(t, 149), isTrue);
      expect(onScreen(t, 0), isFalse);
      await append(t, 3);
      expect(onScreen(t, 152), isTrue, reason: 'a reader at the end follows');
      expect(t.takeException(), isNull);
    });

    testWidgets('a reader scrolled up stays where they are', (t) async {
      steps = [...List.generate(149, step), step(149, streaming: true)];
      await mount(t, active: true);
      await t.drag(row(149), const Offset(0, 400));
      await frames(t);
      final held = find.byKey(const Key('turn-steps'));
      final anchor = [
        for (var i = 149; i >= 0; i--)
          if (onScreen(t, i)) i,
      ].first;
      final top = t.getTopLeft(row(anchor)).dy;
      await append(t, 3);
      expect(held, findsOneWidget);
      expect(t.getTopLeft(row(anchor)).dy, top);
      expect(onScreen(t, 152), isFalse);
      expect(t.takeException(), isNull);
    });
  });
}
