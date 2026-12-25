import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moqran/views/library_screen.dart';
import 'package:moqran/views/search_screen.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/views/podcast_view.dart' as podcast_view;

class MainNavigationScreen extends ConsumerStatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  ConsumerState<MainNavigationScreen> createState() =>
      _MainNavigationScreenState();
}

class _MainNavigationScreenState extends ConsumerState<MainNavigationScreen> {
  int _currentIndex = 0;
  bool _isInitialized = false;
  String? _errorMessage;

  final List<Widget> _screens = [
    podcast_view.PodcastView(),
    const LibraryScreen(),
    const SearchScreen(initialQuery: ''),
  ];

  @override
  void initState() {
    super.initState();
    _initializeChannelDataSource();
  }

  Future<void> _initializeChannelDataSource() async {
    try {
      final channelLocalDataSource = ref.read(channelLocalDataSourceProvider);
      await channelLocalDataSource.init();
      if (mounted) {
        setState(() {
          _isInitialized = true;
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isInitialized = true;
          _errorMessage = 'حدث خطأ أثناء تحميل بيانات التطبيق. يجدر التحقق من التخزين.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized) {
      return Scaffold(
        body: const Center(
          child: CircularProgressIndicator.adaptive(),
        ),
      );
    }

    if (_errorMessage != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error_outline_rounded, size: 56, color: Colors.redAccent),
                const SizedBox(height: 16),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () {
                    setState(() {
                      _isInitialized = false;
                      _errorMessage = null;
                    });
                    _initializeChannelDataSource();
                  },
                  child: const Text('إعادة المحاولة'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final theme = Theme.of(context);

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _screens,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        elevation: 0,
        height: 65,
        backgroundColor: theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        indicatorColor: theme.primaryColor.withValues(alpha: 0.1),
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        destinations: const [
          NavigationDestination(
            icon: Tooltip(
              message: 'الرئيسية',
              child: Icon(Icons.radio_rounded),
            ),
            selectedIcon: Tooltip(
              message: 'الرئيسية',
              child: Icon(Icons.radio_rounded, weight: 700),
            ),
            label: 'الرئيسية',
          ),
          NavigationDestination(
            icon: Tooltip(
              message: 'المكتبة',
              child: Icon(Icons.library_books_rounded),
            ),
            selectedIcon: Tooltip(
              message: 'المكتبة',
              child: Icon(Icons.library_books_rounded, weight: 700),
            ),
            label: 'المكتبة',
          ),
          NavigationDestination(
            icon: Tooltip(
              message: 'البحث',
              child: Icon(Icons.search_rounded),
            ),
            selectedIcon: Tooltip(
              message: 'البحث',
              child: Icon(Icons.search_rounded, weight: 700),
            ),
            label: 'البحث',
          ),
        ],
      ),
    );
  }
}
