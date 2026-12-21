/// The routing source the user picked in Settings, shared between the
/// settings screen (which writes it) and the route services (which read it)
/// without needing a BuildContext.
class RoutingModeHolder {
  /// True = route on the phone's road graph, false = online OSRM.
  bool offline = false;
}

/// Single instance read by [RoutingService] and written by `AppData`.
final RoutingModeHolder routingModeHolder = RoutingModeHolder();
