// Picks the platform implementation of [BuckDatabase].
//
// sqflite has no web build, so the native implementation is exported on
// Android/iOS and the shared_preferences one on the web.

import 'database_interface.dart';
import 'database_native.dart'
    if (dart.library.js_interop) 'database_web.dart';

export 'database_interface.dart';
export 'database_native.dart'
    if (dart.library.js_interop) 'database_web.dart';

bool _wired = false;

/// The app-wide database instance, opened once by AppData. The first access
/// wires the platform factory into the interface.
BuckDatabase get database {
  if (!_wired) {
    BuckDatabase.factory = createDatabase;
    _wired = true;
  }
  return BuckDatabase.instance;
}
