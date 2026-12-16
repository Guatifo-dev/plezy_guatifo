import 'package:flutter/material.dart';

import 'focus_theme.dart';
import 'focusable_wrapper.dart';
import 'input_mode_tracker.dart';

class FocusableButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onPressed;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Navigation callbacks for explicit focus control (e.g. horizontal button rows).
  final VoidCallback? onNavigateUp;
  final VoidCallback? onNavigateDown;
  final VoidCallback? onNavigateLeft;
  final VoidCallback? onNavigateRight;
  final VoidCallback? onBack;

  /// Whether to scroll the widget into view when focused.
  final bool autoScroll;

  /// Whether to use background color instead of border for focus indicator.
  final bool useBackgroundFocus;
  final ValueChanged<bool>? onFocusChange;
  final double focusBorderRadius;
  final double focusScale;
  final Color? focusColor;
  final bool useFocusGlow;

  const FocusableButton({
    super.key,
    required this.child,
    this.onPressed,
    this.autofocus = false,
    this.focusNode,
    this.onNavigateUp,
    this.onNavigateDown,
    this.onNavigateLeft,
    this.onNavigateRight,
    this.onBack,
    this.autoScroll = true,
    this.useBackgroundFocus = false,\n    this.onFocusChange,\n    this.focusBorderRadius = 100,\n    this.focusScale = 1.02,\n    this.focusColor,\n    this.useFocusGlow = false,
  });

  @override
  State<FocusableButton> createState() => _FocusableButtonState();
}

class _FocusableButtonState extends State<FocusableButton> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final isKeyboard = InputModeTracker.isKeyboardMode(context);
    final showFocus = _isFocused && isKeyboard;
    final duration = FocusTheme.getAnimationDuration(context);
    final enabled = widget.onPressed != null;
    final opacity = isKeyboard && !_isFocused ? 0.6 : 1.0;

    return FocusableWrapper(
      autofocus: widget.autofocus && enabled,
      focusNode: widget.focusNode,
      canRequestFocus: enabled,
      disableScale: true,
      borderRadius: widget.focusBorderRadius,
      useBackgroundFocus: widget.useBackgroundFocus,\n      focusColor: widget.focusColor,\n      focusScale: widget.focusScale,\n      useFocusGlow: widget.useFocusGlow,
      descendantsAreFocusable: false,
      onFocusChange: (f) { setState(() => _isFocused = f); widget.onFocusChange?.call(f); },
      autoScroll: widget.autoScroll,
      onSelect: widget.onPressed,
      onNavigateUp: widget.onNavigateUp,
      onNavigateDown: widget.onNavigateDown,
      onNavigateLeft: widget.onNavigateLeft,
      onNavigateRight: widget.onNavigateRight,
      onBack: widget.onBack,
      child: AnimatedOpacity(opacity: showFocus ? 1.0 : opacity, duration: duration, child: widget.child),
    );
  }
}
