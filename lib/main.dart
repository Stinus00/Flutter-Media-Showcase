import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_video_test/classes/errors.dart';
import 'package:flutter_video_test/classes/frame_ticker_position.dart';
import 'package:flutter_video_test/classes/system_data_login_file.dart';
import 'package:flutter_video_test/widgets/activity_monitor.dart';
import 'package:flutter_video_test/widgets/floating_settings_box.dart';
import 'package:flutter_video_test/widgets/full_screen_monitor.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'classes/media_link.dart';
import 'classes/frame_link.dart';
import 'classes/ticker_link.dart';
import 'widgets/custom_ticker.dart';

import 'api/api_call.dart';
import 'cache_download/page_reloader_stub.dart'
    if (dart.library.js_interop) 'cache_download/page_reloader.dart';
import 'cache_download/media_cacher_stub.dart'
    if (dart.library.js_interop) 'cache_download/media_cacher.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(const VideoApp());
}

class VideoApp extends StatefulWidget {
  const VideoApp({
    super.key,
  });

  @override
  State<VideoApp> createState() => _VideoAppState();
}

class _VideoAppState extends State<VideoApp> with WidgetsBindingObserver {
  final MediaCacher _mediaCacher = MediaCacher();
  final ApiCall _apiCall = ApiCall();
  FullScreenMonitor fullScreenMonitor = FullScreenMonitor();

  // Scaffold messenger for Snackbars
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  // Focus nodes for TV
  final FocusNode _nextPlaylistButtonFocusNode = FocusNode(
    debugLabel: 'Refresh playlist button',
  );
  final FocusNode _settingsButtonFocusNode = FocusNode(
    debugLabel: 'Settings button',
  );
  final FocusNode _fullScreenButtonFocusNode = FocusNode(
    debugLabel: 'Full Screen button',
  );

  // Lists.
  List<MediaLink> _mediaLinks = [];
  List<FrameLink> _frameLinks = [];
  List<TickerLink> _tickerLinksMain = [];
  List<TickerLink> _tickerLinksSecondary = [];
  List<String> tickerMain = []; // String with all ticker titles
  List<String> tickerSecondary = [];
  final Map<int, GlobalKey> _tickerKeys = {};

  GlobalKey _tickerKeyFor(int index) =>
      _tickerKeys.putIfAbsent(index, GlobalKey.new);

  // Download progress
  final ValueNotifier<String> _downloadProgress = ValueNotifier('Starting Download...');

  // Media Paths
  String? _imagePath;
  String? _framePath;
  String? _videoPath;
  VideoPlayerController? _controller;

  // Timers
  Timer? _imageTimer;
  Timer? _frameTimer;
  Timer? _reloadTimer;
  ImageProvider? _activeImageProvider;

  // Errors
  String? _imageError;
  String? _videoError;
  ApiException? _preloadError;
  ApiException? _criticalErrorHandlingScheduledFor;
  ApiException? _criticalErrorHandledFor;

  // Global booleans
  bool _isChangingVideo = false;
  bool _isSkippingMedia = false;
  bool _isPreparingMedia = true;
  bool _showButtons = true;
  bool _showSettings = false;
  bool _isNextPlaylistButtonHovered = false;
  bool _isSettingsButtonHovered = false;
  bool _isFullScreenButtonHovered = false;

  // Indices
  int _currentLinkIndex = 0;
  int _currentLinkIndexFrame = 0;
  int? _videoErrorIndex;
  FrameLink? _frameErrorPending;

  // Check API timers
  Timer? _scheduleCheckTimer;
  Timer? _payloadCheckTimer;
  Timer? _tickerCheckTimer;

  // Check API booleans
  bool _checkSchedule = false;
  bool _checkPayload = false;
  bool _isCheckingForChanges = false;
  bool _payloadCheckQueued = false;

  // Frame coordinates
  double? x1;
  double? y1;
  double? x2;
  double? y2;
  String? creationType;

  // Ticker coordinates
  List<FrameTickerPosition> frameTickerPositions = [];

  // Check internet connection
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  bool? _hasNetworkConnection;
  int _connectivityRevision = 0;

  // Getters for media and frames
  MediaLink? get _currentMedia =>
      _mediaLinks.isEmpty ? null : _mediaLinks[_currentLinkIndex];
  FrameLink? get _currentMediaFrame =>
      _frameLinks.isEmpty ? null : _frameLinks[_currentLinkIndexFrame];

  // Initialize program
  // // Check if can full screen
  // // Add listeners to focus node buttons
  // // Start wakelockplus so screen doesn't sleep while program is open
  // // If on web start timer to reload page every 12 hours
  // // Initialize mediakit on linux
  // // Start checks for internet
  // // Start initial prepare media
  @override
  void initState() {
    // Check if can full screen
    fullScreenMonitor.init();

    // Hide system UI (mostly for android, ios)
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    // Enable fullscreen
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if(!kIsWeb && defaultTargetPlatform != TargetPlatform.windows) fullScreenMonitor.setFullScreen(true);
    });

    super.initState();
    _nextPlaylistButtonFocusNode.addListener(_handleButtonFocusChange);
    _settingsButtonFocusNode.addListener(_handleButtonFocusChange);
    _fullScreenButtonFocusNode.addListener(_handleButtonFocusChange);
    unawaited(WakelockPlus.enable());
    if (kIsWeb) {
      _reloadTimer = Timer(const Duration(hours: 12), reloadPage); // 12 Hours
    }

    VideoPlayerMediaKit.ensureInitialized(
      linux: true
    );

    _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
      _updateConnectivity,
      onError: (Object error, StackTrace stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'connectivity monitoring',
          ),
        );
      },
    );
    unawaited(_checkConnectivity());
    unawaited(_getInitialDownloadProgress(startChangeChecks: true));
    // unawaited(_prepareMedia(startChangeChecks: true));
  }

  void _handleButtonFocusChange() {
    if (mounted) setState(() {});
  }

  // Check if connected to the internet
  Future<void> _checkConnectivity() async {
    final revision = _connectivityRevision;
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      if (revision == _connectivityRevision) {
        _updateConnectivity(connectivityResult);
      }
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'connectivity check',
        ),
      );
    }
  }

  // Update when connected to internet.
  void _updateConnectivity(List<ConnectivityResult> connectivityResult) {
    _connectivityRevision++;
    final hasConnection = connectivityResult.any(
      (result) => result != ConnectivityResult.none,
    );
    if (!mounted || _hasNetworkConnection == hasConnection) return;
    setState(() {
      _hasNetworkConnection = hasConnection;
    });
  }

  // Prepare media to be shown on screen 
  // // Download the media given and initialize the first media.
  // // Store UUID if there is none (!!! currently unused !!!)
  Future<void> _prepareMedia({
    bool startChangeChecks = false,
    void Function(String phase, int completed, int total)? onDownloadProgress,
  }) async {
    if (mounted) {
      setState(() {
        _isPreparingMedia = true;
        _preloadError = null;
        _criticalErrorHandledFor = null;
      });
    }

    try {
      await SystemDataLoginFile().storeUuid();

      // Get all media (images and videos) from the API
      if (_mediaLinks.isEmpty) {
        _mediaLinks = await _apiCall.getMediaFromApi(
          onProgress: (completed, total) =>
              onDownloadProgress?.call('media', completed, total),
        );
      }
      // Get all frames from the API
      if (_frameLinks.isEmpty) {
        _frameLinks = await _apiCall.getFrameLinksFromApi(
          onProgress: (completed, total) =>
              onDownloadProgress?.call('frames', completed, total),
        );
      }

      // Get all tickers from the API and divide them into 2 lists
      List<TickerLink> tickerLinksOne = [];
      List<TickerLink> tickerLinksTwo = [];

      if (_tickerLinksMain.isEmpty) {
        (tickerLinksOne, tickerLinksTwo) = await _apiCall.getTickerLinksFromApi(
          onProgress: (completed, total) =>
              onDownloadProgress?.call('tickers', completed, total),
        );
      }
      _tickerLinksMain = tickerLinksOne;
      _tickerLinksSecondary = tickerLinksTwo;

      _updateTickers();

      _isPreparingMedia = false;
      if (mounted) setState(() {});
      await _initializeMedia();
      await _initializeFrame();
      if (startChangeChecks) {
        _startChangeChecks();
      }
    } on DioException catch (error) {
      if (!mounted) return;
      if (startChangeChecks) {
        _startChangeChecks();
      }
      // If error is an internet error and not on web:
      // // Initialize saved API data
      // // Initialize saved media
      // // Initialize saved frames
      // // Initialize custom tickers

      // // Send 480 "No Connection" error to show if there's no saved media.
      if (!kIsWeb && error.type == DioExceptionType.connectionError) {
        final cached = await _apiCall.loadSavedApiMedia();
        if (cached.media.isNotEmpty) {
          _mediaLinks = cached.media;
          _frameLinks = cached.frames;
          List<TickerLink> tickerLinksOne = [];
          List<TickerLink> tickerLinksTwo = [];

          (tickerLinksOne, tickerLinksTwo) = cached.tickers;

          _tickerLinksMain = tickerLinksOne;
          _tickerLinksSecondary = tickerLinksTwo;
          tickerMain = tickerLinksOne
              .expand((ticker) => ticker.tickerStrings)
              .toList();
          _isPreparingMedia = false;
          _preloadError = null;
          if (mounted) setState(() {});
          await _initializeMedia();
          await _initializeFrame();
          return;
        }
      } else if (error.type == DioExceptionType.connectionError) {
        _preloadError = ApiException(480, 'No internet connection');
      }

      setState(() {
        _isPreparingMedia = false;
        _preloadError = ApiException(
          error.response?.statusCode,
          error.response?.statusMessage,
        );
      });
    } on ApiException catch (error) {
      debugPrint('Error found: $error');
      if (mounted) {
        setState(() {
          _isPreparingMedia = false;
          _preloadError = error;
        });
      }
    } catch (error) {
      debugPrint('Error found: $error');
      if (mounted) {
        setState(() {
          _isPreparingMedia = false;
          _preloadError = ApiException(0, error.toString());
        });
      }
    }
  }

  // Start timers
  // // 1 minute for checking if schedules changed
  // // 15 minutes for checking if api changed
  // // 10 minutes for checking if ticker sources have changed media
  void _startChangeChecks() {
    _scheduleCheckTimer?.cancel();
    _payloadCheckTimer?.cancel();
    _tickerCheckTimer?.cancel();

    _scheduleCheckTimer = Timer.periodic(const Duration(minutes: 1), (_) async { // 1 minute
      // Check if schedules have changed
      if (_mediaLinks.isEmpty) {
        setState(() {
          _preloadError = null;
        });

        await _checkForMediaChanges();
        // await _getDownloadProgress();

        // unawaited(_checkForMediaChanges());
      } else {
        setState(() {
          _checkSchedule = true;
        });
      }
    });
    _payloadCheckTimer = Timer.periodic(const Duration(minutes: 15), (_) async { // 15 minutes
      // Check if API callback has changed
      if (_hasNetworkConnection == true) {
        if (_mediaLinks.isEmpty) {
          setState(() {
            _preloadError = null;
          });

          await _getDownloadProgress(checkPayload: true);
        } else {
          setState(() {
            _checkPayload = true;
          });
        }
      }
    });
    _tickerCheckTimer = Timer.periodic(const Duration(minutes: 10), (_) async { // 10 minutes
      // Check if tickersources have changed
      if (_hasNetworkConnection == true) {
        final updatedTickerLinks = await _apiCall
            .rebuildTickersForCurrentSchedules(now: DateTime.now());

        List<TickerLink> tickerLinksOne = [];
        List<TickerLink> tickerLinksTwo = [];

        (tickerLinksOne, tickerLinksTwo) = updatedTickerLinks;

        if (!mounted) return;
        if(listEquals(tickerLinksOne, _tickerLinksMain) && listEquals(tickerLinksTwo, _tickerLinksSecondary)) return;
        setState(() {
          _tickerLinksMain = tickerLinksOne;
          _tickerLinksSecondary = tickerLinksTwo;
          _updateTickers();
        });
      }
    });
  }

  // Disconnect program from current systemID
  // // Delete all downloaded media
  // // Cancel all timers
  // // Empty all lists
  // // Set indices back to 0
  // // Set all frame coordinates to null
  // // Set preload error to No System Found.
  Future<void> _onDisconnect() async {
    await _apiCall.fullyDeleteStoredMedia();

    _scheduleCheckTimer?.cancel();
    _payloadCheckTimer?.cancel();
    _tickerCheckTimer?.cancel();

    _scheduleCheckTimer = null;
    _payloadCheckTimer = null;
    _tickerCheckTimer = null;

    _imageTimer?.cancel();
    _frameTimer?.cancel();
    _controller?.dispose();

    setState(() {
      _mediaLinks = [];
      _frameLinks = [];
      _tickerLinksMain = [];
      _tickerLinksSecondary = [];
      tickerMain = [];
      tickerSecondary = [];

      frameTickerPositions = [];

      _currentLinkIndex = 0;
      _currentLinkIndexFrame = 0;

      x1 = null;
      x2 = null;
      y1 = null;
      y2 = null;
      creationType = null;
    });

    _preloadError = ApiException(600, 'No System ID found');
  }

  // Runs when a critical error happens
  // // Cancel all timers
  // // Empty all lists
  // // Set indices back to 0
  // // Set all frame coordinates to null
  Future<void> _onCriticalError() async {
    if (!mounted) return;

    _scheduleCheckTimer?.cancel();
    _payloadCheckTimer?.cancel();
    _tickerCheckTimer?.cancel();

    _scheduleCheckTimer = null;
    _payloadCheckTimer = null;
    _tickerCheckTimer = null;

    _imageTimer?.cancel();
    _frameTimer?.cancel();
    _controller?.dispose();

    setState(() {
      _mediaLinks = [];
      _frameLinks = [];
      _tickerLinksMain = [];
      _tickerLinksSecondary = [];
      tickerMain = [];
      tickerSecondary = [];

      frameTickerPositions = [];

      _currentLinkIndex = 0;
      _currentLinkIndexFrame = 0;

      x1 = null;
      x2 = null;
      y1 = null;
      y2 = null;
      creationType = null;
    });
  }

  // Schedule critical error so program doesn't continue running when error happesn
  // // Is called when gotten 404 or 403 from API
  void _scheduleCriticalErrorHandling(ApiException error) {
    if (identical(error, _criticalErrorHandlingScheduledFor) ||
        identical(error, _criticalErrorHandledFor)) {
      return;
    }

    _criticalErrorHandlingScheduledFor = error;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_criticalErrorHandlingScheduledFor, error)) {
        _criticalErrorHandlingScheduledFor = null;
      }
      if (!mounted || !identical(_preloadError, error)) return;

      _criticalErrorHandledFor = error;
      unawaited(_onCriticalError());
    });
  }

  // Get the download progress to display on screen.
  // // Check for media changes based on checkPayload
  // // If download started show snackbar 'Starting Download'
  // // While download is happening show snackbar with progress 
  // //   (i.e. Downloading media 5/7)
  // // When download finished show green snackbar 'Completed!'
  Future<void> _getDownloadProgress({
    bool checkPayload = false,
  }) async {
    _downloadProgress.value = 'Starting Download...';

    ScaffoldMessengerState? messenger;

    await _checkForMediaChanges(
      checkPayload: checkPayload,
      onDownloadStarted: () {
        messenger = _scaffoldMessengerKey.currentState;
        if (messenger == null) {
          throw StateError('ScaffoldMessenger is not available');
        }
        messenger!.showSnackBar(
          SnackBar(
            content: ValueListenableBuilder<String>(
              valueListenable: _downloadProgress,
              builder: (context, progress, _) => Text(progress),
            ),
            duration: const Duration(days: 1),
          ),
        );
      },
      onDownloadProgress: (phase, completed, total) {
        if (mounted) {
          _downloadProgress.value =
              'Downloading $phase: $completed/$total';
        }
      }
    );

    final activeMessenger = messenger;
    if (mounted && activeMessenger != null) {
      activeMessenger.hideCurrentSnackBar();
      await activeMessenger
        .showSnackBar(
          const SnackBar(
            content: Text('Completed!'),
            backgroundColor: Colors.green,
            
            duration: Duration(seconds: 3),
          ),
        )
        .closed;
    }
  }

  // Show initial download progress on screen
  // // Check for media changes based on checkPayload
  // // If download started show snackbar 'Starting Download'
  // // While download is happening show snackbar with progress 
  // //   (i.e. Downloading media 5/7)
  // // When download finished show green snackbar 'Completed!'
  Future<void> _getInitialDownloadProgress({
    bool startChangeChecks = false,
  }) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;

    final systemData = await SystemDataLoginFile().readIds();
    final mccAppId = systemData?.$1;
    final systemId = systemData?.$2;

    if( mccAppId == null || 
        mccAppId.isEmpty || 
        systemId == null || 
        systemId.isEmpty
    ) {
      await _prepareMedia(startChangeChecks: startChangeChecks);
      setState(() {
        _preloadError = ApiException(600, 'No System ID found');
      });
      return;
    }

    _downloadProgress.value = 'Starting Download...';

    final messenger = _scaffoldMessengerKey.currentState;
    if (messenger == null) {
      throw StateError('ScaffoldMessenger is not available');
    }

    messenger.showSnackBar(
      SnackBar(
        content: ValueListenableBuilder<String>(
          valueListenable: _downloadProgress,
          builder: (context, progress, _) => Text(progress),
        ),
        duration: const Duration(days: 1),
      ),
    );

    await _prepareMedia(
      startChangeChecks: startChangeChecks,
      onDownloadProgress: (
        phase,
        completed,
        total,
      ) {
        // if (mounted) {
          _downloadProgress.value =
              'Downloading $phase: $completed/$total';
        // }
      }
    );

    if(mounted) {
      messenger.hideCurrentSnackBar();
    }
    await messenger
      .showSnackBar(
        const SnackBar(
          content: Text('Completed!'),
          backgroundColor: Colors.green,
          
          duration: Duration(seconds: 3),
        ),
      )
      .closed;
  }

  // Check if there's any changes in api or schedules
  // Rebuild everything if there are changes.
  Future<void> _checkForMediaChanges({
    bool checkPayload = false,
    void Function()? onDownloadStarted,
    void Function(String phase, int completed, int total)? onDownloadProgress,
  }) async {
    if (_isPreparingMedia) return;
    if (_isCheckingForChanges) {
      _payloadCheckQueued = _payloadCheckQueued || checkPayload;
      return;
    }
    _isCheckingForChanges = true;
    try {
      final payloadChanged =
          checkPayload ==
              true // Check if callback has changed
          ? await _apiCall.hasPayloadChanged()
          : false;
      final schedulesChanged = _apiCall
          .haveSchedulesChanged(); // Check if changes in schedule
      if (!payloadChanged && !schedulesChanged) {
        await _apiCall.cleanupStoredMedia();
        return;
      }

      onDownloadStarted?.call();

      // Rebuild all media
    final updatedMediaLinks = await _apiCall
        .rebuildMediaForCurrentSchedules(onProgress: (completed, total) =>
            onDownloadProgress?.call('media', completed, total),);
    final updatedFrameLinks = await _apiCall
        .rebuildFramesForCurrentSchedules(onProgress: (completed, total) =>
            onDownloadProgress?.call('frames', completed, total),);
    final updatedTickerLinks = await _apiCall
        .rebuildTickersForCurrentSchedules(onProgress: (completed, total) =>
            onDownloadProgress?.call('tickers', completed, total),
            useSavedTickerStrings: !_hasNetworkConnection!);

      // Clear everything for future use
      _isChangingVideo = true;
      _imageTimer?.cancel();
      _imageTimer = null;
      var controller = _controller;
      controller?.removeListener(_handleVideoState);
      await controller?.dispose();
      controller = null;
      _controller = null;
      _videoError = null;
      _imagePath = null;
      _videoPath = null;
      _isChangingVideo = false;

      _currentLinkIndex = 0;
      _currentLinkIndexFrame = 0;

      _mediaLinks = updatedMediaLinks;
      _frameLinks = updatedFrameLinks;

      List<TickerLink> tickerLinksOne = [];
      List<TickerLink> tickerLinksTwo = [];

      (tickerLinksOne, tickerLinksTwo) = updatedTickerLinks;

      _tickerLinksMain = tickerLinksOne;
      _tickerLinksSecondary = tickerLinksTwo;

      _updateTickers();

      await _initializeMedia();
      await _initializeFrame();

      if (!mounted) return;
      setState(() {});
      try {
        await _apiCall.cleanupStoredMedia();
      } catch (error) {
        debugPrint('Error deleting stale media: $error');
      }
    } catch (error) {
      debugPrint('Error checking for media changes: $error');
      if (error is DioException) {
        _preloadError = ApiException(
          error.response?.statusCode,
          error.response?.statusMessage,
        );
      }
    } finally {
      _isChangingVideo = false;
      _isCheckingForChanges = false;
      if (_payloadCheckQueued && mounted) {
        _payloadCheckQueued = false;
        await _checkForMediaChanges(
          checkPayload: true,
          onDownloadStarted: onDownloadStarted,
          onDownloadProgress: onDownloadProgress,
        );
      }
    }
  }

  // Check for pending media changes after every video/image
  Future<void> _checkPendingMediaChanges() async {
    if (_checkSchedule) {
      _checkSchedule = false;
      // await _getDownloadProgress();
      await _checkForMediaChanges();
    }
    if (_checkPayload) {
      _checkPayload = false;
      await _getDownloadProgress(checkPayload: true);
      // await _checkForMediaChanges(checkPayload: true);
    }
  }

  // Check if first media is image or video
  //  then set first media appropriately
  //  (set timer for image and set controller for video)
  Future<void> _initializeMedia() async {
    final media = _currentMedia;
    if (media == null) {
      return;
    }
    if (media.type == 'image') {
      if (kIsWeb) {
        try {
          final blobUrl = await _mediaCacher.loadImageBlobUrlFromIndexedDB(
            media.id!,
          );
          if (!mounted) return;
          _imagePath = blobUrl;
          _activeImageProvider = NetworkImage(blobUrl);
        } catch (error) {
          if (!mounted) return;
          setState(() {
            _imageError = error.toString();
          });
          return;
        }
      } else {
        _imagePath = media.localPath;
      }

      if (!mounted) return;
      setState(() {});
      _startImageTimer(media);
      return;
    }

    // Use file path if not on web and
    //  use url if on web.
    VideoPlayerController? controller;
    if (!kIsWeb) {
      _videoPath = media.localPath;
      controller = VideoPlayerController.file(File(_videoPath!));
    } else {
      try {
        final blobUrl = await _mediaCacher.loadVideoBlobUrlFromIndexedDB(
          media.id!,
        );
        if (!mounted) return;
        _videoPath = blobUrl;
        controller = VideoPlayerController.networkUrl(Uri.parse(blobUrl));
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _videoErrorIndex = _currentLinkIndex;
          _videoError = "$error\nid: ${media.id}\ntype: ${media.type}";
        });
        return;
      }
    }

    _controller = controller;
    controller.addListener(_handleVideoState);

    // Add controller settings.
    try {
      await controller.setLooping(false);
      await controller.setVolume(0.0);
      await controller.initialize();
      if (!mounted) return;
      await controller.play();
      setState(() {});
    } catch (error) {
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _videoErrorIndex = _currentLinkIndex;
        _videoError =
            "$error\nid: ${media.link}\ntype: ${media.type}\ncontroller: ${controller?.value}";
      });
      controller = null;
    }
  }

  // Show frame
  // Update frame coordinates
  // Start frame timer 
  Future<void> _initializeFrame() async {
    final mediaFrame = _currentMediaFrame;
    _frameErrorPending = null;

    if (mediaFrame == null) {
      _framePath = null;
      _updateFrameCoordinates(null);
      return;
    }
    _updateFrameCoordinates(mediaFrame);
    _framePath = kIsWeb ? null : mediaFrame.localPath;

    if (!mounted) return;
    setState(() {});
    _startFrameTimer(mediaFrame);
    return;
  }

  // Update x1, y1, x2 and y2
  // Update creationType
  // Update frameTickerPositions
  void _updateFrameCoordinates(FrameLink? frame) {
    x1 = frame?.x1;
    y1 = frame?.y1;
    x2 = frame?.x2;
    y2 = frame?.y2;
    creationType = frame?.creationType;
    frameTickerPositions = frame?.frameTickerPositions ?? [];
  }

  // Rebuild tickerMain and tickerSecondary
  void _updateTickers() {
    tickerMain = [];
    for (final ticker in _tickerLinksMain) {
      tickerMain += ticker.tickerStrings;
    }
    tickerSecondary = [];
    for (final ticker in _tickerLinksSecondary) {
      tickerSecondary += ticker.tickerStrings;
    }
  }

  // Handle video state changes
  //  and play next media if video is finished.
  void _handleVideoState() {
    final value = _controller?.value;
    if (value == null) return;
    if (value.isInitialized &&
        !value.isPlaying &&
        value.position >= value.duration &&
        !_isChangingVideo) {
      unawaited(_playNextMedia());
    }
  }

  // Start timer for image
  // Cancel any existing image timer
  void _startImageTimer(MediaLink media) {
    _imageTimer?.cancel();
    _imageTimer = Timer(
      Duration(milliseconds: (media.duration ?? 5000).round()),
      _playNextMedia,
    );
  }

  // Start timer for frame
  // Cancel any existing frame timer
  void _startFrameTimer(FrameLink mediaFrame) {
    _frameTimer?.cancel();
    _frameTimer = Timer(
      Duration(milliseconds: (mediaFrame.duration ?? 5000).round()),
      _playNextFrame,
    );
  }

  // Skip media if something goes wrong
  void _skipMedia() {
    if (_isSkippingMedia || (_videoError == null && _imageError == null)) {
      return;
    }

    _isSkippingMedia = true;
    scheduleMicrotask(() => unawaited(_skipFailedMedia()));
  }

  // Stop program if medialinks is empty and skipped failed media.
  // Get failed media index and print the error code
  // Remove failed media from list so it can't be called again
  // Play next media
  Future<void> _skipFailedMedia() async {
    try {
      if (mounted && _mediaLinks.isEmpty) {
        _imageTimer?.cancel();
        _imageTimer = null;
        final controller = _controller;
        controller?.removeListener(_handleVideoState);
        _controller = null;
        await controller?.dispose();
        await _evictActiveImage();
        if (!mounted) return;
        _currentLinkIndex = 0;
        _imageError = null;
        _videoError = null;
        _videoErrorIndex = null;
        _imagePath = null;
        _videoPath = null;
        _isChangingVideo = false;
        setState(() {});
        return;
      }

      while (mounted &&
          _mediaLinks.isNotEmpty &&
          (_videoError != null || _imageError != null)) {
        final failedIndex =
            _videoErrorIndex != null &&
                _videoErrorIndex! >= 0 &&
                _videoErrorIndex! < _mediaLinks.length
            ? _videoErrorIndex!
            : _currentLinkIndex < 0 || _currentLinkIndex >= _mediaLinks.length
            ? 0
            : _currentLinkIndex;
        final failedMedia = _mediaLinks.removeAt(failedIndex);
        debugPrint('Skipping media ${failedMedia.link} after load error');
        _videoErrorIndex = null;

        _imageTimer?.cancel();
        _imageTimer = null;
        final controller = _controller;
        controller?.removeListener(_handleVideoState);
        _controller = null;
        await controller?.dispose();
        await _evictActiveImage();
        if (!mounted) return;

        _imageError = null;
        _videoError = null;
        _imagePath = null;
        _videoPath = null;

        if (_mediaLinks.isEmpty) {
          _currentLinkIndex = 0;
          _isChangingVideo = false;
          setState(() {});
          return;
        }

        _currentLinkIndex = (failedIndex - 1) % _mediaLinks.length;
        await _playNextMedia();
      }
    } finally {
      _isSkippingMedia = false;
    }
  }

  // Schedule skipFrame
  void _handleFrameError(FrameLink frame, Object error) {
    if (!identical(_currentMediaFrame, frame) ||
        identical(_frameErrorPending, frame)) {
      return;
    }

    _frameErrorPending = frame;
    debugPrint('Skipping frame ${frame.link} after load error: $error');
    scheduleMicrotask(() {
      if (mounted && identical(_currentMediaFrame, frame)) {
        _skipFrame();
      }
    });
  }

  // Skip current media because of error
  // // Remove failed frame from list
  void _skipFrame() {
    if (_frameLinks.isEmpty) return;
    _frameTimer?.cancel();
    _frameTimer = null;
    _frameLinks.removeAt(_currentLinkIndexFrame);
    if (_frameLinks.isEmpty) {
      _currentLinkIndexFrame = 0;
      _framePath = null;
      _updateFrameCoordinates(null);
      if (mounted) setState(() {});
      return;
    }
    _currentLinkIndexFrame =
        (_currentLinkIndexFrame - 1 + _frameLinks.length) % _frameLinks.length;
    unawaited(_playNextFrame());
  }

  // Play next media.
  // // Stop image timer if there is one
  // // Remove controller if there is one
  // // Find next link
  Future<void> _playNextMedia() async {
    if (_mediaLinks.isEmpty) return;

    _isChangingVideo = true;
    _imageTimer?.cancel();
    _imageTimer = null;

    final nextIndex = (_currentLinkIndex + 1) % _mediaLinks.length;
    final nextMedia = _mediaLinks[nextIndex];
    if (nextMedia.type == 'image') {
      await _playNextImage(nextIndex, nextMedia);
      return;
    }

    await _playNextVideo(nextIndex, nextMedia);
  }

  // Play next video.
  // // Dispose of current controller
  // // Load next video from blob url if on web
  // // Load next video from file if not on web
  // // Initialize next video controller
  Future<void> _playNextVideo(int nextIndex, MediaLink media) async {
    VideoPlayerController? nextController;
    String? nextVideoPath;

    try {
      if (kIsWeb) {
        final blobUrl = await _mediaCacher.loadVideoBlobUrlFromIndexedDB(
          media.id!,
        );
        nextVideoPath = blobUrl;
        nextController = VideoPlayerController.networkUrl(Uri.parse(blobUrl));
      } else {
        nextVideoPath = media.localPath!;
        nextController = VideoPlayerController.file(File(nextVideoPath));
      }

      final controllerToInitialize = nextController;
      await controllerToInitialize.setLooping(false);
      await controllerToInitialize.setVolume(0.0);
      await controllerToInitialize.initialize();
      await controllerToInitialize.play();
    } catch (error) {
      await nextController?.dispose();
      nextController = null;
      if (!mounted) return;
      setState(() {
        _videoErrorIndex = nextIndex;
        _videoError = '$error\nid: ${media.link}\ntype: ${media.type}';
        _isChangingVideo = false;
      });
      return;
    }

    VideoPlayerController? readyController = nextController;
    if (!mounted) {
      await readyController.dispose();
      readyController = null;
      return;
    }

    var controller = _controller;
    controller?.removeListener(_handleVideoState);
    readyController.addListener(_handleVideoState);
    _controller = readyController;
    _currentLinkIndex = nextIndex;
    _videoPath = nextVideoPath;
    _videoError = null;
    _videoErrorIndex = null;
    _imageError = null;
    _imagePath = null;
    setState(() {});

    await controller?.dispose();
    controller = null;
    await _evictActiveImage();
    await _checkPendingMediaChanges();
    _isChangingVideo = false;
    if (mounted) {
      _handleVideoState();
    }
  }

  // Play next image.
  // // Dispose of current controller
  // // Load next image from blob url if on web
  // // Load next image from file if not on web
  // // Precache next image
  // // Set next image as active image
  Future<void> _playNextImage(int nextIndex, MediaLink media) async {
    String? imagePath;
    ImageProvider? imageProvider;
    String? imageError;

    try {
      if (kIsWeb) {
        imagePath = await _mediaCacher.loadImageBlobUrlFromIndexedDB(media.id!);
        imageProvider = NetworkImage(imagePath);
      } else {
        imagePath = media.localPath!;
        imageProvider = FileImage(File(imagePath));
      }

      if (!mounted) return;
      Object? loadingError;
      await precacheImage(
        imageProvider,
        context,
        onError: (exception, _) {
          loadingError = exception;
        },
      );
      if (loadingError != null) {
        throw StateError('Could not decode image: $loadingError');
      }
    } catch (error) {
      imageError = error.toString();
      imagePath = null;
      imageProvider = null;
    }

    var controller = _controller;
    controller?.removeListener(_handleVideoState);
    await controller?.dispose();
    controller = null;
    await _evictActiveImage();
    if (!mounted) return;

    _controller = null;
    _currentLinkIndex = nextIndex;
    _videoError = null;
    _imageError = imageError;
    _imagePath = imagePath;
    _activeImageProvider = imageProvider;
    _videoPath = null;
    _isChangingVideo = false;

    await _checkPendingMediaChanges();
    if (!identical(_currentMedia, media)) return;
    setState(() {});

    if (imageError == null) {
      _startImageTimer(media);
    }
  }

  // Play next frame.
  // // Cancel current frame timer
  // // Set frame index to next frame index
  // // Initialize frame
  Future<void> _playNextFrame() async {
    if (_frameLinks.isEmpty) return;

    _frameTimer?.cancel();
    _frameTimer = null;
    _currentLinkIndexFrame = (_currentLinkIndexFrame + 1) % _frameLinks.length;
    _framePath = null;

    await _initializeFrame();
  }

  // Evict the active image from memory to free up resources.
  Future<void> _evictActiveImage() async {
    final imageProvider = _activeImageProvider;
    _activeImageProvider = null;
    _imagePath = null;
    if (imageProvider != null) {
      await imageProvider.evict();
    }
  }

  // Widget to display the app
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scaffoldMessengerKey: _scaffoldMessengerKey,
      title: 'BCM Media Player Demo',
      theme: ThemeData(scaffoldBackgroundColor: Colors.black),
      home: Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            const canvasWidth = 1920.0;
            const canvasHeight = 1080.0;
            final scale = math.min(
              constraints.maxWidth / canvasWidth,
              constraints.maxHeight / canvasHeight,
            );

            // Activity Monitor:
            // // Checks if any activity occured
            // // (Mouse movement; tap; up, down, left, right)
            return ActivityMonitor(
              nextPlaylistButtonFocusNode: _nextPlaylistButtonFocusNode,
              settingsButtonFocusNode: _settingsButtonFocusNode,
              fullScreenButtonFocusNode: _fullScreenButtonFocusNode,
              isSettingsOpen: _showSettings,
              closeFullScreen: () => fullScreenMonitor.setFullScreen(false),
              onVisibilityChanged: (visible) {
                if (_showButtons == visible) return;
                setState(() {
                  _showButtons = visible;
                });
              },
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Check if there's frame coordinates.
                  // // If there is build frame and put media inside frame.
                  // // If there isn't just build media.
                  if (x1 != null)
                    Center(
                      child: SizedBox(
                        width: canvasWidth * scale,
                        height: canvasHeight * scale,
                        child: Stack(
                          children: [
                            _buildMediaFrame(),
                            Positioned(
                              left: x1! * scale,
                              top: y1! * scale,
                              width: (x2! - x1!) * scale,
                              height: (y2! - y1!) * scale,
                              child: ClipRect(
                                child: _buildMedia((y2! - y1!) * scale),
                              ),
                            ),
                            // If it's a 'BCM' frame (from templates)
                            //  build another frame on top for rounded corners
                            if (creationType == 'bcm') _buildMediaFrame(),
                            // Check if there's any ticker positions in frame
                            // // If there are 2: place 2 on those positions
                            // // If there is 1: place 1 in frame position and 2 ontop of media
                            // // If there are none: place both in media
                            if (frameTickerPositions.isNotEmpty)
                              for (var fPos in frameTickerPositions)
                              // Main position (usually bottom)
                                if (fPos.index == 1)
                                  Positioned(
                                    key: ValueKey(fPos.index),
                                    left: fPos.x1 * scale,
                                    top: fPos.y1 * scale,
                                    width: (fPos.x2 - fPos.x1) * scale,
                                    height: (fPos.y2 - fPos.y1) * scale,
                                    child: ClipRect(
                                      child: _buildTickers(
                                        (fPos.y2 - fPos.y1) * scale,
                                        tickerMain,
                                        key: _tickerKeyFor(fPos.index),
                                        inFrame: true,
                                        fontSize: fPos.fontSize!,
                                        fontColor: fPos.fontColor,
                                      ),
                                    ),
                                  )
                              // Secondary position (usually top)
                                else
                                  Positioned(
                                    key: ValueKey(fPos.index),
                                    left: fPos.x1 * scale,
                                    top: fPos.y1 * scale,
                                    width: (fPos.x2 - fPos.x1) * scale,
                                    height: (fPos.y2 - fPos.y1) * scale,
                                    child: ClipRect(
                                      child: _buildTickers(
                                        (fPos.y2 - fPos.y1) * scale,
                                        tickerSecondary,
                                        key: _tickerKeyFor(fPos.index),
                                        inFrame: true,
                                        fontSize: fPos.fontSize!,
                                        fontColor: fPos.fontColor,
                                      ),
                                    ),
                                  ),
                          ],
                        ),
                      ),
                    )
                  // Build media normally if there's no tickers
                  else
                    Center(child: _buildMedia(canvasHeight * scale)),

                  // Show Buttons layout when _shoButtons is true
                  //  (set to true by ActivityMonitor)
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (child, animation) {
                      return FadeTransition(opacity: animation, child: child);
                    },
                    child: _showButtons ? _buildButtonShowcase() : null,
                  ),

                  // Show Settings screen when _showSettings is true
                  //  (set to true by clickon on Settings button)
                  if (_showSettings)
                    FloatingSettingsBox(
                      // When connected: 
                      //  prepare media to create list of items and show them
                      onConnected: (onProgress) async {
                        await _prepareMedia(
                          startChangeChecks: true,
                          onDownloadProgress: onProgress,
                        );
                        final error = _preloadError;
                        if (error != null) {
                          throw error;
                        }
                      },
                      // When disconnected:
                      //  delete all media saved and in lists, stop all timers.
                      onDisconnected: () => _onDisconnect(),
                      // Close this box
                      onCloseSettings: () {
                        setState(() {
                          _showSettings = false;
                        });
                      },
                      // Try and connect to system to see if it exists.
                      tryConnect: (String systemId) async {
                        if(_hasNetworkConnection == false) {
                          throw StateError('No internet connection');
                        }
                        return await _apiCall.tryConnect(systemId);
                      },
                    ),
                  
                  // Show no internet connection (Later place this in buttonshowcase)
                  if (_hasNetworkConnection == false)
                    Align(
                      alignment: Alignment.topLeft,
                      child: Stack(
                        alignment: Alignment.topLeft,
                        children: [
                          // White silhouette behind the original transparent image
                          Transform.translate(
                            offset: const Offset(-2.5, -2.5),
                            child: ColorFiltered(
                              colorFilter: const ColorFilter.mode(
                                Colors.black,
                                BlendMode.srcIn,
                              ),
                              child: Image.asset(
                                'assets/no-internet.png',
                                width: 85,
                              ),
                            ),
                          ),

                          Image.asset(
                            'assets/no-internet.png',
                            width: 80,
                            color: Colors.red,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // Build the actual media
  // Build the tickers on top of media
  Widget _buildMedia(double mediaHeight) {
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        _buildMediaContent(mediaHeight),
        if (frameTickerPositions.isEmpty) ...[
          Positioned(
            key: ValueKey(1),
            left: 0,
            right: 0,
            bottom: -5,
            child: _buildTickers(
              mediaHeight,
              tickerMain,
              key: _tickerKeyFor(1),
            ),
          ),
          Positioned(
            key: ValueKey(0),
            left: 0,
            right: 0,
            top: 0,
            child: _buildTickers(
              mediaHeight,
              tickerSecondary,
              key: _tickerKeyFor(2),
            ),
          ),
        ] else if (frameTickerPositions.length == 1 &&
            tickerSecondary.isNotEmpty)
          Positioned(
            key: ValueKey(0),
            left: 0,
            right: 0,
            bottom: 5,
            child: _buildTickers(
              mediaHeight,
              tickerSecondary,
              key: _tickerKeyFor(
                frameTickerPositions.single.index == 1 ? 2 : -1,
              ),
            ),
          ),
      ],
    );
  }

  // Widget to show the media
  // // Image loading using Image.network on web
  // //  and Image.file on app
  // // Video loading using Videoplayer and controller
  // // Loading screen while media gets downloaded
  Widget _buildMediaContent(double mediaHeight) {
    ScreenError? screenError;

    if (_isPreparingMedia) {
      return const CircularProgressIndicator();
    }

    // Show any error if there is one
    if (_preloadError != null) {
      final media = _currentMedia;
      final localPath = media?.localPath;
      if (!kIsWeb &&
          media != null &&
          localPath != null &&
          File(localPath).existsSync()) {
        return Image.file(
          File(localPath),
          fit: BoxFit.contain,
          height: double.infinity,
          width: double.infinity,
        );
      }

      switch (_preloadError!.statusCode) {
        case 403:
          _scheduleCriticalErrorHandling(_preloadError!);
          screenError = ScreenError(
            403, 
            'Another screen is already connected to the BCM Media Control Center (MCC) with the current code.', 
            'Open settings to setup a new connection'
          );
          break;
        case 404:
          _scheduleCriticalErrorHandling(_preloadError!);
          screenError = ScreenError(
            404, 
            'Unable to connect with the BCM Media Control Center (MCC)', 
            'Open settings to setup a new connection'
          );
          break;
        case 408:
          if (_mediaLinks.isEmpty) {
            screenError = ScreenError(
              408, 
              'Unable to retrieve content from the BCM Media Control Center (MCC)', 
              'No content to show'
            );
          }
          break;
        case 480:
          if (_mediaLinks.isEmpty) {
            screenError = ScreenError(
              480, 
              'Unable to refresh.\nPlease check internet connection', 
              'No content to show'
            );
          }
          break;
        case 500:
          if (_mediaLinks.isEmpty) {
            screenError = ScreenError(
              500, 
              'Unable to retrieve content from the BCM Media Control Center (MCC)', 
              'No content to show'
            );
          }
          break;
        case 600:
          screenError = ScreenError(
            600, 
            'Not connected with BCM Media Control Center (MCC)', 
            'Please connect this screen with your environment of the MCC'
          );
          break;
        default:
          screenError = ScreenError(
            0, 
            'No content available', 
            ''
          );
      }
    
      if (screenError != null) {
        return _buildScreenError(screenError, mediaHeight);
      }
    }

    // If there's a video error, skip media and display the error temporarily.
    if (_videoError != null) {
      _skipMedia();
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Could not load video:\n$_videoError\n$_videoPath',
          textAlign: TextAlign.center,
        ),
      );
    }

    // If there's an image error, skip media and display the error temporarily.
    if (_imageError != null) {
      _skipMedia();

      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Could not load image:\n$_imageError',
          textAlign: TextAlign.center,
        ),
      );
    }

    // Placeholder if no media available
    if (_mediaLinks.isEmpty) {
      screenError = ScreenError(
        0, 
        'No content available at current moment.', 
        ''
      );

      return _buildScreenError(screenError, mediaHeight);
    }

    final media = _currentMedia!;

    Widget child;

    // Return Image on web
    // Return Image File on web
    if (media.type == 'image') {
      if (kIsWeb) {
        child = _imagePath == null
            ? const CircularProgressIndicator()
            : Image(
                image: _activeImageProvider!,
                fit: BoxFit.contain,
                height: double.infinity,
                width: double.infinity,
                errorBuilder: (context, error, stackTrace) {
                  _handleMediaImageError(media, error);
                  return const SizedBox.shrink();
                },
              );
      } else {
        child = _imagePath == null
            ? const CircularProgressIndicator()
            : Image.file(
                File(_imagePath!),
                fit: BoxFit.contain,
                height: double.infinity,
                width: double.infinity,
                errorBuilder: (context, error, stackTrace) {
                  _handleMediaImageError(media, error);
                  return const SizedBox.shrink();
                },
              );
      }
    } else {
      // Return Video if its not an image
      return _controller?.value.isInitialized ?? false
          ? AspectRatio(
              aspectRatio: _controller!.value.aspectRatio,
              child: VideoPlayer(_controller!),
            )
          : const CircularProgressIndicator();
    }

    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 1000),
        switchInCurve: Curves.easeInOut,
        switchOutCurve: Curves.easeInOut,
        transitionBuilder: (child, animation) {
          return FadeTransition(
            opacity: animation,
            child: child,
          );
        },
        child: SizedBox.expand(
          key: ValueKey(_currentLinkIndex),
          child: child,
        ),
      ),
    );

    // // Return Image on web
    // // Return Image File when not on web
    // if (media.type == 'image') {
    //   if (kIsWeb) {
    //     return _imagePath == null
    //         ? const CircularProgressIndicator()
    //         : Image(
    //             image: _activeImageProvider!,
    //             fit: BoxFit.contain,
    //             height: double.infinity,
    //             width: double.infinity,
    //             errorBuilder: (context, error, stackTrace) {
    //               _handleMediaImageError(media, error);
    //               return const SizedBox.shrink();
    //             },
    //           );
    //   }
    //   return _imagePath == null
    //       ? const CircularProgressIndicator()
    //       : Image.file(
    //           File(_imagePath!),
    //           fit: BoxFit.contain,
    //           height: double.infinity,
    //           width: double.infinity,
    //           errorBuilder: (context, error, stackTrace) {
    //             _handleMediaImageError(media, error);
    //             return const SizedBox.shrink();
    //           },
    //         );
    // }

    // // Return Video if its not an image
    // return _controller?.value.isInitialized ?? false
    //     ? AspectRatio(
    //         aspectRatio: _controller!.value.aspectRatio,
    //         child: VideoPlayer(_controller!),
    //       )
    //     : const CircularProgressIndicator();
  }

  // Widget to show errors
  // // 403 & 404 : Stop playing media, show error
  // // 500 & No internet error (480) : Continue playing media. If no content show error.
  // // No connection (600) : Show error
  // // No content to show (0) : Show error
  Widget _buildScreenError(ScreenError screenError, double mediaHeight) {
    return SizedBox(
      width: 500/ mediaHeight * 1000,
      height: 500 / mediaHeight * 1000,
      // decoration: BoxDecoration(border: Border.all()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Image.asset(
                  'assets/placeholder-logo.png',
                  width: mediaHeight,
                  // height: mediaHeight/4,
                ),
                Text( // Error message
                  // Message
                  '${screenError.message}',
                  style: TextStyle(
                    color: Color.fromARGB(255, 255, 98, 0),
                    fontWeight: FontWeight(1000),
                    fontSize: mediaHeight / 20,
                  ),
                  textAlign: TextAlign.center,
                ),
                Text(''),
                Text( // Instructions message
                  // Message
                  '${screenError.instructions}',
                  style: TextStyle(
                    color: Color.fromARGB(255, 255, 133, 57),
                    fontWeight: FontWeight(1000),
                    fontSize: mediaHeight / 30,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          if(screenError.statusCode != 0)
            Align( // Status code
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Error ${screenError.statusCode}',
                  style: TextStyle(
                    color: Colors.grey, 
                    fontSize: mediaHeight / 30
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Handle media image error if there is an error.
  // Schedules task before other Async tasks
  void _handleMediaImageError(MediaLink media, Object error) {
    if (!identical(_currentMedia, media) || _imageError != null) return;
    scheduleMicrotask(() {
      if (!mounted || !identical(_currentMedia, media) || _imageError != null) {
        return;
      }
      setState(() {
        _imageError = error.toString();
      });
    });
  }

  // Check for preload error
  // // 403 or 404: Stop media immediately
  // // 500, No Content or No Internet: If empty show error otherwise keep playing
  // // Not connected to system: show error
  bool _checkForPreloadError() {
    switch (_preloadError?.statusCode) {
      case 403 || 404:
        _scheduleCriticalErrorHandling(_preloadError!);
        return true;
      case 408 || 480 || 500:
        if (_mediaLinks.isEmpty) {
          return true;
        }
        return false;
      case 600:
        return true;
      default:
        return true;
    }
  }

  // Build frames
  // // Image.network on web
  // // Image.file when not on web
  Widget _buildMediaFrame() {
    if (_isPreparingMedia) {
      return const CircularProgressIndicator();
    }
    if (_preloadError != null && _checkForPreloadError()) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Could not download media:\n$_preloadError',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white),
        ),
      );
    }

    if (_frameLinks.isEmpty) {
      return Padding(padding: const EdgeInsets.all(24));
    }

    final media = _currentMediaFrame!;

    if (kIsWeb) {
      return Image.network(
        media.link,
        fit: BoxFit.contain,
        height: double.infinity,
        width: double.infinity,
        errorBuilder: (context, error, stackTrace) {
          _handleFrameError(media, error);
          return const SizedBox.shrink();
        },
      );
    }
    return _framePath == null
        ? const CircularProgressIndicator()
        : Image.file(
            File(_framePath!),
            fit: BoxFit.contain,
            height: double.infinity,
            width: double.infinity,
            errorBuilder: (context, error, stackTrace) {
              _handleFrameError(media, error);
              return const SizedBox.shrink();
            },
          );
  }

  // Build tickers
  Widget _buildTickers(
    double mediaHeight,
    List<String> tickerString, {
    Key? key,
    // ignore: non_constant_identifier_names
    bool LtoR = false,
    bool inFrame = false,
    int fontSize = 0,
    Color? fontColor = Colors.white,
  }) {
    final percent = 0.10;
    double fontSizeInternal = mediaHeight * percent;
    if (fontSize != 0) {
      fontSizeInternal = fontSize.toDouble() * (mediaHeight * 0.01);
    }

    bool border = true;
    Color textColor = Colors.white;
    Color borderColor = Colors.black;
    if (fontColor != null && fontColor != Colors.white) {
      border = false;
      textColor = fontColor;
    }

    final borderWidth = fontSizeInternal * 0.12;
    final tickerSpeed = 1 * fontSizeInternal;

    // Custom ticker made for this program
    // Can be fully changed
    return CustomTicker(
      key: key,
      tickerString,
      tickerSpeed: tickerSpeed,
      tickerFontSize: fontSizeInternal,
      tickerSymbol: '•',
      leftToRight: LtoR,
      border: border,
      borderColor: borderColor,
      borderWidth: borderWidth,
      textColor: textColor,
    );
  }

  // Build the screen to show all buttons
  // // Shows container top and bottom with black gradient to mimmick video players
  // // Builds Next Playlist button
  // // Builds Settings button
  Widget _buildButtonShowcase() {
    Color gradientColor = Colors.black;
    Color buttonColor = Colors.deepOrange;
    Color buttonHoverColor = Colors.deepOrangeAccent;

    return Stack(
      children: [
        Container(
          // Gradient Top
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              // end: Alignment(0, 1),
              colors: <Color>[
                gradientColor,
                Color.fromARGB(0, 0, 0, 0),
                Color.fromARGB(0, 0, 0, 0),
                Color.fromARGB(0, 0, 0, 0),
              ], // Gradient from https://learnui.design/tools/gradient-generator.html
            ),
          ),
        ),
        Container(
          // Gradient Bottom
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: <Color>[
                gradientColor,
                Color.fromARGB(0, 0, 0, 0),
                Color.fromARGB(0, 0, 0, 0),
                Color.fromARGB(0, 0, 0, 0),
              ], // Gradient from https://learnui.design/tools/gradient-generator.html
            ),
          ),
        ),

        Positioned(
          right: 16,
          bottom: 16,
          child: _buildNextPlaylistButton(buttonColor, buttonHoverColor),
        ),
        Positioned(
          right: 16,
          top: 16,
          child: _buildSettingsButton(buttonColor, buttonHoverColor),
        ),
        if (fullScreenMonitor.canFullScreen)
          Positioned(
            left: 16,
            top: 16,
            child: _buildFullScreenButton(Colors.transparent, Color.fromARGB(100, 100, 100, 100)),
          ),
      ],
    );
  }

  // Button to re-ask API data for testing
  Widget _buildNextPlaylistButton(Color buttonColor, Color hoverColor) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (child, animation) => ScaleTransition(
        scale: animation,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isNextPlaylistButtonHovered = true),
        onExit: (_) => setState(() => _isNextPlaylistButtonHovered = false),
        child: FloatingActionButton.extended(
          key: const ValueKey('next-playlist-button'),
          focusNode: _nextPlaylistButtonFocusNode,
          backgroundColor: buttonColor,
          focusColor: hoverColor,
          hoverColor: hoverColor,
          shape: RoundedRectangleBorder(
            side: BorderSide(
              width: 3,
              color:
                  _isNextPlaylistButtonHovered ||
                      _nextPlaylistButtonFocusNode.hasFocus
                  ? Colors.white
                  : Colors.transparent,
            ),
            borderRadius: BorderRadiusGeometry.circular(10),
          ),
          foregroundColor: Colors.white,
          elevation: 0,
          onPressed: () async {
            if (_isPreparingMedia) return;

            if (_mediaLinks.isEmpty) {
              setState(() {
                _preloadError = null;
              });

              await _getDownloadProgress(checkPayload: true);
            } else {
              setState(() {
                _checkPayload = true;
              });
            }
          },
          icon: const Icon(Icons.play_arrow),
          label: const Text('Refresh'),
        ),
      ),
    );
  }

  // Button to open Floating Settings Box
  Widget _buildSettingsButton(Color buttonColor, Color hoverColor) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (child, animation) => ScaleTransition(
        scale: animation,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isSettingsButtonHovered = true),
        onExit: (_) => setState(() => _isSettingsButtonHovered = false),
        child: FloatingActionButton.extended(
          key: const ValueKey('settings-button'),
          focusNode: _settingsButtonFocusNode,
          backgroundColor: buttonColor,
          focusColor: hoverColor,
          hoverColor: hoverColor,
          shape: RoundedRectangleBorder(
            side: BorderSide(
              width: 3,
              color:
                  _isSettingsButtonHovered || _settingsButtonFocusNode.hasFocus
                  ? Colors.white
                  : Colors.transparent,
            ),
            borderRadius: BorderRadiusGeometry.circular(10),
          ),
          foregroundColor: Colors.white,
          elevation: 0,
          onPressed: () {
            setState(() {
              _showSettings = true;
            });
          },
          icon: const Icon(Icons.play_arrow),
          label: const Text('Settings'),
        ),
      ),
    );
  }

  // Button that sets screen to Full Screen or not
  Widget _buildFullScreenButton(Color buttonColor, Color hoverColor) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (child, animation) => ScaleTransition(
        scale: animation,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isFullScreenButtonHovered = true),
        onExit: (_) => setState(() => _isFullScreenButtonHovered = false),
        child: FloatingActionButton.extended(
          key: const ValueKey('full-screen-button'),
          focusNode: _fullScreenButtonFocusNode,
          backgroundColor: buttonColor,
          focusColor: hoverColor,
          hoverColor: hoverColor,
          shape: RoundedRectangleBorder(
            side: BorderSide(
              width: 3,
              color:
                  _isFullScreenButtonHovered ||
                      _fullScreenButtonFocusNode.hasFocus
                  ? Colors.white
                  : Color.fromARGB(100, 100, 100, 100),
            ),
            borderRadius: BorderRadiusGeometry.circular(10),
          ),
          foregroundColor: Colors.white,
          elevation: 0,
          onPressed: () {
            fullScreenMonitor.toggleFullScreen();
          },
          // icon: const Icon(Icons.crop_free),
          label: fullScreenMonitor.getIsFullScreen() ? const Icon(Icons.fullscreen_exit) : const Icon(Icons.fullscreen),
        ),
      ),
    );
  }

  // Restart Timers after app has been to background.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Restart the periodic timer.
      _startChangeChecks();

      // Continue playing video
      setState(() {
        if(_controller != null && _controller!.value.isInitialized) {
          _controller!.play();
        }
      });
    }
  }

  // Dispose of the controller and cancel the timer when the widget is disposed.
  @override
  void dispose() {
    _imageTimer?.cancel();
    _frameTimer?.cancel();
    _reloadTimer?.cancel();
    _nextPlaylistButtonFocusNode.removeListener(_handleButtonFocusChange);
    _settingsButtonFocusNode.removeListener(_handleButtonFocusChange);
    _fullScreenButtonFocusNode.removeListener(_handleButtonFocusChange);
    _nextPlaylistButtonFocusNode.dispose();
    _settingsButtonFocusNode.dispose();
    _fullScreenButtonFocusNode.dispose();
    unawaited(_connectivitySubscription?.cancel());
    _scheduleCheckTimer?.cancel();
    _payloadCheckTimer?.cancel();
    _tickerCheckTimer?.cancel();
    var controller = _controller;
    unawaited(() async {
      await controller?.dispose();
      controller = null;
      await _evictActiveImage();
    }());
    unawaited(WakelockPlus.disable());
    super.dispose();
  }
}
