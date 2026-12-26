import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/channel_subscription_view_model.dart';
import 'package:moqran/views/channel_detail_screen.dart';
import 'package:moqran/views/library_screen.dart';

import '../support/fakes.dart';

class _ControlledRepository extends FakeChannelRepository {
  bool failRead = false;
  bool failSubscribe = false;
  bool failUnsubscribe = false;
  int subscribeCalls = 0;
  int unsubscribeCalls = 0;
  Completer<List<ChannelModel>>? readGate;
  Completer<void>? subscribeGate;

  @override
  Future<List<ChannelModel>> getSubscribedChannels() async {
    if (readGate != null) return readGate!.future;
    if (failRead) throw StateError('read failed');
    return super.getSubscribedChannels();
  }

  @override
  Future<void> subscribeToChannel(ChannelModel channel) async {
    subscribeCalls++;
    if (subscribeGate != null) await subscribeGate!.future;
    if (failSubscribe) throw StateError('subscribe failed');
    await super.subscribeToChannel(channel);
  }

  @override
  Future<void> unsubscribeFromChannel(String collectionId) async {
    unsubscribeCalls++;
    if (failUnsubscribe) throw StateError('unsubscribe failed');
    await super.unsubscribeFromChannel(collectionId);
  }
}

class _LibraryHarness {
  _LibraryHarness({
    required this.container,
    required this.repository,
    required this.navigatorKey,
  });

  final ProviderContainer container;
  final _ControlledRepository repository;
  final GlobalKey<NavigatorState> navigatorKey;
}

Future<_LibraryHarness> _pumpLibraryWithDetailRoute(
  WidgetTester tester,
  _ControlledRepository repository,
) async {
  final container = ProviderContainer(
    overrides: [
      channelRepositoryProvider.overrideWithValue(repository),
      hiveServiceProvider.overrideWithValue(FakeHiveService()),
    ],
  );
  addTearDown(container.dispose);
  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: navigatorKey,
        home: const LibraryScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('القنوات'));
  await tester.pumpAndSettle();
  return _LibraryHarness(
    container: container,
    repository: repository,
    navigatorKey: navigatorKey,
  );
}

Future<ProviderContainer> _pumpChannelDetail(
  WidgetTester tester, {
  required _ControlledRepository repository,
  required ChannelModel channel,
  bool settle = true,
}) async {
  final container = ProviderContainer(
    overrides: [
      channelRepositoryProvider.overrideWithValue(repository),
      hiveServiceProvider.overrideWithValue(FakeHiveService()),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: ChannelDetailScreen(channel: channel)),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return container;
}

void main() {
  testWidgets(
    'mounted Library refreshes when ChannelDetail subscribes and unsubscribes',
    (tester) async {
      final repository = _ControlledRepository();
      final harness = await _pumpLibraryWithDetailRoute(tester, repository);
      final channel = sampleChannel('channel-1', name: 'Library Show');
      expect(find.text('لا توجد قنوات متابعة هنا'), findsOneWidget);

      harness.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => ChannelDetailScreen(channel: channel),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('متابعة القناة'), findsOneWidget);

      await tester.tap(find.text('متابعة القناة'));
      await tester.pumpAndSettle();
      expect(find.text('إلغاء المتابعة'), findsOneWidget);
      expect(repository.subscribedChannelData['channel-1'], same(channel));
      expect(
        harness.container.read(subscribedChannelsProvider).asData?.value.single,
        same(channel),
      );

      harness.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Library Show'), findsOneWidget);
      expect(find.text('لا توجد قنوات متابعة هنا'), findsNothing);

      await tester.tap(find.text('Library Show'));
      await tester.pumpAndSettle();
      expect(find.text('إلغاء المتابعة'), findsOneWidget);

      await tester.tap(find.text('إلغاء المتابعة'));
      await tester.pumpAndSettle();
      expect(find.text('متابعة القناة'), findsOneWidget);
      expect(repository.subscribedChannelData, isEmpty);

      harness.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Library Show'), findsNothing);
      expect(find.text('لا توجد قنوات متابعة هنا'), findsOneWidget);
    },
  );

  testWidgets('ChannelDetail reflects legacy-only subscription membership', (
    tester,
  ) async {
    final repository = _ControlledRepository()
      ..subscribedIds.add('legacy-channel');
    final channel = sampleChannel('legacy-channel', name: 'Legacy Show');
    final container = await _pumpChannelDetail(
      tester,
      repository: repository,
      channel: channel,
    );

    expect(find.text('إلغاء المتابعة'), findsOneWidget);
    expect(repository.subscribedChannelData, isEmpty);
    expect(container.read(subscribedChannelsProvider).asData?.value, isEmpty);

    await tester.tap(find.text('إلغاء المتابعة'));
    await tester.pumpAndSettle();
    expect(find.text('متابعة القناة'), findsOneWidget);
    expect(repository.subscribedIds, isEmpty);
    expect(repository.subscribedChannelData, isEmpty);
  });

  testWidgets('pending subscription disables repeated taps then succeeds', (
    tester,
  ) async {
    final repository = _ControlledRepository();
    final gate = Completer<void>();
    repository.subscribeGate = gate;
    final channel = sampleChannel('channel-1');
    await _pumpChannelDetail(tester, repository: repository, channel: channel);

    await tester.tap(find.text('متابعة القناة'));
    await tester.pump();
    await tester.pump();

    expect(find.text('جارٍ تحديث حالة المتابعة...'), findsOneWidget);
    final pendingButton = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'جارٍ تحديث حالة المتابعة...'),
    );
    expect(pendingButton.onPressed, isNull);
    expect(repository.subscribeCalls, 1);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('إلغاء المتابعة'), findsOneWidget);
    expect(repository.subscribeCalls, 1);
    expect(repository.subscribedChannelData['channel-1'], same(channel));
  });

  testWidgets('failed subscription preserves state and shows retryable error', (
    tester,
  ) async {
    final repository = _ControlledRepository()..failSubscribe = true;
    final channel = sampleChannel('channel-1');
    final container = await _pumpChannelDetail(
      tester,
      repository: repository,
      channel: channel,
    );

    await tester.tap(find.text('متابعة القناة'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(
      find.text('تعذر تحديث حالة المتابعة. حاول مرة أخرى.'),
      findsOneWidget,
    );
    expect(find.text('متابعة القناة'), findsOneWidget);
    expect(repository.subscribedChannelData, isEmpty);
    expect(
      container.read(channelSubscriptionProvider).asData?.value.pendingIds,
      isEmpty,
    );

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    repository.failSubscribe = false;
    await tester.tap(find.text('متابعة القناة'));
    await tester.pumpAndSettle();
    expect(find.text('إلغاء المتابعة'), findsOneWidget);
    expect(repository.subscribedChannelData, contains('channel-1'));
  });

  testWidgets('invalid channel ID disables the subscription action', (
    tester,
  ) async {
    final repository = _ControlledRepository();
    final channel = sampleChannel('   ', name: 'Invalid Channel');
    await _pumpChannelDetail(tester, repository: repository, channel: channel);

    expect(find.text('معرّف القناة غير متوفر'), findsOneWidget);
    final button = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'معرّف القناة غير متوفر'),
    );
    expect(button.onPressed, isNull);
    expect(repository.subscribeCalls, 0);
    expect(repository.unsubscribeCalls, 0);
  });

  testWidgets(
    'ChannelDetail shows initial loading and initial load error states',
    (tester) async {
      final repository = _ControlledRepository();
      final gate = Completer<List<ChannelModel>>();
      repository.readGate = gate;
      final channel = sampleChannel('channel-1');
      await _pumpChannelDetail(
        tester,
        repository: repository,
        channel: channel,
        settle: false,
      );

      expect(find.text('جارٍ تحميل حالة المتابعة...'), findsOneWidget);
      final loadingButton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'جارٍ تحميل حالة المتابعة...'),
      );
      expect(loadingButton.onPressed, isNull);
      gate.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('متابعة القناة'), findsOneWidget);

      final failingRepository = _ControlledRepository()..failRead = true;
      final failingContainer = ProviderContainer(
        overrides: [
          channelRepositoryProvider.overrideWithValue(failingRepository),
          hiveServiceProvider.overrideWithValue(FakeHiveService()),
        ],
      );
      addTearDown(failingContainer.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: failingContainer,
          child: MaterialApp(home: ChannelDetailScreen(channel: channel)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('تعذر تحميل حالة المتابعة'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);

      failingRepository.failRead = false;
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pumpAndSettle();
      expect(find.text('متابعة القناة'), findsOneWidget);
      expect(
        failingContainer.read(subscribedChannelsProvider).asData?.value,
        isEmpty,
      );
    },
  );
}
