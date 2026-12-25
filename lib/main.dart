import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/views/main_navigation_screen.dart';
import 'package:moqran/core/theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  
  runApp(
    const ProviderScope(
      child: MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Moqran',
      themeMode: ThemeMode.dark,
      darkTheme: AppTheme.mainTheme,
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child!,
        );
      },
      home: const SplashScreen(),
    );
  }
}

/// شاشة التحميل والتأهيل الأولية للتطبيق
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    final hiveService = ref.read(hiveServiceProvider);
    final notificationService = ref.read(notificationServiceProvider);

    // ✅ تهيئة HiveService
    try {
      await hiveService.initialize();
      debugPrint("✅ تمت تهيئة قاعدة بيانات Hive بنجاح.");
    } catch (e) {
      debugPrint("❌ خطأ أثناء تهيئة Hive: $e");
    }

    // ✅ تسجيل Adapter لـ ChannelModel
    try {
      await hiveService.initChannelModel();
      debugPrint("✅ تمت تهيئة صندوق القنوات بنجاح.");
    } catch (e) {
      debugPrint("❌ خطأ أثناء تهيئة صندوق القنوات: $e");
    }

    // ✅ تهيئة الإشعارات
    try {
      await notificationService.initNotification();
      debugPrint("✅ تمت تهيئة خدمة الإشعارات بنجاح.");
    } catch (e) {
      debugPrint("❌ فشلت تهيئة خدمة الإشعارات: $e");
    }

    // ✅ تهيئة الخلفية الصوتية
    try {
      await JustAudioBackground.init(
        androidNotificationChannelId: 'com.dawood.moqran.channel.audio',
        androidNotificationChannelName: 'Audio Playback',
        androidNotificationOngoing: true,
        androidNotificationIcon: 'mipmap/ic_launcher',
      );
      debugPrint("✅ تمت تهيئة الخلفية الصوتية بنجاح.");
    } catch (e) {
      debugPrint("❌ خطأ أثناء تهيئة الخلفية الصوتية: $e");
    }

    // بعد الانتهاء من كافة عمليات التهيئة، الانتقال للشاشة الرئيسية
    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => const MainNavigationScreen(),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.mainTheme.scaffoldBackgroundColor,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // أيقونة أو شعار التطبيق
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.podcasts,
                size: 80,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Moqran',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 40),
            // مؤشر التحميل المرئي
            const CircularProgressIndicator(
              color: Colors.white,
            ),
          ],
        ),
      ),
    );
  }
}
