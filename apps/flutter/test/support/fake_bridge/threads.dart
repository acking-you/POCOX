part of '../../fake_bridge_api.dart';

mixin _FakeThreads on _FakeBridgeState {
  /// Every [appThreadFork] call: service, source thread and turn boundary.
  final List<(String, String, String?)> forkCalls = [];

  /// Holds the next [appThreadFork] until completed.
  Completer<void>? forkGate;

  /// Thrown by the next [appThreadFork]: a refusal.
  Object? forkError;

  /// Answered by the next [appThreadFork] instead of creating a session.
  ThreadForkResult? forkResult;

  /// Sessions [appThreadFork] created. As on a real host they have metadata but
  /// stay out of [appThreadList] until they have a turn of their own.
  final List<ThreadMeta> forkedThreads = [];

  /// What listed conversations branched from. As on a real host only
  /// [appThreadMetadata] says: [appThreadList] names no source.
  final Map<String, String> threadOrigins = {};

  @override
  Future<ThreadMeta?> appThreadMetadata(
    String serviceKey,
    String threadId,
  ) async {
    threadMetadataCalls.add(serviceKey);
    // Mirrors the real bridge: native thread metadata exists only for the
    // Codex app-server and is refused for every other protocol.
    if (sessionProtocolOf(serviceKey) != SessionProtocol.codexAppServer) {
      throw StateError('thread metadata is not available for this service');
    }
    for (final thread in [...appThreads, ...forkedThreads]) {
      if (thread.id == threadId) {
        final origin = threadOrigins[threadId];
        return origin == null
            ? thread
            : ThreadMeta(
                id: thread.id,
                preview: thread.preview,
                name: thread.name,
                forkedFromId: origin,
                cwd: thread.cwd,
                updatedAt: thread.updatedAt,
              );
      }
    }
    return null;
  }

  @override
  Future<List<ThreadMeta>> appThreadList(String serviceKey) async {
    if (threadListGate != null) await threadListGate;
    if (disconnectOnThreadList) {
      _appConnected.remove(serviceKey);
      throw StateError(
        'request `thread/list` timed out; app-server connection closed',
      );
    }
    if (failNextThreadList) {
      failNextThreadList = false;
      throw StateError('Trying to work with closed connection');
    }
    return List.unmodifiable(appThreads);
  }

  @override
  Future<String> appRateLimits(String serviceKey) async => rateLimitsJson;

  @override
  ComposerControl composerCreate() => FakeComposerControl();

  @override
  bool turnErrorIsRefusal(String message) => const [
    'the agent is not running',
    'the agent host changed',
    'unknown session',
    'a turn is already running in this session',
    'the session is still loading',
    'too many sessions are busy',
    'too many pending operations',
    'invalid request:',
  ].any(message.toLowerCase().startsWith);

  @override
  Future<bool> appTurnCommitted(
    String service,
    String thread,
    String text,
    List<String> images,
  ) async {
    final history = await appThreadRead(service, thread);
    final latest = history.items.reversed
        .where((item) => item.itemType == 'userMessage')
        .firstOrNull;
    return latest != null &&
        latest.text.trim() == text.trim() &&
        listEquals(latest.images, images);
  }

  @override
  Future<ReviewIndex> reviewIndex(List<DiffModel> edits) async =>
      reviewIndexFixture(edits);

  @override
  Future<List<int>> historyMerge(
    List<String> currentIds,
    List<String> currentTurns,
    List<String> incomingIds,
    List<String> incomingTurns,
    List<String> turnOrder,
    bool olderPage,
  ) async {
    final current = [
      for (var i = 0; i < currentIds.length; i++)
        TranscriptItem(id: currentIds[i], type: '', turnId: currentTurns[i]),
    ];
    final incoming = [
      for (var i = 0; i < incomingIds.length; i++)
        TranscriptItem(id: incomingIds[i], type: '', turnId: incomingTurns[i]),
    ];
    final source = [...current, ...incoming];
    return fakeMergeHistoryItems(
      current,
      incoming,
      turnOrder: turnOrder,
      olderPage: olderPage,
    ).map(source.indexOf).toList();
  }

  @override
  Future<DiffModel> appGitDiff(String serviceKey, String threadId) async {
    // Answers with the tree as it was when asked, however late it arrives.
    final text = gitDiff;
    final gate = gitDiffGate;
    if (gate != null) await gate.future;
    return text;
  }

  @override
  Future<void> appCompact(String serviceKey, String threadId) async =>
      compacted = true;

  /// What [appBackgroundTerminals] lists.
  List<BackgroundTerminal> backgroundTerminals = const [];

  /// Thrown by [appBackgroundTerminals]: a host that cannot list them.
  Object? backgroundTerminalsError;

  /// Every process [appTerminateBackgroundTerminal] stopped.
  final List<String> terminatedProcesses = [];

  @override
  Future<List<BackgroundTerminal>> appBackgroundTerminals(
    String serviceKey,
    String threadId,
  ) async {
    if (backgroundTerminalsError case final error?) throw error;
    return backgroundTerminals;
  }

  @override
  Future<bool> appTerminateBackgroundTerminal(
    String serviceKey,
    String threadId,
    String processId,
  ) async {
    terminatedProcesses.add(processId);
    backgroundTerminals = [
      for (final terminal in backgroundTerminals)
        if (terminal.processId != processId) terminal,
    ];
    return true;
  }

  @override
  Future<void> appSetThreadName(
    String serviceKey,
    String threadId,
    String name,
  ) async {
    // Capture both switches before the await: they describe THIS call, and a
    // second call may arrive (and reset them) while this one is parked.
    final failThis = failSetThreadName || failNextSetThreadName;
    failNextSetThreadName = false;
    final gate = renameGate;
    if (gate != null) {
      renameGate = null;
      await gate.future;
    }
    if (failThis) throw Exception('rename refused');
    setNames[threadId] = name;
    final i = appThreads.indexWhere((t) => t.id == threadId);
    if (i >= 0) {
      appThreads[i] = appThreads[i].withName(name.isEmpty ? null : name);
    }
  }

  @override
  Future<String?> appThreadSummary(String serviceKey, String threadId) async {
    summaryCalls.add(threadId);
    final gate = summaryGate;
    if (gate != null) await gate.future;
    return summaries[threadId];
  }

  @override
  Future<List<ModelInfo>> appModelListForProject(
    String serviceKey,
    String? directory,
  ) async {
    modelListProjects.add(directory);
    final listed = projectModelLists['$serviceKey|${directory ?? ''}'];
    await projectModelListGates[directory]?.future;
    return listed ?? await appModelList(serviceKey);
  }

  @override
  Future<List<ModelInfo>> appModelList(String serviceKey) async {
    modelListServices.add(serviceKey);
    // Read when asked, like the bridge's connection catalog: an answer held
    // by the gate still reports the list of the host it was asked of.
    final listed = modelLists[serviceKey];
    final gate = modelListGate;
    await gate?.future;
    if (listed != null) return listed;
    return emptyModelList
        ? const []
        : const [
            ModelInfo(
              id: 'gpt-5.5',
              displayName: 'GPT-5.5',
              description: 'default',
              supportedReasoningEfforts: ['low', 'medium', 'high', 'xhigh'],
              defaultReasoningEffort: 'medium',
            ),
            ModelInfo(
              id: 'gpt-5',
              displayName: 'GPT-5',
              description: '',
              supportedReasoningEfforts: ['minimal', 'low', 'medium', 'high'],
              defaultReasoningEffort: 'medium',
            ),
          ];
  }

  @override
  Future<String> appThreadStart(
    String serviceKey, {
    String? model,
    String? cwd,
    String? approvalPolicy,
    String? approvalsReviewer,
    String? serviceTier,
    String? sandbox,
  }) async {
    lastModel = model;
    lastCwd = cwd;
    lastApproval = approvalPolicy;
    lastApprovalsReviewer = approvalsReviewer;
    lastServiceTier = serviceTier;
    lastSandbox = sandbox;
    threadStartCalls.add(serviceKey);
    final resultIndex = threadStartResults.length;
    threadStartResults.add(null);
    final gate = threadStartGate;
    if (gate != null) {
      threadStartGate = null;
      await gate.future;
    }
    final error = threadStartError;
    if (error != null) {
      threadStartError = null;
      throw error;
    }
    final id = 'thread-${_threadSeq++}';
    threadStartResults[resultIndex] = id;
    final seeded = newSessionSettings;
    if (seeded != null) sessionSettings['$serviceKey|$id'] = seeded;
    appThreads.insert(
      0,
      // A host with a default project creates a folder-less session there.
      ThreadMeta(
        id: id,
        preview: '',
        cwd: cwd ?? threadStartDefaultCwd ?? '',
        updatedAt: 0,
      ),
    );
    return id;
  }

  @override
  Future<String> appRealtimeRequest(
    String serviceKey,
    String method,
    String paramsJson,
  ) async => '{}';

  /// Every [appSideChatStart] call: service and source thread.
  final List<(String, String)> sideChatStarts = [];

  /// Every [appSideChatClose] call: service and side chat thread.
  final List<(String, String)> sideChatCloses = [];

  /// Thrown by the next [appSideChatStart]: a refusal.
  Object? sideChatError;

  @override
  Future<String> appSideChatStart(String serviceKey, String threadId) async {
    sideChatStarts.add((serviceKey, threadId));
    final error = sideChatError;
    if (error != null) {
      sideChatError = null;
      throw error;
    }
    return 'side-${_threadSeq++}';
  }

  @override
  Future<void> appSideChatClose(String serviceKey, String threadId) async {
    sideChatCloses.add((serviceKey, threadId));
  }

  @override
  Future<ThreadForkResult> appThreadFork(
    String serviceKey,
    String threadId, {
    String? throughTurnId,
  }) async {
    forkCalls.add((serviceKey, threadId, throughTurnId));
    final gate = forkGate;
    if (gate != null) {
      forkGate = null;
      await gate.future;
    }
    final error = forkError;
    if (error != null) {
      forkError = null;
      throw error;
    }
    final scripted = forkResult;
    if (scripted != null) {
      forkResult = null;
      return scripted;
    }
    final source = appThreads.where((t) => t.id == threadId).firstOrNull;
    final thread = ThreadMeta(
      id: 'fork-${_threadSeq++}',
      preview: source?.preview ?? '',
      name: source?.name,
      forkedFromId: threadId,
      cwd: source?.cwd ?? '',
      updatedAt: 1,
    );
    forkedThreads.add(thread);
    return ThreadForkResult(thread: thread, boundaryConfirmed: true);
  }

  @override
  Future<void> appThreadResume(String serviceKey, String threadId) async {
    if (appThreadResumeError != null) throw appThreadResumeError!;
    lastResumed = threadId;
    final pending = pendingResumes[threadId];
    if (pending != null && pending.isNotEmpty) await pending.removeAt(0);
  }

  @override
  Future<ThreadHistory> appThreadRead(
    String serviceKey,
    String threadId, {
    bool includeTurnPages = true,
  }) async {
    threadReads.add(threadId);
    threadReadIncludesPages.add(includeTurnPages);
    final pending = pendingReads[threadId];
    if (pending != null && pending.isNotEmpty) return await pending.removeAt(0);
    return readResult;
  }

  @override
  Future<OlderPage> appThreadOlderPage(
    String serviceKey,
    String threadId,
  ) async {
    olderPageCalls++;
    if (pendingOlderPages[threadId] case final response?) return response;
    if (olderPages.isEmpty) {
      return const OlderPage(items: [], hasOlder: false);
    }
    final items = olderPages.removeLast();
    return OlderPage(items: items, hasOlder: olderPages.isNotEmpty);
  }

  @override
  Future<TurnItemsPage> appThreadTurnPage(
    String serviceKey,
    String threadId,
    String turnId, {
    bool loadMore = false,
  }) async {
    final pages = turnPages[turnId];
    if (pages != null && pages.isNotEmpty) {
      turnItemCalls.add(turnId);
      return pages.removeAt(0);
    }
    return TurnItemsPage(
      turnId: turnId,
      items: await _turnItems(turnId),
      hasMore: false,
    );
  }

  Future<List<ThreadItem>> _turnItems(String turnId) async {
    turnItemCalls.add(turnId);
    if (pendingTurnItems[turnId] case final response?) return response;
    return turnItems[turnId] ?? const [];
  }

  @override
  ThreadRuntimeConfig? appThreadRuntimeConfig(
    String serviceKey,
    String threadId,
  ) => runtimeConfig;

  /// Echoes a streamed agent reply so widget tests can assert rendering. An
  /// ACP host names the message's sender on its start and echoes the
  /// message, as the bridge does.
  @override
  Future<void> appTurnStart(
    String serviceKey,
    String threadId,
    String text, {
    List<String> images = const [],
    String? model,
    String? approvalPolicy,
    String? approvalsReviewer,
    String? serviceTier,
    String? sandbox,
    String? collaborationMode,
    String? reasoningEffort,
    String? clientId,
  }) async {
    turnStartCount++;
    turnStartCalls.add((serviceKey, threadId, text, images));
    lastTurnClientId = clientId;
    final refusal = turnStartError;
    if (refusal != null) {
      turnStartError = null;
      throw refusal;
    }
    lastTurnThread = threadId;
    lastTurnModel = model;
    lastTurnText = text;
    lastTurnImages = images;
    lastApproval = approvalPolicy;
    lastApprovalsReviewer = approvalsReviewer;
    lastServiceTier = serviceTier;
    lastSandbox = sandbox;
    lastCollaborationMode = collaborationMode;
    lastReasoningEffort = reasoningEffort;
    final lost = turnStartLostAnswer;
    if (lost != null) {
      turnStartLostAnswer = null;
      throw lost;
    }
    if (turnStartGate != null) await turnStartGate!.future;
    final c = _appEvents[serviceKey];
    if (c == null) return;
    if (!announceTurnStart) return;
    final named = clientId != null && isAcpKey(serviceKey);
    c.add(
      AppEvent(
        kind: 'turn/started',
        threadId: threadId,
        raw: named ? jsonEncode({'clientId': clientId}) : '{}',
      ),
    );
    if (named) {
      c.add(
        AppEvent(
          kind: 'item/completed',
          threadId: threadId,
          itemId: '$threadId:u$turnStartCount',
          itemType: 'userMessage',
          text: text,
          raw: jsonEncode({'clientId': clientId}),
        ),
      );
    }
    // Leave the turn running with no output when the test wants to drive the
    // reply/completion itself (Esc state-machine + queue tests).
    if (!autoCompleteTurn) return;
    c.add(
      AppEvent(
        kind: 'item/agentMessage/delta',
        threadId: threadId,
        itemId: 'a1',
        itemType: 'agentMessage',
        text: 'echo: $text',
        raw: '{}',
      ),
    );
    c.add(AppEvent(kind: 'turn/completed', threadId: threadId, raw: '{}'));
  }

  @override
  Future<String> appTurnSteer(
    String serviceKey,
    String threadId,
    String? turnId,
    String text, {
    List<String> images = const [],
  }) async {
    if (steerError != null) throw StateError(steerError!);
    lastSteerText = text;
    lastSteerImages = images;
    lastSteerTurnId = turnId;
    if (steerGate != null) await steerGate!.future;
    return turnId ?? resolvedSteerTurnId;
  }

  @override
  Future<TurnSupplement> appTurnSupplement(
    String serviceKey,
    String threadId,
    String? turnId,
    String text, {
    List<String> images = const [],
    String? clientId,
  }) async {
    supplementCalls.add((threadId, turnId, text, images));
    lastSupplementClientId = clientId;
    final gate = supplementGate;
    if (gate != null) {
      supplementGate = null;
      await gate.future;
    }
    final error = supplementError;
    if (error != null) {
      supplementError = null;
      throw error;
    }
    if (!isAcpKey(serviceKey)) {
      // Native Codex: the bridge's supplement is `turn/steer` (the
      // `SessionEngine::turn_supplement` default), with its failures, its
      // accepted turn and never "no turn running".
      final turn = await appTurnSteer(
        serviceKey,
        threadId,
        turnId,
        text,
        images: images,
      );
      return TurnSupplement(injected: true, turnId: turn);
    }
    return supplementInjects
        ? TurnSupplement(injected: true, turnId: turnId ?? resolvedSteerTurnId)
        : const TurnSupplement(injected: false);
  }

  @override
  Future<void> appTurnInterrupt(
    String serviceKey,
    String threadId, {
    String? turnId,
  }) async {
    interrupted = true;
    lastInterruptTurnId = turnId;
  }

  @override
  Future<void> appRespondApproval(
    String serviceKey,
    String requestId,
    String decision,
  ) async {
    lastApprovalRequestId = requestId;
    lastApprovalDecision = decision;
  }

  @override
  Future<void> appRespondUserInput(
    String serviceKey,
    String requestId,
    String answersJson,
  ) async => lastUserInputAnswers = answersJson;

  @override
  Future<List<LocalSession>> appLocalSessions() async {
    localSessionCalls++;
    if (localSessionError != null) throw localSessionError!;
    return localSessions;
  }

  @override
  Future<SessionLiveness> appSessionLiveness(String threadId) async =>
      liveness[threadId] ??
      SessionLiveness(
        threadId: threadId,
        turnState: 'completed',
        heldOpen: false,
        safety: 'resumable',
        allowsResume: true,
        requiresTakeover: false,
        holders: const [],
      );
}
