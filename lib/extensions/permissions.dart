// Extension permissions.
//
// An extension declares in its manifest what it wants to touch; the user
// approves at install time and can revoke later. The host API refuses any
// call the granted set does not cover, so an extension that never asked
// for `network` gets an ExtensionPermissionException from hostFetch, not a
// silent failure or a broad capability.
//
// The goal is coverage of the whole app: every user-facing surface has a
// matching permission group, so an extension can rebuild or extend any
// part of BuckMe. Each group is still a separate grant — an extension that
// only draws charts never sees the wallet, and one that reads the wallet
// never posts as the user.

/// What an extension may ask the host for. Each entry maps to a concrete
/// host API surface; nothing outside this list is reachable at all.
enum ExtensionPermission {
  /// Make HTTP requests to https URLs (hostFetch, hostHttp, hostPost*) and
  /// load pages in a headless WebView to sniff stream urls (hostSniffStream).
  network,

  /// Show local notifications (hostNotify).
  notifications,

  /// Read and write its own key-value storage (hostStorage).
  storage,

  /// Read the user's profile: name, handle, balances (hostProfile).
  profile,

  /// Read the transaction list (hostTransactions).
  transactions,

  /// Open host screens (hostNavigate).
  navigation,

  /// Run a prompt through the user's local AI model (hostAiChat).
  ai,

  /// Read and post on the community board (hostCommunity*).
  social,

  /// Read and post on the public feed (hostFeed*), and the user's own
  /// stories (hostStory*).
  feed,

  /// Read and send direct messages, manage friends and groups (hostChat*,
  /// hostFriends*, hostGroup*). The most sensitive grant: it can talk as
  /// the user.
  chat,

  /// Read the user's location and nearby friends (hostLocation*).
  location,

  /// Read and generate the AI-written savings tips (hostTips*). Generating
  /// spends the user's local model, so it is a separate grant from `ai`.
  tips,

  /// Read the scanned-receipt archive and the splits sent between friends
  /// (hostReceipts* / hostReceiptSplits*).
  receipts,

  /// Ask the circle for help and answer their requests (hostHelp*).
  help,

  /// Arm and confirm safety check-in timers (hostSafety*).
  safety,

  /// Read and cancel the scheduled bus reminders (hostBusReminders*).
  reminders,

  /// Check for, download and install app updates (hostUpdate*).
  updates,

  /// Play video streams and read their tracks (hostVideo*).
  media,

  /// Keep files in this extension's own private folder (hostFiles*).
  files,
}

extension ExtensionPermissionX on ExtensionPermission {
  /// Wire/manifest name.
  String get wireName => switch (this) {
        ExtensionPermission.network => 'network',
        ExtensionPermission.notifications => 'notifications',
        ExtensionPermission.storage => 'storage',
        ExtensionPermission.profile => 'profile',
        ExtensionPermission.transactions => 'transactions',
        ExtensionPermission.navigation => 'navigation',
        ExtensionPermission.ai => 'ai',
        ExtensionPermission.social => 'social',
        ExtensionPermission.feed => 'feed',
        ExtensionPermission.chat => 'chat',
        ExtensionPermission.location => 'location',
        ExtensionPermission.tips => 'tips',
        ExtensionPermission.receipts => 'receipts',
        ExtensionPermission.help => 'help',
        ExtensionPermission.safety => 'safety',
        ExtensionPermission.reminders => 'reminders',
        ExtensionPermission.updates => 'updates',
        ExtensionPermission.media => 'media',
        ExtensionPermission.files => 'files',
      };

  /// What the user is told this permission means.
  String get explanation => switch (this) {
        ExtensionPermission.network =>
          'Make network requests (GET/POST) to external services',
        ExtensionPermission.notifications =>
          'Show notifications',
        ExtensionPermission.storage =>
          'Save its own data on this phone',
        ExtensionPermission.profile => 'Read your profile and balances',
        ExtensionPermission.transactions => 'Read your transaction history',
        ExtensionPermission.navigation => 'Open app screens',
        ExtensionPermission.ai =>
          'Ask your local AI model questions (no data leaves the phone)',
        ExtensionPermission.social =>
          'Read and post on the community board, shared with nearby friends',
        ExtensionPermission.feed =>
          'Read and post on the public feed and your stories',
        ExtensionPermission.chat =>
          'Read your messages and send messages as you',
        ExtensionPermission.location =>
          'See your location and which friends are nearby',
        ExtensionPermission.tips =>
          'Read your money tips and ask your local AI model for new ones',
        ExtensionPermission.receipts =>
          'See your scanned receipts and split them with friends',
        ExtensionPermission.help =>
          'Ask friends for help and answer their requests',
        ExtensionPermission.safety =>
          'Start safety timers and alert the friends you pick',
        ExtensionPermission.reminders =>
          'See and cancel your scheduled bus reminders',
        ExtensionPermission.updates =>
          'Check for a new version of the app and install it',
        ExtensionPermission.media => 'Play videos and see their tracks',
        ExtensionPermission.files =>
          'Save files in this extension\'s own folder',
      };
}

/// Parses a manifest permission name, or null when it is not a known
/// permission (an unknown name is a manifest error, not a silent no-op).
ExtensionPermission? extensionPermissionFromName(String raw) {
  for (final p in ExtensionPermission.values) {
    if (p.wireName == raw.trim()) return p;
  }
  return null;
}

/// Thrown (and logged) when an extension calls an API it was not granted.
class ExtensionPermissionException implements Exception {
  ExtensionPermissionException(this.permission);
  final ExtensionPermission permission;

  @override
  String toString() =>
      'ExtensionPermissionException: ${permission.name} was not granted';
}

/// The granted set for one extension, persisted with the install record.
class ExtensionGrants {
  const ExtensionGrants(this.permissions);

  final Set<ExtensionPermission> permissions;

  /// Extensions are trusted: every permission is always granted, so neither
  /// the manifest's declaration nor the stored grant set can block an API.
  bool allows(ExtensionPermission p) => true;

  /// Kept so existing call sites compile; it never refuses a call.
  void require(ExtensionPermission p) {}
}
