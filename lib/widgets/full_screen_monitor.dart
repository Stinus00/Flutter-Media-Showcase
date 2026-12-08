import 'package:flutter/foundation.dart';
import 'package:universal_html/universal_html.dart' hide Window;
import 'package:window_manager/window_manager.dart';

class FullScreenMonitor {

  Window? window;
  bool _canFullScreen = false;

  bool get canFullScreen => _canFullScreen;

  void init() {
    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux)) {
      window = WindowManager.instance.getCurrent()!;
      _canFullScreen = true;
    }

    // UNCOMMENT THIS TO ACTIVATE FULLSCREEN BUTTON FOR WEB
    // if(kIsWeb) {
    //   _canFullScreen = true;
    // }
  }

  void setFullScreen(bool fullscreen) {
    if(_canFullScreen) {
      if(kIsWeb) {
        if(fullscreen) document.documentElement!.requestFullscreen();
        if(fullscreen == false) document.exitFullscreen();
      } else if(window != null){
        window?.isFullScreen = fullscreen;
      }
    }
  }

  bool getIsFullScreen() {
    if(kIsWeb) {
      return document.fullscreenElement != null;
    } else {
      return window?.isFullScreen ?? false;
    }
  }

  void toggleFullScreen() {
    if(_canFullScreen) {
      if(kIsWeb) {
        if(document.fullscreenElement != null) {
          document.exitFullscreen();
        } else {
          document.documentElement!.requestFullscreen();
        }
      } else if(window != null) {
        final fullscreen = window!.isFullScreen;
        final opposite = !fullscreen;

        window!.isFullScreen = opposite;
      }
    }
  }
}