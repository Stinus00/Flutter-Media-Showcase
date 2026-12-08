import 'package:flutter/widgets.dart';
import 'package:flutter_video_test/cache_download/media_cacher_stub.dart'
    if (dart.library.js_interop) 'package:flutter_video_test/cache_download/media_cacher.dart';

class MediaCacheDeletion {
  MediaCacheDeletion({MediaCacher? mediaCacher})
    : _mediaCacher = mediaCacher ?? MediaCacher();

  final MediaCacher _mediaCacher;

  Future<void> deleteMediaNotInApi({
    required Set<String> imageIds,
    required Set<String> videoIds,
    required Set<String> frameIds,
  }) async {
    await _deleteStoreEntries('images', imageIds);
    await _deleteStoreEntries('videos', videoIds);
    await _deleteStoreEntries('frames', frameIds);
  }

  // Compare stored data to given API Ids
  // Deleted any stored ids that isn't in API Ids
  Future<void> _deleteStoreEntries(String store, Set<String> apiIds) async {
    final cachedIds = await _mediaCacher.getMediaKeysWeb(store);
    for (final id in cachedIds.difference(apiIds)) {
      debugPrint('Deleting $id');
      await _mediaCacher.deleteMediaWeb(store, id);
      _mediaCacher.forgetBlobUrlWeb(store, id);
    }
  }

  // Delete all media in DB
  Future<void> fullyDeleteMedia() async {
    await _fullyDeleteMediaInIndexedDB();
  }

  Future<void> _fullyDeleteMediaInIndexedDB() async {
    await _deleteStoreEntries('images', const {});
    await _deleteStoreEntries('videos', const {});
    await _deleteStoreEntries('frames', const {});
  }
}
