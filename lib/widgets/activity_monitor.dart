import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_video_test/widgets/full_screen_monitor.dart';

class ActivityMonitor extends StatefulWidget {
  const ActivityMonitor({
    super.key, 
    required this.child,
    required this.onVisibilityChanged,
    required this.nextPlaylistButtonFocusNode,
    required this.settingsButtonFocusNode,
    required this.fullScreenButtonFocusNode,
    required this.isSettingsOpen,
    required this.closeFullScreen,
  });

  final Widget child;
  final ValueChanged<bool> onVisibilityChanged;
  final FocusNode nextPlaylistButtonFocusNode;
  final FocusNode settingsButtonFocusNode;
  final FocusNode fullScreenButtonFocusNode;
  final bool isSettingsOpen;
  final VoidCallback closeFullScreen;

  @override
  State<ActivityMonitor> createState() => _ActivityMonitorState();
}

class _ActivityMonitorState extends State<ActivityMonitor> {
  Timer? _showSettingsTimer;

  bool _buttonsVisible = true;

  void _setButtonsVisible(bool visible) {
    if (_buttonsVisible == visible) return;

    setState(() {
      _buttonsVisible = visible;
    });
    widget.onVisibilityChanged(visible);
  }

  // Update activity
  // // If settings is open stop timer
  // //   else start timer
  // // Set buttons as visible
  void _updateActivity() {
    if(widget.isSettingsOpen) {
      _stopIdleTimer();
    } else {
      _startIdleTimer();
    }
    _setButtonsVisible(true);
  }

  // Start idle timer (default 6 seconds)
  // // After idle timer ended hide settings screen.
  void _startIdleTimer() {
    _showSettingsTimer?.cancel();
    _showSettingsTimer = Timer(const Duration(seconds: 6), () { // 6 seconds
      if (!mounted) return;
      _setButtonsVisible(false);
    });
  }

  // Start idle timer with faster time (default 3.5 seconds)
  // // After idle timer ended hide settings screen.
  void _startFastTimer() {
    _showSettingsTimer?.cancel();
    _showSettingsTimer = Timer(const Duration(milliseconds: 3500), () { // 3.5 seconds
      if(!mounted) return;
      _setButtonsVisible(false);
    });
  }

  // Cancel idle timer
  void _stopIdleTimer() {
    _showSettingsTimer?.cancel();
  }

  void _exitFullScreen() {
    widget.closeFullScreen();
  }

  @override
  void initState() {
    super.initState();
    _startIdleTimer();
  }

  @override
  void didUpdateWidget(covariant ActivityMonitor oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.isSettingsOpen != oldWidget.isSettingsOpen) {
      if (widget.isSettingsOpen) {
        _stopIdleTimer();
      } else {
        _startFastTimer();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (widget.isSettingsOpen) return KeyEventResult.ignored;

        if (event.logicalKey == LogicalKeyboardKey.select) {
          if (event is KeyDownEvent || event is KeyRepeatEvent) {
            final wasHidden = !_buttonsVisible;
            _updateActivity();

            if (wasHidden) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                widget.settingsButtonFocusNode.requestFocus();
              }
            });
          }
          }
          return KeyEventResult.ignored;
        }

        final isArrowKey =
            event.logicalKey == LogicalKeyboardKey.arrowUp ||
            event.logicalKey == LogicalKeyboardKey.arrowDown ||
            event.logicalKey == LogicalKeyboardKey.arrowLeft ||
            event.logicalKey == LogicalKeyboardKey.arrowRight;
        if (isArrowKey &&
            (event is KeyDownEvent || event is KeyRepeatEvent)) {
          final wasHidden = !_buttonsVisible;
          _updateActivity();
          if (wasHidden) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                widget.settingsButtonFocusNode.requestFocus();
              }
            });
          } else if (widget.settingsButtonFocusNode.hasFocus) {
            if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              widget.nextPlaylistButtonFocusNode.requestFocus();
            } else
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              widget.fullScreenButtonFocusNode.requestFocus();
            }
          } else if (widget.nextPlaylistButtonFocusNode.hasFocus &&
              event.logicalKey == LogicalKeyboardKey.arrowUp) {
            widget.settingsButtonFocusNode.requestFocus();
          } else if (widget.fullScreenButtonFocusNode.hasFocus &&
              event.logicalKey == LogicalKeyboardKey.arrowRight) {
            widget.settingsButtonFocusNode.requestFocus();
          } else if (!widget.settingsButtonFocusNode.hasFocus &&
              !widget.nextPlaylistButtonFocusNode.hasFocus) {
            if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              widget.nextPlaylistButtonFocusNode.requestFocus();
            } else {
              widget.settingsButtonFocusNode.requestFocus();
            }
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        }

        final isExitFullScreenKey = 
            event.logicalKey == LogicalKeyboardKey.abort ||
            event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.exit;

        if (isExitFullScreenKey &&
            (event is KeyDownEvent || event is KeyRepeatEvent)) {
          _exitFullScreen();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        cursor: _buttonsVisible ? SystemMouseCursors.basic : SystemMouseCursors.none,
        onHover: (event) => _updateActivity(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => _updateActivity(),
          child: widget.child
        )
      )
    );
  }

  @override
  void dispose() {
    _showSettingsTimer?.cancel();
    super.dispose();
  }
}