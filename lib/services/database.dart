// Picks the platform implementation of [BuckDatabase].
//
// sqflite has no web build, so the native implementation is exported on
// Android/iOS and the shared_preferences one on the web.

import 'database_interface.dart';

export 'database_interface.dart';
export 'database_native.dart'
    if (dart.library.js_interop) 'database_web.dart';

/// The app-wide database instance, opened once by AppData.
BuckDatabase? _instance;

BuckDatabase get database => _instance ??= createDatabase();
