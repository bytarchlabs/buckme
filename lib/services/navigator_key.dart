// The app's root navigator key.
//
// Lives outside main.dart so host services (extension navigation, background
// update dialogs) can reach the navigator without importing the whole app
// entrypoint, which would create an import cycle.

import 'package:flutter/material.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
