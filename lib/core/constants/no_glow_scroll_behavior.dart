import 'package:flutter/material.dart';

class NoGlowScrollBehavior extends ScrollBehavior {
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    // Removes the blue glow/stretch on Android
    return child;
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    // Use clamping (no bounce/stretch) across platforms
    return const ClampingScrollPhysics();
  }
}
