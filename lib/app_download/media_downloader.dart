// ignore_for_file: unnecessary_brace_in_string_interps

import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_video_test/classes/frame_link.dart';
import 'package:flutter_video_test/classes/frame_ticker_position.dart';
import 'package:flutter_video_test/classes/media_link.dart';

import 'package:dio/dio.dart';
import 'package:flutter_video_test/classes/ticker_link.dart';
import 'package:path_provider/path_provider.dart';

typedef FrameCoordinates = ({int x1, int x2, int y1, int y2, List<FrameTickerPosition> frameTickerPositions});

class MediaDownloader {
  MediaDownloader({Dio? dio}) : _dio = dio ?? Dio();
  final Dio _dio;

  Future<Directory> get downloadDirectory async {
    final directory = await getApplicationSupportDirectory();
    return directory;
  }

  // Load ticker strings (Only custom tickers) when offline
  Future<List<String>?> loadSavedTickerStrings(String tickerId) async {
    final directory = await downloadDirectory;
    final file = File('${directory.path}/tickers/$tickerId.txt');
    if (!await file.exists()) return null;
    return file.readAsLines();
  }

  // Load frame coordinates when offline
  // // Get id, x1, x2, y1, y2 and tickerPositions from stored json
  Future<Map<String, FrameCoordinates>> loadSavedFrameCoordinates() async {
    final directory = await downloadDirectory;
    final file = File('${directory.path}/json/frame_coordinates.json');
    if (!await file.exists()) return {};

    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) {
      throw const FormatException('Frame coordinates must be a JSON list.');
    }

    final coordinates = <String, FrameCoordinates>{};
    for (final entry in decoded.whereType<Map<String, dynamic>>()) {
      final id = entry['id'];
      final x1 = entry['x1'];
      final x2 = entry['x2'];
      final y1 = entry['y1'];
      final y2 = entry['y2'];
      final frameTickerPositions = entry['frameTickerPositions'];
      if (id is! String ||
          id.isEmpty ||
          x1 is! num ||
          x2 is! num ||
          y1 is! num ||
          y2 is! num ||
          frameTickerPositions is! List) {
        continue;
      }

      final tickerPositions = <FrameTickerPosition>[];
      for (final position in frameTickerPositions) {
        if (position is Map<String, dynamic>) {
          tickerPositions.add(FrameTickerPosition.fromJson(position));
        }
      }

      coordinates[id] = (
        x1: x1.toInt(),
        x2: x2.toInt(),
        y1: y1.toInt(),
        y2: y2.toInt(),
        frameTickerPositions: tickerPositions,
      );
    }

    return coordinates;
  }

  // Save frame coordinates for offline usage
  Future<void> saveFrameCoordinates(
    Map<String, FrameCoordinates> coordinates,
  ) async {
    final directory = await downloadDirectory;
    final file = File('${directory.path}/json/frame_coordinates.json');
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert([
        for (final entry in coordinates.entries)
          {
            'id': entry.key,
            'x1': entry.value.x1,
            'y1': entry.value.y1,
            'x2': entry.value.x2,
            'y2': entry.value.y2,
            'frameTickerPositions': entry.value.frameTickerPositions
                .map((position) => position.toJson())
                .toList(),
          },
      ]),
    );
  }

  // cleanup app directory for testing
  Future<void> cleanupAppDirectory() async {
    final directory = await downloadDirectory;

    if (await directory.exists()) {
      await for (final entity in directory.list()) {
        await entity.delete(recursive: true);
      }
    }

    debugPrint('Cleaned: ${directory.path}');
  }

  // Download all media gathered from media_sources
  Future<List<dynamic>> downloadAllMedia({
    required List<dynamic> links,
    void Function(int completed, int total)? onProgress,
  }) async {
    final downloadedLinks = <dynamic>[];
    var completed = 0;

    for (final media in links) {
      debugPrint("(${media.type}) Downloading: ${media.link} as ${media.id!}");
      var path = '';
      var itemReady = false;
      switch (media.type) {
        case 'image':
          path = await _downloadMedia(link: media.link, name: media.id!, directoryName: 'images');
          if (path == '') break;
          itemReady = true;
          downloadedLinks.add(
            MediaLink(
              id: media.id,
              link: media.link,
              type: media.type,
              duration: media.duration,
              mimeType: media.mimeType,
              localPath: path,
            ),
          );
          debugPrint("(${media.type}) Downloaded: ${media.link} to ${path}");
          debugPrint("-------------------------------------------");
          break;
        case 'video':
          path = await _downloadMedia(link: media.link, name: media.id!, directoryName: 'videos');
          if (path == '') break;
          itemReady = true;
          downloadedLinks.add(
            MediaLink(
              id: media.id,
              link: media.link,
              type: media.type,
              duration: media.duration,
              mimeType: media.mimeType,
              localPath: path,
            ),
          );
          debugPrint("(${media.type}) Downloaded: ${media.link} to ${path}");
          debugPrint("-------------------------------------------");
          break;
        // Download EVERYTHING from frame, store x1, x2, y1, y2 and frameTickerPositions in seperate JSON
        case 'frame':
          path = await _downloadMedia(link: media.link, name: media.id!, directoryName: 'frames');
          if (path == '') break;
          itemReady = true;
          downloadedLinks.add(
            FrameLink(
              id: media.id,
              link: media.link,
              type: media.type,
              duration: media.duration,
              mimeType: media.mimeType,
              localPath: path,
              creationType: media.creationType,

              x1: media.x1,
              x2: media.x2,
              y1: media.y1,
              y2: media.y2,

              frameTickerPositions: media.frameTickerPositions,
            ),
          );
          debugPrint("(${media.type}) Downloaded: ${media.link} to ${path}");
          debugPrint("-------------------------------------------");
          break;
        // Only download tickers which are custom made.
        case 'ticker':
          itemReady = true;
          if(media.creationType == 'custom' && media.tickerType == 2) {
            path = await _downloadTicker(link: media.link, name: media.id!, tickerStrings: media.tickerStrings);
          }
          downloadedLinks.add(
            TickerLink(
              id: media.id,
              link: media.link,
              type: media.type,
              localPath: path,
              creationType: media.creationType,
              tickerStrings: media.tickerStrings
            ),
          );
          if(path != '') {
            debugPrint("(${media.type}) Downloaded: ${media.link} to ${path}");
            debugPrint("-------------------------------------------");
          } else {
            debugPrint("(${media.type}) No custom ticker. Didn't download.");
            debugPrint("-------------------------------------------");
          }
          break;
        default:
          break;
      }
      if (itemReady) completed++;
      onProgress?.call(completed, links.length);
    }

    return downloadedLinks;
  }

  // Start download on image
  Future<String> _downloadMedia({
    required String link,
    required String name,
    required String directoryName,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    // Retry logic params
    int maxRetries = 3;
    int attempt = 0;
    Duration initialDelay = const Duration(seconds: 3); // seconds

    // Get image directory
    final directory = await downloadDirectory;
    final specificDirectory = Directory('${directory.path}/$directoryName');
    final file = File(
      '${specificDirectory.path}/$name.${_getFileExtension(link)}',
    );

    // File online
    while(true) {
      attempt++;
      try {
        if (!await file.exists()) {
          await specificDirectory.create(recursive: true);
          final response = await _dio.download(
            link,
            file.path,
            onReceiveProgress: onReceiveProgress,
          );

          print('Response status code: ${response.statusCode}');

          // Check if response status is valid
          final isValidStatus =
            response.statusCode != null &&
            response.statusCode! >= 200 &&
            response.statusCode! < 300;

          if (isValidStatus && await file.exists() && await file.length() > 0) {
            return file.path; // Download succeeded
          }

          throw const HttpException('Downloaded file is missing or empty');
        }
        return file.path; // File already exists, return path
      } catch (e) {
        debugPrint('Failed to download, retrying... Attempt: $attempt/$maxRetries');
        // Clean up partial/corrupt file if it exists
        final partialFile = File(file.path);
        if (await partialFile.exists()) {
          await partialFile.delete();
        }

        // Rethrow exception if attempt limit exceeded
        if (attempt > maxRetries) {
          rethrow;
        }

        // Wait for for a delay before retrying.
        final delay = initialDelay * (1 << (attempt - 1));
        await Future.delayed(delay);
      }
    }
  }

  // Start download on frame
  Future<String> _downloadTicker({
    required String link,
    required String name,
    required List<String> tickerStrings,
    // void Function(int received, int total)? onReceiveProgress,
  }) async {
    final directory = await downloadDirectory;
    final tickerDirectory = Directory('${directory.path}/tickers');
    await tickerDirectory.create(recursive: true);
    final file = File('${tickerDirectory.path}/$name.txt');

    try {
      await file.writeAsString(tickerStrings.join('\n'));
    } catch (e) {
      return '';
    }

    return file.path;
  }

  // Get the file name
  String _getFileExtension(String url) {
    return url.split('.').last;
  }

  // Check if video is a link
  bool _checkHttp(String link) {
    return link.contains('http');
  }

  // Check if video is an asset
  bool _checkAsset(String link) {
    return link.contains('assets/');
  }
}
