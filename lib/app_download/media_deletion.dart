import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_video_test/app_download/media_downloader.dart';

class MediaDeletion {
  MediaDeletion({MediaDownloader? mediaDownloader})
    : _mediaDownloader = mediaDownloader ?? MediaDownloader();

  final MediaDownloader _mediaDownloader;

  Future<void> deleteMediaNotInApi({
    required Set<String> imageIds,
    required Set<String> videoIds,
    required Set<String> frameIds,
  }) async {
    final directory = await _mediaDownloader.downloadDirectory;

    await _deleteFilesNotInApi(Directory('${directory.path}/images'), imageIds);
    await _deleteFilesNotInApi(Directory('${directory.path}/videos'), videoIds);
    await _deleteFilesNotInApi(Directory('${directory.path}/frames'), frameIds);
  }

  // Delete files that aren't in the API response based on ids
  Future<void> _deleteFilesNotInApi(
    Directory directory,
    Set<String> apiIds,
  ) async {
    if (!await directory.exists()) return;

    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;

      final filename = entity.uri.pathSegments.last;
      final extensionIndex = filename.lastIndexOf('.');
      final id = extensionIndex == -1
          ? filename
          : filename.substring(0, extensionIndex);
      if (!apiIds.contains(id)) {
        debugPrint('Deleting $id');
        await entity.delete();
      }
    }
  }

  // Delete everything stored except for systemData
  Future<void> fullyDeleteMedia() async{
    final directory = await _mediaDownloader.downloadDirectory;

    await _fullyDeleteMediaInDirectory(Directory('${directory.path}/images'));
    await _fullyDeleteMediaInDirectory(Directory('${directory.path}/videos'));
    await _fullyDeleteMediaInDirectory(Directory('${directory.path}/frames'));
    await _fullyDeleteMediaInDirectory(Directory('${directory.path}/tickers'));
    await _fullyDeleteMediaInDirectory(Directory('${directory.path}/json'));
  }

  Future<void> _fullyDeleteMediaInDirectory(
    Directory directory,
  ) async {
    int attempt = 0;
    const maxAttempt = 3;
    Duration initialDelay = const Duration(seconds: 1); // seconds
    while (true) {
      attempt++;
      try {
        if (!await directory.exists()) return;
        await for (final entity in directory.list()) {
          entity.delete();
        }
        await directory.delete();
        break;
      } catch (e) {
        debugPrint('Failed to download, retrying... Attempt: $attempt/$maxAttempt');

        // Rethrow exception if attempt limit exceeded
        if (attempt > maxAttempt) {
          rethrow;
        }

        // Wait for for a delay before retrying.
        final delay = initialDelay * (1 << (attempt - 1));
        await Future.delayed(delay);
      }
    }
  }
}
