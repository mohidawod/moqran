import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moqran/providers/download_provider.dart';
import 'package:moqran/providers/app_providers.dart';

class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // مراقبة قائمة الحلقات المحملة من المزود الموحد
    final downloadedEpisodes = ref.watch(downloadNotifierProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('الحلقات المحملة'),
        centerTitle: true,
      ),
      body: downloadedEpisodes.isEmpty
          ? const Center(
              child: Text(
                'لا توجد حلقات محملة حتى الآن',
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
            )
          : ListView.builder(
              itemCount: downloadedEpisodes.length,
              padding: const EdgeInsets.all(8.0),
              itemBuilder: (context, index) {
                final podcast = downloadedEpisodes[index];
                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 8.0),
                  child: ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6.0),
                      child: podcast.artworkUrl100.isNotEmpty
                          ? Image.network(
                              podcast.artworkUrl100,
                              width: 50,
                              height: 50,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) =>
                                  const Icon(Icons.podcasts, size: 50),
                            )
                          : const Icon(Icons.podcasts, size: 50),
                    ),
                    title: Text(
                      podcast.trackName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      podcast.artistName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () async {
                        // حذف التحميل من الجهاز وقاعدة البيانات عبر المزود
                        await ref
                            .read(downloadNotifierProvider.notifier)
                            .removeDownload(podcast.trackId);
                        
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('تم حذف الحلقة من التحميلات')),
                          );
                        }
                      },
                    ),
                    onTap: () {
                      // تشغيل الحلقة المحملة مباشرة من مسارها المحلي
                      final targetPath = podcast.localFilePath ?? podcast.previewUrl;
                      ref.read(audioPlayerServiceProvider).playAudio(
                        targetPath,
                        title: podcast.trackName,
                        album: podcast.artistName,
                        trackId: podcast.trackId,
                        podcast: podcast,
                      );
                      
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('جاري تشغيل: ${podcast.trackName}')),
                      );
                    },
                  ),
                );
              },
            ),
    );
  }
}
