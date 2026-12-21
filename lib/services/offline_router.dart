import 'offline_router_base.dart';
import 'offline_router_stub.dart'
    if (dart.library.io) 'offline_router_native.dart';

export 'offline_router_base.dart';

/// The offline router for this platform.
OfflineRouter createOfflineRouter() => createPlatformOfflineRouter();

/// One shared offline router, so the road graph is loaded once per app run.
final OfflineRouter offlineRouterInstance = createOfflineRouter();
