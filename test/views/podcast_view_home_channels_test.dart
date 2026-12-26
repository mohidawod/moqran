import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/views/channel_detail_screen.dart';
import 'package:moqran/views/podcast_view.dart';

import '../support/fakes.dart';

ChannelModel _homeChannel({
  required String id,
  required String name,
  String publisher = 'Same Publisher',
}) {
  return ChannelModel(
    collectionId: id,
    collectionName: name,
    artistName: publisher,
    artworkUrl100: '',
  );
}

Future<FakeChannelRepository> _pumpHomeChannels(
  WidgetTester tester,
  List<ChannelModel> channels,
) async {
  final podcastRepository = FakePodcastRepository();
  final channelRepository = FakeChannelRepository()..topChannels = channels;
  final network = FakeNetworkService();
  addTearDown(network.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        podcastRepositoryProvider.overrideWithValue(podcastRepository),
        channelRepositoryProvider.overrideWithValue(channelRepository),
        networkServiceProvider.overrideWithValue(network),
      ],
      child: const MaterialApp(home: PodcastView()),
    ),
  );
  await tester.pumpAndSettle();
  return channelRepository;
}

void main() {
  testWidgets(
    'home channel cards show collectionName and open channel details',
    (tester) async {
      final channelRepository = await _pumpHomeChannels(tester, [
        _homeChannel(id: 'channel-one', name: 'Show One'),
        _homeChannel(id: 'channel-two', name: 'Show Two'),
      ]);

      expect(channelRepository.getTopChannelsCalls, 1);
      expect(find.text('Show One'), findsOneWidget);
      expect(find.text('Show Two'), findsOneWidget);
      expect(find.text('Same Publisher'), findsNothing);

      await tester.tap(find.text('Show One'));
      await tester.pumpAndSettle();

      final detail = tester.widget<ChannelDetailScreen>(
        find.byType(ChannelDetailScreen),
      );
      expect(detail.channel.collectionId, 'channel-one');
      expect(detail.channel.collectionName, 'Show One');
    },
  );

  testWidgets(
    'see-all channels deduplicates by collectionId and opens details',
    (tester) async {
      await _pumpHomeChannels(tester, [
        _homeChannel(id: 'channel-one', name: 'Show One'),
        _homeChannel(id: 'channel-two', name: 'Show Two'),
        _homeChannel(id: 'channel-one', name: 'Show One Duplicate'),
      ]);

      await tester.tap(find.text('عرض الكل'));
      await tester.pumpAndSettle();

      expect(find.text('Show One Duplicate'), findsOneWidget);
      expect(find.text('Show Two'), findsOneWidget);
      expect(find.text('Show One'), findsNothing);

      await tester.tap(find.text('Show Two'));
      await tester.pumpAndSettle();

      final detail = tester.widget<ChannelDetailScreen>(
        find.byType(ChannelDetailScreen),
      );
      expect(detail.channel.collectionId, 'channel-two');
      expect(detail.channel.collectionName, 'Show Two');
    },
  );
}
