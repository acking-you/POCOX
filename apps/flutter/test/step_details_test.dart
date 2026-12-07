import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/screens/app_session/activity_cards.dart';
import 'package:pocox/src/screens/app_session/step_body.dart';
import 'package:pocox/src/screens/app_session/transcript_context.dart';
import 'package:pocox/src/screens/app_session/transcript_model.dart';
import 'package:pocox/src/widgets/adaptive_sheet.dart';
import 'package:pocox/src/widgets/code_block.dart';
import 'package:pocox/src/widgets/message_images.dart';

Uint8List _png() =>
    img.encodePng(img.Image(width: 12, height: 8, numChannels: 3));

String _dataUrl() => 'data:image/png;base64,${base64Encode(_png())}';

Future<void> _pump(WidgetTester t, Widget child) async {
  await t.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await t.pump();
}

void main() {
  testWidgets('a tool call that returned a picture shows it as a thumbnail', (
    t,
  ) async {
    final item = TranscriptItem(
      id: 'm1',
      type: 'mcpToolCall',
      title: 'browser.screenshot',
      text:
          '{"result":{"content":[{"type":"image","data":"[image, 9 bytes]"}]}}',
      images: resolveImageUrls([_dataUrl()]),
    );
    await _pump(t, ActivityCard(item: item));
    expect(find.byKey(const Key('msg-image-0')), findsOneWidget);
    // Tapping the picture opens it, not the step.
    await t.tap(find.byKey(const Key('msg-image-0')));
    await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(find.byKey(const Key('step-details')), findsNothing);
  });

  testWidgets('tapping a step opens its full input and output in a sheet', (
    t,
  ) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final output = List.generate(60, (i) => 'line $i').join('\n');
    final item = TranscriptItem(
      id: 'c1',
      type: 'commandExecution',
      title: 'cargo test',
      text: '$output\n[exit 1]',
    );
    await _pump(t, ActivityCard(item: item));
    // Nothing expands in place.
    expect(find.byType(StepBody), findsNothing);
    await t.tap(find.byKey(const ValueKey('step-open-c1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('step-details')), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget, reason: 'a phone sheet');
    final body = t.widget<StepBody>(find.byType(StepBody));
    expect(body.bounded, isFalse, reason: 'the sheet scrolls, not each block');
    final command = t.widget<CodeBlock>(find.byKey(const Key('step-command')));
    expect(command.code, 'cargo test');
    final shown = t.widget<CodeBlock>(find.byKey(const Key('step-output')));
    expect(shown.code, output, reason: 'every line, not a bounded peek');
    expect(shown.maxHeight, isNull);
    expect(find.text('exit 1'), findsOneWidget);
  });

  testWidgets('the sheet opens part way, drags to full height and drags '
      'down to close', (t) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final item = TranscriptItem(
      id: 'c1',
      type: 'commandExecution',
      title: 'cargo test',
      text: List.generate(80, (i) => 'line $i').join('\n'),
    );
    await _pump(t, ActivityCard(item: item));
    await t.tap(find.byKey(const ValueKey('step-open-c1')));
    await t.pumpAndSettle();
    final sheet = find.byType(ResizableSheetBody);
    double height() => t.getSize(sheet).height;
    expect(height(), closeTo(480, 1), reason: 'opens at 60% of the screen');

    // Its header is a handle on the whole sheet.
    final header = find.byKey(const Key('sheet-close'));
    await t.drag(header, const Offset(0, -500));
    await t.pumpAndSettle();
    expect(height(), closeTo(800, 1));

    await t.drag(header, const Offset(0, 700));
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets('a wide window shows the details as a dialog', (t) async {
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final item = TranscriptItem(
      id: 'w1',
      type: 'webSearch',
      title: 'flutter hero',
      text: '{"query":"flutter hero"}',
    );
    await _pump(t, ActivityCard(item: item));
    await t.tap(find.byKey(const ValueKey('step-open-w1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('step-details')), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('the sheet follows a running step', (t) async {
    final item = TranscriptItem(
      id: 'c2',
      type: 'commandExecution',
      title: 'make',
      text: 'compiling',
      streaming: true,
    );
    final changes = ValueNotifier<int>(0);
    addTearDown(changes.dispose);
    TranscriptItem? current = item;
    await _pump(
      t,
      TranscriptContext(
        changes: changes,
        itemById: (id) => id == 'c2' ? current : null,
        child: ActivityCard(item: item),
      ),
    );
    await t.tap(find.byKey(const ValueKey('step-open-c2')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Running…'), findsOneWidget);

    // A delta appends in place; a history reload replaces the row.
    current = TranscriptItem(
      id: 'c2',
      type: 'commandExecution',
      title: 'make',
      text: 'compiling\nlinked\n[exit 0]',
    );
    changes.value++;
    // The card behind still spins for its own copy, so pump, not settle.
    await t.pump();
    final shown = t.widget<CodeBlock>(find.byKey(const Key('step-output')));
    expect(shown.code, 'compiling\nlinked');
    expect(find.text('Running…'), findsNothing);

    // Gone from the conversation, the sheet keeps what it last showed.
    current = null;
    changes.value++;
    await t.pump();
    expect(find.byKey(const Key('step-output')), findsOneWidget);
  });

  testWidgets('a viewed image is read from the host and shown, also with '
      'the work folded away', (t) async {
    final reads = <String>[];
    final bytes = _png();
    final item = TranscriptItem(
      id: 'v1',
      type: 'imageView',
      title: '/work/shot.png',
    );
    await _pump(
      t,
      TranscriptContext(
        hostImageLoader: (path) async {
          reads.add(path);
          return bytes;
        },
        imageCacheScope: 'host:t1',
        child: TurnWorkCard(
          work: TurnWork([
            TranscriptItem(id: 'r1', type: 'commandExecution', title: 'ls'),
            item,
          ]),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(reads, ['/work/shot.png']);
    expect(find.byKey(const Key('msg-image-0')), findsOneWidget);

    // Its steps open in a sheet, where the picture is on its own step,
    // read through the conversation's cache rather than again.
    await t.tap(find.byKey(const Key('turn-work-toggle')));
    await t.pumpAndSettle();
    final sheet = find.byKey(const Key('turn-steps'));
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('steps-row-v1')),
        matching: find.byKey(const Key('msg-image-0')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('steps-row-r1')), findsOneWidget);
    expect(reads, ['/work/shot.png']);
  });

  testWidgets('a path merely named in a step is never read', (t) async {
    final reads = <String>[];
    await _pump(
      t,
      TranscriptContext(
        hostImageLoader: (path) async {
          reads.add(path);
          return null;
        },
        child: ActivityCard(
          item: TranscriptItem(
            id: 'c3',
            type: 'commandExecution',
            title: 'cat /home/u/.ssh/key.png',
            text: '/home/u/.ssh/key.png',
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(reads, isEmpty);
    expect(find.byType(MessageImagesView), findsNothing);
  });
}
