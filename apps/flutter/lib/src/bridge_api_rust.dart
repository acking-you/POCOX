import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:pocox/src/bridge_api.dart';
import 'package:pocox/src/git_diff.dart';
import 'package:pocox/src/rust/api/bridge.dart' as frb;
import 'package:pocox/src/rust/api/bridge/agent_tools.dart' as frb;
import 'package:pocox/src/rust/api/bridge/attachments.dart' as frb;
import 'package:pocox/src/rust/api/bridge/codex_setup.dart' as frb;
import 'package:pocox/src/rust/api/bridge/composer.dart' as frb;
import 'package:pocox/src/rust/api/bridge/connection.dart' as frb;
import 'package:pocox/src/rust/api/bridge/device_management.dart' as frb;
import 'package:pocox/src/rust/api/bridge/device_metadata.dart' as frb;
import 'package:pocox/src/rust/api/bridge/diff.dart' as frb;
import 'package:pocox/src/rust/api/bridge/events.dart' as frb;
import 'package:pocox/src/rust/api/bridge/grok.dart' as frb;
import 'package:pocox/src/rust/api/bridge/harnesses.dart' as frb;
import 'package:pocox/src/rust/api/bridge/history_projection.dart' as frb;
import 'package:pocox/src/rust/api/bridge/host_config.dart' as frb;
import 'package:pocox/src/rust/api/bridge/host_sessions.dart' as frb;
import 'package:pocox/src/rust/api/bridge/hosted_account.dart' as frb;
import 'package:pocox/src/rust/api/bridge/hosting.dart' as frb;
import 'package:pocox/src/rust/api/bridge/native_sessions.dart' as frb;
import 'package:pocox/src/rust/api/bridge/network.dart' as frb;
import 'package:pocox/src/rust/api/bridge/pairing.dart' as frb;
import 'package:pocox/src/rust/api/bridge/services.dart' as frb;
import 'package:pocox/src/rust/api/bridge/session_access.dart' as frb;
import 'package:pocox/src/rust/api/bridge/session_config.dart' as frb;
import 'package:pocox/src/rust/api/bridge/side_chat.dart' as frb;
import 'package:pocox/src/rust/api/bridge/threads.dart' as frb;
import 'package:pocox/src/rust/api/bridge/updates.dart' as frb;
import 'package:pocox/src/updates/update_api.dart';

part 'bridge/rust_hosting.dart';
part 'bridge/rust_threads.dart';
part 'bridge/rust_host_sessions.dart';
part 'bridge/rust_management.dart';
part 'bridge/rust_tools.dart';
part 'bridge/rust_grok.dart';
part 'bridge/rust_harnesses.dart';
part 'bridge/rust_updates.dart';
part 'bridge/rust_composer.dart';
part 'bridge/rust_events.dart';
part 'bridge/rust_pairing.dart';

/// Real [BridgeApi] backed by generated Rust bindings.
class RustBridgeApi
    with
        _RustHosting,
        _RustThreads,
        _RustHostSessions,
        _RustManagement,
        _RustTools,
        _RustGrok,
        _RustHarnesses,
        _RustUpdates,
        _RustPairing
    implements BridgeApi {
  /// Creates the real bridge.
  const RustBridgeApi();

  @override
  ComposerControl composerCreate() => _NativeComposerControl();

  @override
  void attachmentReleaseFile(Object file) {
    final handle = file as frb.PreparedFile;
    if (!handle.isDisposed) handle.dispose();
  }

  @override
  Future<Object> attachmentReadFile(String path) =>
      frb.attachmentReadFile(path: path);

  @override
  Future<String> metaUploadPreparedFile(
    String serviceKey,
    String fileName,
    Object file,
    String expectedContext,
  ) => frb.metaUploadPreparedFile(
    serviceKey: serviceKey,
    fileName: fileName,
    file: file as frb.PreparedFile,
    expectedContext: expectedContext,
  );

  @override
  Future<NetworkProxySetting> networkProxySetting() async {
    final value = await frb.networkProxySetting();
    return NetworkProxySetting(
      mode: switch (value.mode) {
        'direct' => ProxyMode.direct,
        'custom' => ProxyMode.custom,
        _ => ProxyMode.system,
      },
      custom: value.custom,
      system: value.system,
      systemSource: value.systemSource,
    );
  }

  @override
  Future<RelayPreferences> relayPreferences() async {
    final value = await frb.relayPreferences();
    return RelayPreferences(
      path: switch (value.path) {
        frb.ConnectionPathDto.relayOnly => ConnectionPath.relayOnly,
        frb.ConnectionPathDto.auto => ConnectionPath.auto,
      },
      allowDirect: value.allowDirect,
      relayTransport: _relayTransport(value.relayTransport),
      portMapping: switch (value.portMapping) {
        frb.PortMappingDto.off => PortMappingPreference.off,
        frb.PortMappingDto.auto => PortMappingPreference.auto,
        frb.PortMappingDto.always => PortMappingPreference.always,
      },
    );
  }

  static RelayTransport _relayTransport(frb.RelayTransportDto transport) =>
      switch (transport) {
        frb.RelayTransportDto.tcp => RelayTransport.tcp,
        frb.RelayTransportDto.quic => RelayTransport.quic,
      };

  @override
  Future<void> relaySetPreferences(RelayPreferences value) =>
      frb.relaySetPreferences(
        preferences: frb.RelayPreferencesDto(
          path: switch (value.path) {
            ConnectionPath.relayOnly => frb.ConnectionPathDto.relayOnly,
            ConnectionPath.auto => frb.ConnectionPathDto.auto,
          },
          allowDirect: value.allowDirect,
          relayTransport: switch (value.relayTransport) {
            RelayTransport.tcp => frb.RelayTransportDto.tcp,
            RelayTransport.quic => frb.RelayTransportDto.quic,
          },
          portMapping: switch (value.portMapping) {
            PortMappingPreference.off => frb.PortMappingDto.off,
            PortMappingPreference.auto => frb.PortMappingDto.auto,
            PortMappingPreference.always => frb.PortMappingDto.always,
          },
        ),
      );

  @override
  Future<int?> relayQuicPort() => frb.relayQuicPort();

  @override
  Stream<int> tunnelChanges() => frb.tunnelChanges();

  static SubInfo _subscription(frb.SubStatusDto s) => SubInfo(
    key: s.key,
    localAddr: s.localAddr,
    alive: s.alive,
    path: switch (s.path) {
      frb.TunnelPathDto.local => TunnelPath.local,
      frb.TunnelPathDto.relayOnly => TunnelPath.relayOnly,
      frb.TunnelPathDto.idle => TunnelPath.idle,
      frb.TunnelPathDto.direct => TunnelPath.direct,
      frb.TunnelPathDto.relay => TunnelPath.relay,
      frb.TunnelPathDto.mixed => TunnelPath.mixed,
    },
    activeDirect: s.activeDirect,
    activeRelay: s.activeRelay,
    directSessions: s.directSessions,
    relaySessions: s.relaySessions,
    fallbacks: s.fallbacks,
    lastFallback: s.lastFallback,
    retrying: s.retrying,
    consecutiveFailures: s.consecutiveFailures,
    lastFailure: _failure(s.lastFailure),
    setupLatencyMs: s.setupLatencyMs,
    ready: s.ready,
    relayTransport: switch (s.relayTransport) {
      null => null,
      final transport => _relayTransport(transport),
    },
    relayPhase: switch (s.relayPhase) {
      frb.RelayPhaseDto.starting => RelayPhase.starting,
      frb.RelayPhaseDto.queued => RelayPhase.queued,
      frb.RelayPhaseDto.resolving => RelayPhase.resolving,
      frb.RelayPhaseDto.connecting => RelayPhase.connecting,
      frb.RelayPhaseDto.handshake => RelayPhase.handshake,
      frb.RelayPhaseDto.ready => RelayPhase.ready,
      frb.RelayPhaseDto.backoff => RelayPhase.backoff,
      frb.RelayPhaseDto.stopped => RelayPhase.stopped,
    },
    nextRetryMs: s.nextRetryMs,
    attempt: switch (s.attemptStage) {
      null => null,
      final stage => DirectAttempt(
        stage: _stage(stage),
        elapsedMs: s.attemptMs ?? 0,
        inFlight: s.attemptsInFlight,
      ),
    },
    portMapping: switch (s.portMapping) {
      null => null,
      final mapping => PortMappingStatus(
        state: switch (mapping.state) {
          frb.PortMappingStateDto.standby => PortMappingState.standby,
          frb.PortMappingStateDto.asking => PortMappingState.asking,
          frb.PortMappingStateDto.active => PortMappingState.active,
          frb.PortMappingStateDto.failed => PortMappingState.failed,
          frb.PortMappingStateDto.stopped => PortMappingState.stopped,
        },
        stage: mapping.stage,
        protocol: mapping.protocol,
        externalAddr: mapping.externalAddr,
        error: mapping.error,
      ),
    },
    events: [
      for (final e in s.events)
        LinkEvent(
          seq: e.seq,
          ageMs: e.ageMs,
          repeats: e.repeats,
          kind: switch (e.kind) {
            frb.LinkEventKindDto.relayReady => LinkEventKind.relayReady,
            frb.LinkEventKindDto.relayFailed => LinkEventKind.relayFailed,
            frb.LinkEventKindDto.networkChanged => LinkEventKind.networkChanged,
            frb.LinkEventKindDto.directEstablished =>
              LinkEventKind.directEstablished,
            frb.LinkEventKindDto.directFallback => LinkEventKind.directFallback,
            frb.LinkEventKindDto.stopped => LinkEventKind.stopped,
          },
          failure: _failure(e.failure),
          stage: switch (e.stage) {
            null => null,
            final stage => _stage(stage),
          },
          ms: e.ms,
        ),
    ],
  );

  static TunnelFailure? _failure(frb.TunnelFailureDto? failure) =>
      switch (failure) {
        null => null,
        frb.TunnelFailureDto.dns => TunnelFailure.dns,
        frb.TunnelFailureDto.transport => TunnelFailure.transport,
        frb.TunnelFailureDto.timeout => TunnelFailure.timeout,
        frb.TunnelFailureDto.serviceUnavailable =>
          TunnelFailure.serviceUnavailable,
        frb.TunnelFailureDto.rejected => TunnelFailure.rejected,
        frb.TunnelFailureDto.networkChanged => TunnelFailure.networkChanged,
      };

  static DirectStage _stage(frb.DirectStageDto stage) => switch (stage) {
    frb.DirectStageDto.negotiating => DirectStage.negotiating,
    frb.DirectStageDto.discovering => DirectStage.discovering,
    frb.DirectStageDto.punching => DirectStage.punching,
    frb.DirectStageDto.committing => DirectStage.committing,
  };

  @override
  Future<void> networkSetProxySetting(ProxyMode mode, String custom) =>
      frb.networkSetProxySetting(mode: mode.name, custom: custom);

  @override
  Future<ConfigInfo> getConfig() async {
    final c = await frb.getConfig();
    return ConfigInfo(
      relay: c.relay,
      hasKey: c.hasKey,
      locale: c.locale,
      mode: c.mode,
      accountLogin: c.accountLogin,
      accountId: c.accountId,
      hasAccountToken: c.hasAccountToken,
      accountProvider: c.accountProvider,
    );
  }

  @override
  Future<DeviceCode> accountLoginStart({String? backend}) async {
    final d = await frb.accountLoginStart(backend: backend);
    return DeviceCode(
      userCode: d.userCode,
      verificationUri: d.verificationUri,
      pollHandle: d.pollHandle,
      intervalSecs: d.intervalSecs.toInt(),
      expiresInSecs: d.expiresInSecs.toInt(),
      backend: d.backend,
    );
  }

  @override
  Future<AccountPoll> accountLoginPoll(
    String pollHandle,
    String backend,
  ) async {
    final p = await frb.accountLoginPoll(
      pollHandle: pollHandle,
      backend: backend,
    );
    return AccountPoll(
      status: p.status,
      login: p.login,
      accountId: p.accountId,
    );
  }

  @override
  Future<WebLoginStart> accountWebLoginStart({
    required String redirectUri,
    String? backend,
  }) async {
    final s = await frb.accountWebLoginStart(
      redirectUri: redirectUri,
      backend: backend,
    );
    return WebLoginStart(
      authorizeUrl: s.authorizeUrl,
      state: s.state,
      codeVerifier: s.codeVerifier,
      backend: s.backend,
    );
  }

  @override
  Future<AccountUser> accountWebLoginExchange({
    required String exchangeCode,
    required String codeVerifier,
    required String backend,
  }) async {
    final u = await frb.accountWebLoginExchange(
      exchangeCode: exchangeCode,
      codeVerifier: codeVerifier,
      backend: backend,
    );
    return AccountUser(login: u.login, accountId: u.accountId);
  }

  @override
  Future<void> accountLogout() => frb.accountLogout();

  @override
  Future<void> accountDeregisterService({
    required String device,
    required String kind,
    required String name,
  }) => frb.accountDeregisterService(device: device, kind: kind, name: name);

  @override
  Future<void> setRelay(String relay) => frb.setRelay(relay: relay);

  @override
  Future<void> setKey(String key) => frb.setKey(key: key);

  @override
  Future<String> importConfig(String text) => frb.importConfig(text: text);

  @override
  Future<String> exportConfig() => frb.exportConfig();

  @override
  List<ServiceEntry> localServices() => frb
      .localServices()
      .map(
        (s) => ServiceEntry(
          device: s.device,
          kind: s.kind,
          name: s.name,
          key: s.key,
        ),
      )
      .toList();

  @override
  Future<List<ServiceEntry>> discoverServices() async {
    final list = await frb.discoverServices();
    return list
        .map(
          (s) => ServiceEntry(
            device: s.device,
            kind: s.kind,
            name: s.name,
            key: s.key,
          ),
        )
        .toList();
  }

  @override
  Future<SubInfo> apiSubscribe(String serviceKey, int localPort) async {
    final s = await frb.apiSubscribe(
      serviceKey: serviceKey,
      localPort: localPort,
    );
    return _subscription(s);
  }

  @override
  Future<void> apiUnsubscribe(String serviceKey) =>
      frb.apiUnsubscribe(serviceKey: serviceKey);

  @override
  Future<List<SubInfo>> subscriptions() async {
    final list = await frb.subscriptions();
    return list.map(_subscription).toList();
  }

  @override
  Future<void> setLocale(String locale) => frb.setLocale(locale: locale);

  // --- external Codex bootstrap: provider setup, ChatGPT login, system prompt ---

  @override
  Future<CodexSetupStatus> codexSetupStatus() async {
    final s = await frb.codexSetupStatus();
    return CodexSetupStatus(
      codexHome: s.codexHome,
      hasConfig: s.hasConfig,
      hasAuth: s.hasAuth,
      hasCustomProvider: s.hasCustomProvider,
      authMode: s.authMode,
      needsSetup: s.needsSetup,
      promptVariant: s.promptVariant,
      selectedProvider: s.selectedProvider,
      configError: s.configError,
      effectiveSource: s.effectiveSource,
    );
  }

  @override
  Future<void> codexSetupProvider({
    required String baseUrl,
    required String apiKey,
    String? model,
  }) => frb.codexSetupProvider(baseUrl: baseUrl, apiKey: apiKey, model: model);

  @override
  Future<String> codexPromptVariant() => frb.codexPromptVariant();

  @override
  Future<void> codexSetPromptVariant(String variant) =>
      frb.codexSetPromptVariant(variant: variant);

  @override
  Future<ConnectionWindowPreferences> connectionWindowPreferences() async {
    final value = await frb.appConnectionWindow();
    return ConnectionWindowPreferences(
      capacity: value.capacity,
      eviction: value.eviction == 'fifo'
          ? ConnectionEviction.fifo
          : ConnectionEviction.lru,
    );
  }

  @override
  Future<void> setConnectionWindowPreferences(
    ConnectionWindowPreferences value,
  ) => frb.appSetConnectionWindow(
    value: frb.ConnectionWindowDto(
      capacity: value.capacity,
      eviction: value.eviction.name,
    ),
  );

  @override
  Future<void> appReconnect(String serviceKey, int localPort) =>
      frb.appReconnect(serviceKey: serviceKey, localPort: localPort);

  // --- App-server remote control ---

  @override
  Future<void> appConnect(String serviceKey, int localPort) {
    // The port crosses the bridge as a u16; reject anything that can't fit so a
    // bad value fails here rather than as an opaque FRB codec error. `0` is the
    // documented sentinel for "let the bridge pick a free port" (see
    // [appLocalPort]), so it's allowed.
    if (localPort < 0 || localPort > 65535) {
      throw RangeError.range(localPort, 0, 65535, 'localPort');
    }
    return frb.appConnect(serviceKey: serviceKey, localPort: localPort);
  }

  @override
  bool appIsConnected(String serviceKey) =>
      frb.appIsConnected(serviceKey: serviceKey);

  @override
  ConnectStage? appConnectStage(String serviceKey) =>
      switch (frb.appConnectStage(serviceKey: serviceKey)) {
        null => null,
        frb.ConnectStageDto.tunnel => ConnectStage.tunnel,
        frb.ConnectStageDto.session => ConnectStage.session,
        frb.ConnectStageDto.handshake => ConnectStage.handshake,
      };

  @override
  Future<void> appDisconnect(String serviceKey) =>
      frb.appDisconnect(serviceKey: serviceKey);

  @override
  Future<bool> appProbe(String serviceKey) =>
      frb.appProbe(serviceKey: serviceKey);

  @override
  Future<String?> appProbeReason(String serviceKey) =>
      frb.appProbeReason(serviceKey: serviceKey);

  @override
  Future<bool> apiProbe(String serviceKey) =>
      frb.apiProbe(serviceKey: serviceKey);

  @override
  Future<bool> appProbeLocal(String localAddr) =>
      frb.appProbeLocal(localAddr: localAddr);

  @override
  Future<bool> apiProbeLocal(String localAddr) =>
      frb.apiProbeLocal(localAddr: localAddr);

  @override
  Stream<AppEvent> appEvents(
    String serviceKey, {
    String? threadId,
    EventTopic topic = EventTopic.all,
  }) => _NativeEventFeed(serviceKey, threadId, topic).events;

  @override
  AppEventFeed appEventFeed(String serviceKey, {String? threadId}) =>
      _NativeEventFeed(serviceKey, threadId, EventTopic.all);

  @override
  Stream<void> logChanges() => frb.logChanges().map((_) {});

  @override
  Future<LogView> logQuery({String? level, String keyword = ''}) async {
    final view = await frb.logQuery(level: level, keyword: keyword);
    return LogView(
      lines: view.lines
          .map(
            (l) => LogLine(
              level: l.level,
              target: l.target,
              message: l.message,
              timestampMs: l.timestampMs,
            ),
          )
          .toList(growable: false),
      total: view.total,
      diskLost: view.diskLost.toInt(),
    );
  }

  @override
  void logRecord(String target, String message, {String level = 'INFO'}) =>
      frb.logRecord(level: level, target: target, message: message);

  @override
  void logClear() => frb.logClear();

  @override
  Stream<RetryProgress> metaRetryEvents() => frb.metaRetryEvents().map(
    (p) => RetryProgress(attempt: p.attempt, maxAttempts: p.maxAttempts),
  );
}
