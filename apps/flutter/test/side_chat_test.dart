import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocox/src/bridge_api.dart';
import 'package:pocox/src/screens/app_session/side_chat_sheet.dart';
import 'package:pocox/src/screens/app_session/side_pull.dart';
import 'package:pocox/src/screens/app_session_screen.dart';

import 'fake_bridge_api.dart';
import 'support/screen_harness.dart';

const service = 'pcx:side:app:default';
const items = [
  ThreadItem(
    id: 'u1',
    itemType: 'userMessage',
    title: '',
    text: 'refactor the parser',
    turnId: 'turn-1',
  ),
  ThreadItem(
    id: 'a1',
    itemType: 'agentMessage',
    title: '',
    text: 'done refactoring',
    turnId: 'turn-1',
    turnCompletedAt: 100,
  ),
];

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<FakeBridgeApi> open(
  WidgetTester t, {
  String key = service,
  List<ThreadItem> history = items,
}) async {
  final api = FakeBridgeApi()
    ..appThreads.clear()
    ..appThreads.add(
      const ThreadMeta(id: 'main', preview: 'Main', cwd: '/repo', updatedAt: 1),
    )
    ..readResult = ThreadHistory(items: history, running: false);
  await api.appConnect(key, 28080);
  await t.pumpWidget(
    host(AppSessionScreen(serviceKey: key, threadId: 'main'), api),
  );
  await frames(t);
  return api;
}

/// Haptic calls made, by `HapticFeedbackType` name.
List<String> recordHaptics(WidgetTester t) {
  final calls = <String>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add('${call.arguments}'.split('.').last);
      }
      return null;
    },
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

void main() {
  setUp(AppSessionScreen.debugResetThreadMemory);

  testWidgets(
    'pulling up past the end fills a ring; letting go when full opens a '
    'side chat',
    // iOS lists bounce on their own; on Android the end opens for the pull.
    variant: TargetPlatformVariant(const {
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
    (t) async {
      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final haptics = recordHaptics(t);
      final api = await open(t);

      final last = find.text('done refactoring');
      expect(last, findsOneWidget);
      final rest = t.getTopLeft(last).dy;
      final gesture = await t.startGesture(t.getCenter(last));
      // A short pull only promises, in the space it opens.
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await t.pump();
      }
      expect(find.byKey(const Key('side-chat-pull-hint')), findsOneWidget);
      expect(find.text('上拉开启旁支对话'), findsOneWidget);
      expect(t.getTopLeft(last).dy, lessThan(rest), reason: 'the end opens');
      final ring = t.widget<SidePullIndicator>(find.byType(SidePullIndicator));
      expect(ring.progress, inExclusiveRange(0, 1));
      expect(haptics, isEmpty);
      // Full, it arms with a tick.
      for (
        var i = 0;
        i < 60 && find.text('松手即可开启旁支对话').evaluate().isEmpty;
        i++
      ) {
        await gesture.moveBy(const Offset(0, -10));
        await t.pump();
      }
      expect(find.text('松手即可开启旁支对话'), findsOneWidget);
      expect(
        t.widget<SidePullIndicator>(find.byType(SidePullIndicator)).armed,
        isTrue,
      );
      expect(haptics, ['selectionClick']);

      await gesture.up();
      await frames(t);
      expect(haptics, ['selectionClick', 'mediumImpact']);
      expect(api.sideChatStarts, [(service, 'main')]);
      expect(find.byType(SideChatSheet), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byKey(const Key('side-chat-pull-hint')), findsNothing);
    },
  );

  testWidgets(
    'a swipe that reaches the end on the way is still reading',
    variant: TargetPlatformVariant(const {
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
    (t) async {
      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final haptics = recordHaptics(t);
      final api = await open(
        t,
        history: [
          for (var i = 0; i < 20; i++)
            ThreadItem(
              id: 'm$i',
              itemType: i.isEven ? 'userMessage' : 'agentMessage',
              title: '',
              text: 'message $i\n\n${'More of the conversation. ' * 8}',
              turnId: 'turn-${i ~/ 2}',
              turnCompletedAt: i.isOdd ? 100 : null,
            ),
        ],
      );
      final list = find.byKey(const Key('chat-conversation-layer'));
      await t.drag(list, const Offset(0, 600));
      await frames(t);
      // One long swipe from mid-conversation runs past the end.
      final gesture = await t.startGesture(t.getCenter(list));
      for (var i = 0; i < 40; i++) {
        await gesture.moveBy(const Offset(0, -40));
        await t.pump();
      }
      await gesture.up();
      await frames(t);
      expect(api.sideChatStarts, isEmpty);
      expect(find.byType(SideChatSheet), findsNothing);
      expect(haptics, isEmpty);
    },
  );

  testWidgets(
    'a pull let go before the ring is full opens nothing and closes',
    variant: TargetPlatformVariant(const {
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
    (t) async {
      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final haptics = recordHaptics(t);
      final api = await open(t);
      final last = find.text('done refactoring');
      final rest = t.getTopLeft(last).dy;
      final gesture = await t.startGesture(t.getCenter(last));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await t.pump();
      }
      expect(
        t.widget<SidePullIndicator>(find.byType(SidePullIndicator)).armed,
        isFalse,
      );
      await gesture.up();
      await t.pumpAndSettle();
      expect(api.sideChatStarts, isEmpty);
      expect(find.byType(SideChatSheet), findsNothing);
      expect(haptics, isEmpty);
      expect(find.byKey(const Key('side-chat-pull-hint')), findsNothing);
      expect(t.getTopLeft(last).dy, rest, reason: 'the end springs back');
    },
  );

  testWidgets(
    'a side chat asks read-only, answers in the sheet, and leaves the '
    'conversation alone; closing ends it',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (t) async {
      await t.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = await open(t);
      await t.tap(find.byKey(const Key('conversation-menu')));
      await frames(t);
      await t.tap(find.byKey(const Key('session-side-chat')));
      await frames(t);
      expect(api.sideChatStarts, [(service, 'main')]);
      expect(find.byType(Dialog), findsOneWidget, reason: 'wide: a dialog');
      // The fake names its first new thread so.
      const side = 'side-0';
      expect(find.text('旁支对话'), findsOneWidget);

      await t.enterText(
        find.byKey(const Key('side-chat-input')),
        'why this parser?',
      );
      await t.pump();
      await t.tap(find.byKey(const Key('side-chat-send')));
      await frames(t);

      expect(api.turnStartCalls.last.$2, side);
      expect(api.lastApproval, 'never', reason: 'nowhere to answer one');
      expect(api.lastSandbox, 'read-only');
      final sheet = find.byType(SideChatSheet);
      expect(
        find.descendant(of: sheet, matching: find.text('why this parser?')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('echo: why this parser?', findRichText: true),
        ),
        findsOneWidget,
      );

      // Another conversation's events stay out of the side chat.
      api.pushEvent(
        service,
        const AppEvent(
          kind: 'item/completed',
          threadId: 'main',
          itemId: 'elsewhere',
          itemType: 'agentMessage',
          text: 'main thread text',
          raw: '{}',
        ),
      );
      await frames(t);
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('main thread text', findRichText: true),
        ),
        findsNothing,
      );

      await t.tap(find.byKey(const Key('side-chat-close')));
      await frames(t);
      expect(find.byType(SideChatSheet), findsNothing);
      expect(api.sideChatCloses, [(service, side)]);
      // Nothing of it reached the conversation.
      expect(find.text('why this parser?'), findsNothing);
      expect(find.textContaining('echo:', findRichText: true), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('a refused side chat says why and can retry', (t) async {
    final api = await open(t);
    api.sideChatError = Exception('send a message first');
    await t.tap(find.byKey(const Key('conversation-menu')));
    await frames(t);
    await t.tap(find.byKey(const Key('session-side-chat')));
    await frames(t);
    expect(find.byKey(const Key('side-chat-error')), findsOneWidget);
    expect(find.textContaining('send a message first'), findsOneWidget);
    await t.tap(find.text('重试'));
    await frames(t);
    expect(find.byKey(const Key('side-chat-error')), findsNothing);
    expect(api.sideChatStarts.length, 2);
  });

  testWidgets('only Codex conversations offer a side chat', (t) async {
    await open(t, key: 'pcx:side:acp:claude');
    await t.tap(find.byKey(const Key('conversation-menu')));
    await frames(t);
    expect(find.byKey(const Key('session-side-chat')), findsNothing);
  });
}
