import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/core/services/notification_service.dart';
import 'package:moqran/main.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/views/main_navigation_screen.dart';

class _DelayedHiveService extends HiveService {
  final Completer<void> initialization = Completer<void>();
  final Completer<void> channelInitialization = Completer<void>();
  bool initializationStarted = false;
  bool channelInitializationStarted = false;

  @override
  Future<void> initialize() {
    initializationStarted = true;
    return initialization.future;
  }

  @override
  Future<void> initChannelModel() {
    channelInitializationStarted = true;
    return channelInitialization.future;
  }
}

class _RecordingNotificationService extends NotificationService {
  final Completer<void> initializationGate = Completer<void>();
  int initCalls = 0;

  @override
  Future<void> initNotification() {
    initCalls++;
    return initializationGate.future;
  }
}

void main() {
  testWidgets(
    'SplashScreen reuses captured services after disposal and does not navigate',
    (tester) async {
      final hive = _DelayedHiveService();
      final notifications = _RecordingNotificationService();
      final navigatorKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hiveServiceProvider.overrideWithValue(hive),
            notificationServiceProvider.overrideWithValue(notifications),
          ],
          child: MaterialApp(
            navigatorKey: navigatorKey,
            home: const Scaffold(body: Text('root')),
          ),
        ),
      );

      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const SplashScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      for (var i = 0; i < 20 && !hive.initializationStarted; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(hive.initializationStarted, isTrue);
      expect(notifications.initCalls, 0);

      navigatorKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SplashScreen), findsNothing);

      hive.initialization.complete();
      await tester.pump();
      await tester.pump();
      expect(hive.channelInitializationStarted, isTrue);

      hive.channelInitialization.complete();
      await tester.pump();
      await tester.pump();

      expect(notifications.initCalls, 1);
      expect(tester.takeException(), isNull);

      notifications.initializationGate.complete();
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(MainNavigationScreen), findsNothing);
      expect(find.text('root'), findsOneWidget);
    },
  );
}
