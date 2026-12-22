import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:buckme_savings/data/prefs_listener.dart';
import 'package:buckme_savings/services/routing_mode.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/models/commute.dart';
import 'package:buckme_savings/models/bulk_pool.dart';
import 'package:buckme_savings/models/carpool.dart';
import 'package:buckme_savings/models/deal.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/models/post.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/models/meetup.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/receipt_split.dart';
import 'package:buckme_savings/models/event_room.dart';
import 'package:buckme_savings/models/price_entry.dart';
import 'package:buckme_savings/models/sou_sou.dart';
import 'package:buckme_savings/models/spend_zone.dart';
import 'package:buckme_savings/models/trail.dart';
import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/safety_check_in.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/database.dart';
import 'package:buckme_savings/services/chat_media_service.dart';
import 'package:buckme_savings/services/relay_store.dart';

/// Central reactive store for all app data.
///
/// Reads from shared_preferences on init, caches values in memory, and
/// listens for cross-process/shared-pref changes so every screen rebuilds
/// automatically whenever any value is updated (from any screen).
class AppData extends ChangeNotifier {
  static final AppData instance = AppData._internal();
  factory AppData() => instance;
  AppData._internal();

  SharedPreferences? _prefs;

  /// The underlying prefs store, for the extension sandbox's namespaced
  /// keys (the extension storage never touches AppData's own keys).
  SharedPreferences get preferences => _prefs!;

  // ---- cached values ----
  String _bank = '';
  String _userName = 'User';
  String _userHandle = '';
  String _availability = '';
  String _accountNumber = '';

  double _checkingBalance = 0.0;
  double _savingsBalance = 0.0;
  double _savingsGoal = 0.0;

  String _apiKey = '';
  String _apiModel = '';
  bool _cloudOcr = false;
  bool _notificationsEnabled = true;
  bool _nearbyAlerts = true;
  bool _spendZoneAlerts = true;

  /// Map routing source: true = on-device road graph, false = online OSRM.
  bool _offlineRouting = false;

  /// True once the user picked a routing source in Settings. Until then the
  /// app uses the phone's road graph whenever it is downloaded, and OSRM
  /// otherwise (see [applyRoutingMode]).
  bool _routingChosen = false;

  List<Tx> _transactions = [];

  // ---- feature flags / persisted extras ----
  bool _roundUpEnabled = false;
  double _roundUpStep = 0.50; // nearest 50c or $1
  double _roundUpPot = 0.0;
  double _roundUpTotal = 0.0;
  int _streakDays = 0;
  String _lastSaveDay = ''; // yyyy-MM-dd
  Map<String, double> _budgets = {};
  List<WishItem> _wishlist = [];
  List<RecurringItem> _recurring = [];
  List<Pledge> _pledges = [];
  List<Challenge> _challenges = [];
  List<MapNote> _mapNotes = [];
  String _goalPhotoPath = '';
  bool _kiddoMode = false;
  String _appPin = '';
  List<CommuteTrip> _commute = [];
  double _commuteTotalCost = 0;
  double _commuteTotalMinutes = 0;

  // ---- friends & stories ----
  List<Friend> _friends = [];
  List<Story> _stories = [];
  List<Post> _posts = [];
  List<DirectMessage> _messages = [];
  String _peerId = '';
  MeetupPin? _meetup;
  List<Trail> _trails = [];
  List<EventRoom> _rooms = [];
  List<DealPin> _deals = [];
  List<PriceEntry> _prices = [];
  List<Errand> _errands = [];
  List<CarpoolRide> _carpools = [];
  List<BulkPool> _pools = [];
  List<SpendZone> _spendZones = [];
  List<SouSou> _souSous = [];
  List<ReceiptSplit> _splits = [];
  List<ChatGroup> _groups = [];
  List<CommunityPost> _communityPosts = [];
  List<CommunityEvent> _communityEvents = [];
  List<HelpRequest> _helpRequests = [];
  List<SafetyCheckIn> _safetyCheckIns = [];

  /// Which members already received each group message this phone sent:
  /// message id → peer ids. Group copies are fanned out over separate links,
  /// so delivery is tracked per member instead of on the single message row.
  Map<String, Set<String>> _groupSends = {};

  Set<String> _cheeredMoments = {};

  // ---- getters ----
  String get bank => _bank;
  String get userName => _userName;
  String get accountNumber => _accountNumber;

  double get checkingBalance => _checkingBalance;
  double get savingsBalance => _savingsBalance;
  double get savingsGoal => _savingsGoal;

  String get apiKey => _apiKey;
  String get apiModel => _apiModel;
  bool get cloudOcr => _cloudOcr;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get nearbyAlerts => _nearbyAlerts;
  bool get spendZoneAlerts => _spendZoneAlerts;

  /// True when map routing uses the on-device road graph instead of OSRM.
  bool get offlineRouting => _offlineRouting;

  /// True when the user explicitly picked a routing source in Settings.
  bool get routingChosen => _routingChosen;

  List<Tx> get transactions => _transactions;

  bool get roundUpEnabled => _roundUpEnabled;
  double get roundUpStep => _roundUpStep;
  double get roundUpPot => _roundUpPot;
  double get roundUpTotal => _roundUpTotal;
  int get streakDays => _streakDays;
  String get lastSaveDay => _lastSaveDay;
  Map<String, double> get budgets => _budgets;
  List<WishItem> get wishlist => _wishlist;
  List<RecurringItem> get recurring => _recurring;
  List<Pledge> get pledges => _pledges;
  List<Challenge> get challenges => _challenges;
  List<MapNote> get mapNotes => _mapNotes;
  List<CommuteTrip> get commuteTrips => _commute;
  double get commuteTotalCost => _commuteTotalCost;
  double get commuteTotalMinutes => _commuteTotalMinutes;
  String get goalPhotoPath => _goalPhotoPath;
  bool get kiddoMode => _kiddoMode;
  String get appPin => _appPin;
  bool get appLockEnabled => _appPin.isNotEmpty;
  List<Friend> get friends => _friends;

  /// Stories still public (younger than 24 hours).
  List<Story> get stories => _stories.where((s) => s.isLive).toList();

  /// Every stored story, expired ones included (for housekeeping only).
  List<Story> get allStories => _stories;

  /// Public posts still live (younger than 24 hours).
  List<Post> get posts => _posts.where((p) => p.isLive).toList();

  /// Every stored post, expired ones included (for housekeeping only).
  List<Post> get allPosts => _posts;

  /// Private messages, newest first.
  List<DirectMessage> get messages => List.unmodifiable(_messages);

  /// Every stored message (alias used by backups).
  List<DirectMessage> get allMessages => List.unmodifiable(_messages);

  /// Incoming messages the user has not opened yet.
  List<DirectMessage> get unreadMessages =>
      _messages.where((m) => !m.mine && !m.read).toList();

  /// Number of unread incoming messages from [peerId].
  int unreadMessagesFrom(String peerId) => _messages
      .where((m) => m.groupId.isEmpty && !m.mine && !m.read && m.peerId == peerId)
      .length;

  /// The newest message exchanged with [peerId], if any.
  DirectMessage? latestMessageWith(String peerId) {
    for (final m in _messages) {
      if (m.groupId.isEmpty && m.peerId == peerId) return m;
    }
    return null;
  }

  /// The conversation with [peerId], newest first.
  List<DirectMessage> conversationWith(String peerId) =>
      _messages.where((m) => m.groupId.isEmpty && m.peerId == peerId).toList();

  /// The group chat with [groupId], if this phone is still a member.
  ChatGroup? groupById(String groupId) {
    for (final g in _groups) {
      if (g.id == groupId) return g;
    }
    return null;
  }

  /// Messages in the group chat [groupId], newest first.
  List<DirectMessage> groupConversation(String groupId) =>
      _messages.where((m) => m.groupId == groupId).toList();

  /// The newest message in the group chat [groupId], if any.
  DirectMessage? latestGroupMessage(String groupId) {
    for (final m in _messages) {
      if (m.groupId == groupId) return m;
    }
    return null;
  }

  /// Number of unread incoming messages in the group chat [groupId].
  int unreadGroupMessages(String groupId) =>
      _messages.where((m) => !m.mine && !m.read && m.groupId == groupId).length;

  String get peerId => _peerId;

  /// The active meetup pin shared with friends, if any.
  MeetupPin? get meetup => _meetup;

  /// Recorded breadcrumb trails, newest first.
  List<Trail> get trails => _trails;

  /// Temporary event rooms (live ones only).
  List<EventRoom> get rooms => _rooms;

  /// Deal pins shared by friends (live ones only).
  List<DealPin> get deals => _deals;

  /// Price book entries from this phone and friends (newest first).
  List<PriceEntry> get prices => _prices;

  /// Errand pings from this phone and friends (live ones only).
  List<Errand> get errands => _errands;

  /// Carpool rides on the radar (live ones only).
  List<CarpoolRide> get carpools => _carpools;

  /// Bulk-buy pools shared with friends (live ones only).
  List<BulkPool> get pools => _pools;

  /// Local circles that warn when the user walks in.
  List<SpendZone> get spendZones => _spendZones;

  /// Rotating savings clubs tracked on this phone.
  List<SouSou> get souSous => _souSous;

  /// Receipt splits shared with friends (live ones only).
  List<ReceiptSplit> get splits => _splits;

  /// Group chats this phone is part of.
  List<ChatGroup> get groups => List.unmodifiable(_groups);

  /// Community posts on this phone (expired ones included, for housekeeping).
  List<CommunityPost> get communityPosts => List.unmodifiable(_communityPosts);

  /// Community events on this phone (past ones included, for housekeeping).
  List<CommunityEvent> get communityEvents =>
      List.unmodifiable(_communityEvents);

  /// Help requests from this phone and friends.
  List<HelpRequest> get helpRequests => List.unmodifiable(_helpRequests);

  /// Safety check-ins this phone has armed (newest first).
  List<SafetyCheckIn> get safetyCheckIns => List.unmodifiable(_safetyCheckIns);

  /// Feed moment ids the user has cheered on this phone.
  Set<String> get cheeredMoments => Set.unmodifiable(_cheeredMoments);
  bool isCheered(String momentId) => _cheeredMoments.contains(momentId);

  // ---- derived helpers (Phase 1 features) ----

  /// Total spent across all negative transactions.
  double get totalSpent => _transactions
      .where((t) => !t.positive)
      .fold(0.0, (sum, t) => sum + t.amount.abs());

  /// Spending for the current calendar month.
  double get spentThisMonth {
    final now = DateTime.now();
    return _transactions
        .where((t) => !t.positive)
        .where((t) {
          final dt = DateTime.fromMillisecondsSinceEpoch(t.epochMs());
          return dt.year == now.year && dt.month == now.month;
        })
        .fold(0.0, (sum, t) => sum + t.amount.abs());
  }

  /// Total saved (all positive savings-category transactions).
  double get totalSaved => _transactions
      .where((t) => t.positive && t.category == 'savings')
      .fold(0.0, (sum, t) => sum + t.amount.abs());

  String _today() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[now.month - 1]} ${now.day}';
  }

  double _progress() {
    if (_savingsGoal <= 0) return 0;
    return (_savingsBalance / _savingsGoal).clamp(0.0, 1.0);
  }

  String _milestoneMessage(double milestone, {double? balanceBefore}) {
    switch (milestone.toStringAsFixed(2)) {
      case '0.25':
        return 'You are 25% of the way to your savings goal. Keep going!';
      case '0.50':
        return 'Halfway to your savings goal — nice work!';
      case '0.75':
        return '75% there! Your goal is getting close.';
      case '0.90':
        final before = balanceBefore ?? _savingsBalance;
        final left = _savingsGoal - before;
        return 'Almost there! Only \$${left.toStringAsFixed(2)} left to go.';
      default:
        return 'You reached your \$${_savingsGoal.toStringAsFixed(0)} savings goal!';
    }
  }

  bool _initialized = false;

  /// Test hook: forgets the loaded state so the next [init] re-reads storage.
  void debugResetForTest() {
    _initialized = false;
    _prefs = null;
  }

  Future<void> init() async {
    if (_initialized) return;
    _prefs = await SharedPreferences.getInstance();
    // Open the local database before anything reads the message store: the
    // first run migrates the old prefs blob into SQLite and clears it.
    await _openDatabase();
    _loadAll();
    _prefs!.setString('initialized', '1');
    prefsListener().listen(_prefs!, () {
      _loadAll();
    });
    _initialized = true;
  }

  /// Opens the SQLite database (web: the prefs-backed fallback) and, on the
  /// first run after the migration, moves the stored messages into it.
  Future<void> _openDatabase() async {
    try {
      final db = database;
      await db.open();
      final legacy = _prefs!.getString('messages') ?? '';
      final migrated = _prefs!.getBool('messages_db_migrated') ?? false;
      if (!migrated && legacy.isNotEmpty) {
        // One-time migration: write every stored message into the database,
        // then drop the blob so it is never read as the source again.
        for (final m in DirectMessage.decode(legacy)) {
          await db.insertMessage(m);
        }
        await _prefs!.setBool('messages_db_migrated', true);
        await _prefs!.remove('messages');
      }
      final stored = await db.recentMessages(limit: 500);
      if (stored.isNotEmpty || migrated) {
        // Seed the prefs mirror so _loadAll (and the backup screen) see the
        // database contents without knowing about the database.
        await _prefs!.setString('messages', DirectMessage.encode(stored));
      }
      // Same for the community/help/safety tables: only fill prefs when it
      // is empty, so a newer prefs row is never clobbered by a stale mirror.
      final dbPosts = await db.allCommunityPosts();
      if (dbPosts.isNotEmpty &&
          (_prefs!.getString('community_posts') ?? '').isEmpty) {
        await _prefs!
            .setString('community_posts', CommunityPost.encode(dbPosts));
      }
      final dbEvents = await db.allCommunityEvents();
      if (dbEvents.isNotEmpty &&
          (_prefs!.getString('community_events') ?? '').isEmpty) {
        await _prefs!
            .setString('community_events', CommunityEvent.encode(dbEvents));
      }
      final dbHelp = await db.allHelpRequests();
      if (dbHelp.isNotEmpty &&
          (_prefs!.getString('help_requests') ?? '').isEmpty) {
        await _prefs!.setString('help_requests', HelpRequest.encode(dbHelp));
      }
      final dbSafety = await db.allSafetyCheckIns();
      if (dbSafety.isNotEmpty &&
          (_prefs!.getString('safety_check_ins') ?? '').isEmpty) {
        await _prefs!
            .setString('safety_check_ins', SafetyCheckIn.encode(dbSafety));
      }
    } catch (_) {
      // The database is unavailable (or corrupt): keep the prefs store as
      // the source so the app still works offline.
    }
  }

  void _loadAll() {
    _bank = _prefs!.getString('bank_name') ?? '';
    _userName = _prefs!.getString('user_name') ?? 'User';
    _userHandle = _prefs!.getString('user_handle') ?? '';
    _availability = _prefs!.getString('availability') ?? '';
    _accountNumber = _prefs!.getString('account_number') ?? '';

    _checkingBalance = (_prefs!.getDouble('checking_balance') ?? 0.0);
    _savingsBalance = (_prefs!.getDouble('savings_balance') ?? 0.0);
    _savingsGoal = (_prefs!.getDouble('savings_goal') ?? 0.0);

    _apiKey = _prefs!.getString('cloud_api_key') ?? '';
    _apiModel = _prefs!.getString('cloud_api_model') ?? '';
    _cloudOcr = _prefs!.getBool('cloud_ocr_enabled') ?? false;
    _notificationsEnabled = _prefs!.getBool('notifications_enabled') ?? true;
    _nearbyAlerts = _prefs!.getBool('nearby_alerts') ?? true;
    _spendZoneAlerts = _prefs!.getBool('spend_zone_alerts') ?? true;
    _offlineRouting = _prefs!.getBool('offline_routing') ?? false;
    _routingChosen = _prefs!.getBool('routing_chosen') ?? false;
    routingModeHolder.offline = _offlineRouting;

    _transactions = Tx.decode(_prefs!.getString('transactions') ?? '');

    _roundUpEnabled = _prefs!.getBool('round_up_enabled') ?? false;
    _roundUpStep = _prefs!.getDouble('round_up_step') ?? 0.50;
    _roundUpPot = _prefs!.getDouble('round_up_pot') ?? 0.0;
    _roundUpTotal = _prefs!.getDouble('round_up_total') ?? 0.0;
    _streakDays = _prefs!.getInt('streak_days') ?? 0;
    _lastSaveDay = _prefs!.getString('last_save_day') ?? '';
    _budgets = _decodeBudgets(_prefs!.getString('category_budgets') ?? '');
    _wishlist = WishItem.decode(_prefs!.getString('wishlist') ?? '');
    _recurring = RecurringItem.decode(_prefs!.getString('recurring') ?? '');
    _pledges = Pledge.decode(_prefs!.getString('pledges') ?? '');
    _challenges = Challenge.decode(_prefs!.getString('challenges') ?? '');
    _mapNotes = MapNote.decode(_prefs!.getString('map_notes') ?? '');
    _goalPhotoPath = _prefs!.getString('goal_photo_path') ?? '';
    _commute = CommuteTrip.decode(_prefs!.getString('commute') ?? '');
    _commuteTotalCost = _prefs!.getDouble('commute_total_cost') ?? 0;
    _commuteTotalMinutes = _prefs!.getDouble('commute_total_minutes') ?? 0;
    _kiddoMode = _prefs!.getBool('kiddo_mode') ?? false;
    _appPin = _prefs!.getString('app_pin') ?? '';
    _friends = Friend.decode(_prefs!.getString('friends') ?? '');
    final storedStories =
        Story.decode(_prefs!.getString('stories') ?? '');
    _stories = storedStories.where((s) => s.isLive).toList();
    final storedPosts = Post.decode(_prefs!.getString('posts') ?? '');
    _posts = storedPosts.where((p) => p.isLive && p.isValid).toList();
    _messages = DirectMessage.decode(_prefs!.getString('messages') ?? '')
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (_messages.length > 500) _messages = _messages.sublist(0, 500);
    _peerId = _prefs!.getString('peer_id') ?? '';
    _meetup = MeetupPin.decode(_prefs!.getString('meetup') ?? '');
    if (_meetup != null && !_meetup!.isLive) {
      _meetup = null;
      _prefs!.remove('meetup');
    }
    _trails = Trail.decode(_prefs!.getString('trails') ?? '');
    _rooms = EventRoom.decode(_prefs!.getString('rooms') ?? '');
    _deals = DealPin.decode(_prefs!.getString('deals') ?? '');
    _prices = PriceEntry.decode(_prefs!.getString('prices') ?? '');
    _errands = Errand.decode(_prefs!.getString('errands') ?? '');
    _carpools = CarpoolRide.decode(_prefs!.getString('carpools') ?? '');
    _pools = BulkPool.decode(_prefs!.getString('pools') ?? '');
    _spendZones = SpendZone.decode(_prefs!.getString('spend_zones') ?? '');
    _souSous = SouSou.decode(_prefs!.getString('sou_sous') ?? '');
    _groups = ChatGroup.decode(_prefs!.getString('groups') ?? '');
    _communityPosts =
        CommunityPost.decode(_prefs!.getString('community_posts') ?? '');
    _communityEvents =
        CommunityEvent.decode(_prefs!.getString('community_events') ?? '');
    _helpRequests =
        HelpRequest.decode(_prefs!.getString('help_requests') ?? '');
    _safetyCheckIns =
        SafetyCheckIn.decode(_prefs!.getString('safety_check_ins') ?? '');
    _groupSends = GroupSendLedger.decode(
      _prefs!.getString('group_sends') ?? '',
    );
    _splits = ReceiptSplit.decode(_prefs!.getString('splits') ?? '');
    _cheeredMoments =
        (_prefs!.getStringList('cheered_moments') ?? const <String>[]).toSet();
    // Persist the purge so expired stories/posts don't come back next launch.
    if (_stories.length != storedStories.length) {
      _prefs!.setString('stories', Story.encode(_stories));
    }
    if (_posts.length != storedPosts.length) {
      _prefs!.setString('posts', Post.encode(_posts));
    }

    notifyListeners();
  }

  Map<String, double> _decodeBudgets(String raw) {
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, (v as num).toDouble()));
    } catch (_) {
      return {};
    }
  }

  String _encodeBudgets(Map<String, double> value) =>
      jsonEncode(value.map((k, v) => MapEntry(k, v)));

  // ---- setters that persist + notify ----
  Future<void> setBank(String v) async {
    _bank = v;
    await _prefs!.setString('bank_name', v);
    notifyListeners();
  }

  Future<void> setUserName(String v) async {
    _userName = v;
    await _prefs!.setString('user_name', v);
    notifyListeners();
  }

  /// The user's own handle (without @), shown to friends. Empty = none yet.
  String get userHandle => _userHandle;

  Future<void> setUserHandle(String v) async {
    _userHandle = normalizeHandle(v);
    await _prefs!.setString('user_handle', _userHandle);
    notifyListeners();
  }

  // ---- availability (Who's Free) ----

  /// What the user tells friends they're doing right now. Empty = no
  /// explicit status; friends just see the automatic presence.
  String get availability => _availability;

  /// Sets the free-text availability status and pushes it to friends.
  Future<void> setAvailability(String v) async {
    _availability = v.trim();
    if (_availability.length > 80) {
      _availability = _availability.substring(0, 80);
    }
    await _prefs!.setString('availability', _availability);
    notifyListeners();
  }

  /// Lowercases a handle and strips @ / spaces so it is safe to share.
  static String normalizeHandle(String raw) {
    var h = raw.trim().toLowerCase();
    if (h.startsWith('@')) h = h.substring(1);
    h = h.replaceAll(RegExp(r'[^a-z0-9._-]'), '');
    return h.length > 20 ? h.substring(0, 20) : h;
  }

  Future<void> setAccountNumber(String v) async {
    _accountNumber = v;
    await _prefs!.setString('account_number', v);
    notifyListeners();
  }

  Future<void> setOnboarded(bool v) async {
    await _prefs!.setBool('onboarded', v);
    notifyListeners();
  }

  /// Sets the checking balance and records the difference as a transaction so
  /// every money-in / money-out movement is visible on the Transactions page.
  Future<void> setCheckingBalance(double v, {String? title}) async {
    final delta = v - _checkingBalance;
    _checkingBalance = v;
    await _prefs!.setDouble('checking_balance', v);
    if (delta.abs() >= 0.005) {
      await addTransaction(Tx(
        title: title ?? 'Checking balance updated',
        amount: delta.abs(),
        date: _today(),
        positive: delta > 0,
        category: 'checking',
      ), applyRoundUp: false);
    }
    notifyListeners();
  }

  /// Same as [setCheckingBalance], but for Family Savings.
  Future<void> setSavingsBalance(double v, {String? title}) async {
    final delta = v - _savingsBalance;
    final before = _progress();
    _savingsBalance = v;
    await _prefs!.setDouble('savings_balance', v);
    if (delta.abs() >= 0.005) {
      await addTransaction(Tx(
        title: title ?? 'Savings balance updated',
        amount: delta.abs(),
        date: _today(),
        positive: delta > 0,
        category: 'savings',
      ), applyRoundUp: false);
    }

    // Streak: a deposit on a new day extends the streak; a skipped day resets.
    if (delta > 0) {
      final today = DateTime.now();
      final todayKey = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
      if (_lastSaveDay != todayKey) {
        final yesterdayKey = DateTime(today.year, today.month, today.day - 1);
        final yKey = '${yesterdayKey.year}-${yesterdayKey.month.toString().padLeft(2, '0')}-${yesterdayKey.day.toString().padLeft(2, '0')}';
        _streakDays = _lastSaveDay == yKey ? _streakDays + 1 : 1;
        _lastSaveDay = todayKey;
        await _prefs!.setInt('streak_days', _streakDays);
        await _prefs!.setString('last_save_day', todayKey);
      }
    }

    final after = _progress();
    if (_notificationsEnabled && _savingsGoal > 0 && after > before) {
      const milestones = [0.25, 0.5, 0.75, 0.9, 1.0];
      double? crossed;
      for (final milestone in milestones) {
        if (before < milestone && after >= milestone) crossed = milestone;
      }
      if (crossed != null) {
        unawaited(NotificationService.instance.show(
          title: crossed >= 1.0 ? 'Savings goal reached!' : 'Savings milestone',
          body: _milestoneMessage(crossed, balanceBefore: before),
          id: 2,
        ));
      }
    }
    notifyListeners();
  }

  Future<void> setSavingsGoal(double v) async {
    _savingsGoal = v;
    await _prefs!.setDouble('savings_goal', v);
    notifyListeners();
  }

  Future<void> setApiKey(String v) async {
    _apiKey = v;
    await _prefs!.setString('cloud_api_key', v);
    notifyListeners();
  }

  Future<void> setApiModel(String v) async {
    _apiModel = v;
    await _prefs!.setString('cloud_api_model', v);
    notifyListeners();
  }

  Future<void> setNearbyAlerts(bool v) async {
    _nearbyAlerts = v;
    await _prefs!.setBool('nearby_alerts', v);
    notifyListeners();
  }

  Future<void> setSpendZoneAlerts(bool v) async {
    _spendZoneAlerts = v;
    await _prefs!.setBool('spend_zone_alerts', v);
    notifyListeners();
  }

  /// Switches map routing between the on-device road graph and OSRM. The
  /// route services read this through [routingModeHolder], so the change
  /// applies to the next route request.
  ///
  /// Passing null returns to automatic: the road graph is used as soon as it
  /// is downloaded, OSRM until then.
  Future<void> setOfflineRouting(bool? v) async {
    _routingChosen = v != null;
    _offlineRouting = v ?? false;
    routingModeHolder.offline = _offlineRouting;
    await _prefs!.setBool('offline_routing', _offlineRouting);
    await _prefs!.setBool('routing_chosen', _routingChosen);
    notifyListeners();
  }

  /// Called at startup and after the road map finishes downloading: in
  /// automatic mode it keeps routing in step with the phone's road graph
  /// (on-device when it is downloaded, OSRM otherwise), unless the user
  /// explicitly chose a source. Returns true when this call switched routing
  /// to the on-device graph.
  Future<bool> applyRoutingMode({required bool roadGraphReady}) async {
    if (_routingChosen || _offlineRouting == roadGraphReady) return false;
    _offlineRouting = roadGraphReady;
    routingModeHolder.offline = roadGraphReady;
    await _prefs!.setBool('offline_routing', roadGraphReady);
    notifyListeners();
    return roadGraphReady;
  }

  Future<void> setNotificationsEnabled(bool v) async {
    _notificationsEnabled = v;
    await _prefs!.setBool('notifications_enabled', v);
    notifyListeners();
  }

  Future<void> setCloudOcr(bool v) async {
    _cloudOcr = v;
    await _prefs!.setBool('cloud_ocr_enabled', v);
    notifyListeners();
  }

  // ---- new feature setters ----

  Future<void> setRoundUpEnabled(bool v) async {
    _roundUpEnabled = v;
    await _prefs!.setBool('round_up_enabled', v);
    notifyListeners();
  }

  Future<void> setRoundUpStep(double v) async {
    _roundUpStep = v;
    await _prefs!.setDouble('round_up_step', v);
    notifyListeners();
  }

  Future<void> setRoundUpPot(double v) async {
    _roundUpPot = v;
    await _prefs!.setDouble('round_up_pot', v);
    notifyListeners();
  }

  Future<void> setBudgets(Map<String, double> v) async {
    _budgets = v;
    await _prefs!.setString('category_budgets', _encodeBudgets(v));
    notifyListeners();
  }

  Future<void> setWishlist(List<WishItem> v) async {
    _wishlist = v;
    await _prefs!.setString('wishlist', WishItem.encode(v));
    notifyListeners();
  }

  Future<void> setRecurring(List<RecurringItem> v) async {
    _recurring = v;
    await _prefs!.setString('recurring', RecurringItem.encode(v));
    notifyListeners();
  }

  Future<void> setPledges(List<Pledge> v) async {
    _pledges = v;
    await _prefs!.setString('pledges', Pledge.encode(v));
    notifyListeners();
  }

  Future<void> setChallenges(List<Challenge> v) async {
    _challenges = v;
    await _prefs!.setString('challenges', Challenge.encode(v));
    notifyListeners();
  }

  Future<void> setMapNotes(List<MapNote> v) async {
    _mapNotes = v;
    await _prefs!.setString('map_notes', MapNote.encode(v));
    notifyListeners();
  }

  Future<void> setFriends(List<Friend> v) async {
    _friends = v;
    await _prefs!.setString('friends', Friend.encode(v));
    notifyListeners();
  }

  Future<void> setStories(List<Story> v) async {
    _stories = v;
    await _prefs!.setString('stories', Story.encode(v));
    notifyListeners();
  }

  Future<void> setPosts(List<Post> v) async {
    _posts = v.where((p) => p.isLive && p.isValid).toList();
    await _prefs!.setString('posts', Post.encode(_posts));
    notifyListeners();
  }

  Future<void> setMessages(List<DirectMessage> v) async {
    _messages = v
        .where((m) => m.id.trim().isNotEmpty && m.text.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (_messages.length > 500) _messages = _messages.sublist(0, 500);
    await _persistMessages();
    notifyListeners();
  }

  /// Adds or replaces a message (deduped by id) and persists it.
  Future<void> addMessage(DirectMessage message) async {
    if (message.id.trim().isEmpty) return;
    // Images and files arrive caption-free; only text messages need a body.
    final isAttachment = message.attachmentKind.isNotEmpty;
    if (!isAttachment && message.text.trim().isEmpty) return;
    _messages.removeWhere((m) => m.id == message.id);
    _messages.insert(0, message);
    _messages.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (_messages.length > 500) _messages = _messages.sublist(0, 500);
    await _persistMessages();
    notifyListeners();
  }

  /// Writes the in-memory message list to SQLite and the prefs mirror.
  /// The database is authoritative; the prefs blob is only kept so the
  /// backup screen keeps working until it is migrated too.
  Future<void> _persistMessages() async {
    try {
      final db = database;
      await db.open();
      // The DB only ever holds the newest 500, same as memory.
      for (final m in _messages.take(500)) {
        await db.insertMessage(m);
      }
    } catch (_) {
      // Database write failed: the prefs mirror below still has the data.
    }
    await _prefs!.setString('messages', DirectMessage.encode(_messages));
  }

  /// Marks every incoming message from [peerId] as read.
  Future<void> markThreadRead(String peerId) =>
      markConversationRead(peerId: peerId);

  /// Marks every incoming message in the group chat [groupId] as read.
  Future<void> markGroupRead(String groupId) =>
      markConversationRead(groupId: groupId);

  /// Marks incoming messages read, matched by 1:1 [peerId] or [groupId].
  Future<void> markConversationRead({
    String peerId = '',
    String groupId = '',
  }) async {
    if (peerId.isEmpty && groupId.isEmpty) return;
    var changed = false;
    _messages = _messages.map((m) {
      if (m.mine || m.read) return m;
      final matches = groupId.isNotEmpty
          ? m.groupId == groupId
          : m.groupId.isEmpty && m.peerId == peerId;
      if (!matches) return m;
      changed = true;
      return m.copyWith(read: true);
    }).toList();
    if (!changed) return;
    await _persistChanged();
    notifyListeners();
  }

  /// Marks own messages with [ids] as delivered to the other phone.
  Future<void> markMessagesDelivered(Iterable<String> ids) async {
    final wanted = ids.toSet();
    var changed = false;
    _messages = _messages.map((m) {
      if (wanted.contains(m.id) && m.mine && !m.delivered) {
        changed = true;
        return m.copyWith(delivered: true);
      }
      return m;
    }).toList();
    if (!changed) return;
    await _persistChanged();
    notifyListeners();
  }

  /// Persists the messages whose read/delivered flags just changed. Only the
  /// changed rows are written to the database.
  Future<void> _persistChanged() async {
    try {
      final db = database;
      await db.open();
      for (final m in _messages) {
        if (m.read || m.delivered) {
          await db.updateMessage(m);
        }
      }
    } catch (_) {}
    await _prefs!.setString('messages', DirectMessage.encode(_messages));
  }

  /// Deletes the whole 1:1 conversation with [peerId] (both sides' messages:
  /// this is this phone's copy only, the friend keeps theirs).
  Future<void> deleteConversation(String peerId) async {
    final gone = _messages
        .where((m) => m.groupId.isEmpty && m.peerId == peerId)
        .map((m) => m.id)
        .toSet();
    if (gone.isEmpty) return;
    await _deleteMessagesAndMedia(gone);
    notifyListeners();
  }

  /// Deletes every message in the group chat [groupId] on this phone.
  Future<void> deleteGroupConversation(String groupId) async {
    final gone =
        _messages.where((m) => m.groupId == groupId).map((m) => m.id).toSet();
    if (gone.isEmpty) return;
    await _deleteMessagesAndMedia(gone);
    notifyListeners();
  }

  /// Removes messages and their chat media, in memory, prefs, the database
  /// and the delivery ledger.
  Future<void> _deleteMessagesAndMedia(Set<String> gone) async {
    final media = _messages
        .where((m) => gone.contains(m.id) && m.attachmentPath.isNotEmpty)
        .toList();
    _messages.removeWhere((m) => gone.contains(m.id));
    _groupSends.removeWhere((messageId, _) => gone.contains(messageId));
    await _prefs!.setString('messages', DirectMessage.encode(_messages));
    await _prefs!
        .setString('group_sends', GroupSendLedger.encode(_groupSends));
    try {
      final db = database;
      await db.open();
      await db.deleteMessages(gone);
    } catch (_) {}
    // Media after the store: the files are only orphans once no message
    // points at them.
    await ChatMediaService.instance.deleteMediaFor(media);
  }

  /// Saves this device's peer id once, so friends can always reach it.
  Future<void> setPeerId(String id) async {
    _peerId = id;
    await _prefs!.setString('peer_id', id);
    notifyListeners();
  }

  /// Sets (or clears, with null) the shared meetup pin.
  Future<void> setMeetup(MeetupPin? pin) async {
    _meetup = pin;
    if (pin == null) {
      await _prefs!.remove('meetup');
    } else {
      await _prefs!.setString('meetup', MeetupPin.encode(pin)!);
    }
    notifyListeners();
  }

  Future<void> setTrails(List<Trail> v) async {
    _trails = v;
    await _prefs!.setString('trails', Trail.encode(v));
    notifyListeners();
  }

  Future<void> setRooms(List<EventRoom> v) async {
    _rooms = v.where((r) => r.isLive).toList();
    await _prefs!.setString('rooms', EventRoom.encode(_rooms));
    notifyListeners();
  }

  Future<void> setDeals(List<DealPin> v) async {
    _deals = v.where((d) => d.isLive).toList();
    await _prefs!.setString('deals', DealPin.encode(_deals));
    notifyListeners();
  }

  Future<void> setPrices(List<PriceEntry> v) async {
    _prices = List<PriceEntry>.from(v);
    await _prefs!.setString('prices', PriceEntry.encode(_prices));
    notifyListeners();
  }

  Future<void> setErrands(List<Errand> v) async {
    _errands = v.where((e) => e.isLive).toList();
    await _prefs!.setString('errands', Errand.encode(_errands));
    notifyListeners();
  }

  Future<void> setCarpools(List<CarpoolRide> v) async {
    _carpools = v.where((c) => c.isLive).toList();
    await _prefs!.setString('carpools', CarpoolRide.encode(_carpools));
    notifyListeners();
  }

  Future<void> setPools(List<BulkPool> v) async {
    _pools = v.where((p) => p.isLive).toList();
    await _prefs!.setString('pools', BulkPool.encode(_pools));
    notifyListeners();
  }

  Future<void> setSpendZones(List<SpendZone> v) async {
    _spendZones = List<SpendZone>.from(v);
    await _prefs!.setString('spend_zones', SpendZone.encode(_spendZones));
    notifyListeners();
  }

  Future<void> setSouSous(List<SouSou> v) async {
    _souSous = v.where((s) => s.isValid).toList();
    await _prefs!.setString('sou_sous', SouSou.encode(_souSous));
    notifyListeners();
  }

  /// Replaces the saved group chats (deduped by id).
  Future<void> setGroups(List<ChatGroup> v) async {
    final seen = <String>{};
    _groups = v.where((g) {
      if (g.id.isEmpty || seen.contains(g.id)) return false;
      seen.add(g.id);
      return true;
    }).toList();
    await _prefs!.setString('groups', ChatGroup.encode(_groups));
    notifyListeners();
  }

  /// Adds or updates one group chat.
  Future<void> addGroup(ChatGroup group) async {
    final list = List<ChatGroup>.from(_groups)
      ..removeWhere((g) => g.id == group.id)
      ..add(group);
    await setGroups(list);
  }

  /// Removes this phone from a group (locally only; members keep theirs).
  Future<void> removeGroup(String id) async {
    final list = List<ChatGroup>.from(_groups)
      ..removeWhere((g) => g.id == id);
    // Forget delivery tracking for messages of the group that just folded.
    final gone = _messages.where((m) => m.groupId == id).map((m) => m.id).toSet();
    if (gone.isNotEmpty) {
      _groupSends.removeWhere((messageId, _) => gone.contains(messageId));
      await _prefs!
          .setString('group_sends', GroupSendLedger.encode(_groupSends));
    }
    await setGroups(list);
  }

  /// Replaces the community posts (deduped by id, newest first).
  Future<void> setCommunityPosts(List<CommunityPost> v) async {
    _communityPosts = v.fold(<String, CommunityPost>{}, (map, p) {
      map.putIfAbsent(p.id, () => p);
      return map;
    }).values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await _prefs!
        .setString('community_posts', CommunityPost.encode(_communityPosts));
    await _mirrorCommunity();
    notifyListeners();
  }

  /// Replaces the community events (deduped by id, soonest first).
  Future<void> setCommunityEvents(List<CommunityEvent> v) async {
    _communityEvents = v.fold(<String, CommunityEvent>{}, (map, e) {
      map.putIfAbsent(e.id, () => e);
      return map;
    }).values.toList()
      ..sort((a, b) => a.startAt.compareTo(b.startAt));
    await _prefs!
        .setString('community_events', CommunityEvent.encode(_communityEvents));
    await _mirrorCommunity();
    notifyListeners();
  }

  /// Replaces the help requests (deduped by id, newest update first).
  Future<void> setHelpRequests(List<HelpRequest> v) async {
    _helpRequests = v.fold(<String, HelpRequest>{}, (map, r) {
      map.putIfAbsent(r.id, () => r);
      return map;
    }).values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    await _prefs!
        .setString('help_requests', HelpRequest.encode(_helpRequests));
    await _mirrorCommunity();
    notifyListeners();
  }

  /// Replaces the safety check-ins (newest first), capped at the last 20.
  Future<void> setSafetyCheckIns(List<SafetyCheckIn> v) async {
    _safetyCheckIns = v.fold(<String, SafetyCheckIn>{}, (map, c) {
      map.putIfAbsent(c.id, () => c);
      return map;
    }).values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (_safetyCheckIns.length > 20) {
      _safetyCheckIns = _safetyCheckIns.sublist(0, 20);
    }
    await _prefs!.setString(
        'safety_check_ins', SafetyCheckIn.encode(_safetyCheckIns));
    await _mirrorCommunity();
    notifyListeners();
  }

  /// Mirrors the community/help/safety stores into the database. These tables
  /// are small, so a whole-store replace is cheap and keeps both backends in
  /// sync without tracking per-row diffs.
  Future<void> _mirrorCommunity() async {
    try {
      final db = database;
      await db.open();
      await db.replaceCommunityPosts(_communityPosts);
      await db.replaceCommunityEvents(_communityEvents);
      await db.replaceHelpRequests(_helpRequests);
      await db.replaceSafetyCheckIns(_safetyCheckIns);
    } catch (_) {
      // The prefs mirror above still has the data if the DB is unavailable.
    }
  }

  /// Peer ids that already received the group message [messageId].
  Set<String> groupSendDelivered(String messageId) =>
      Set.unmodifiable(_groupSends[messageId] ?? const <String>{});

  /// Records that [peerId] received the group message [messageId] and marks
  /// the message delivered once every other current member has it.
  Future<void> markGroupSendDelivered(String messageId, String peerId) async {
    if (messageId.isEmpty || peerId.isEmpty) return;
    var groupId = '';
    for (final m in _messages) {
      if (m.id == messageId) {
        groupId = m.groupId;
        break;
      }
    }
    if (groupId.isEmpty) return;
    final group = groupById(groupId);
    if (group == null) return;
    final members = _groupSends.putIfAbsent(messageId, () => <String>{});
    if (!members.add(peerId)) return;
    await _prefs!
        .setString('group_sends', GroupSendLedger.encode(_groupSends));
    final others = group.memberPeerIds.where((p) => p != _peerId).toSet();
    if (others.isNotEmpty && others.every(members.contains)) {
      await markMessagesDelivered([messageId]);
    } else {
      notifyListeners();
    }
  }

  Future<void> setSplits(List<ReceiptSplit> v) async {
    _splits = v.where((s) => s.isValid && s.isLive).toList();
    await _prefs!.setString('splits', ReceiptSplit.encode(_splits));
    notifyListeners();
  }

  /// Toggles a cheer on a feed moment and returns the new state (true when
  /// the moment is now cheered).
  Future<bool> toggleCheer(String momentId) async {
    if (momentId.isEmpty) return false;
    final nowCheered = !_cheeredMoments.contains(momentId);
    if (nowCheered) {
      _cheeredMoments.add(momentId);
    } else {
      _cheeredMoments.remove(momentId);
    }
    await _prefs?.setStringList('cheered_moments', _cheeredMoments.toList());
    notifyListeners();
    return nowCheered;
  }

  /// Replaces the cheered moments (backup import).
  Future<void> setCheeredMoments(Iterable<String> ids) async {
    _cheeredMoments = ids.where((e) => e.isNotEmpty).toSet();
    await _prefs?.setStringList('cheered_moments', _cheeredMoments.toList());
    notifyListeners();
  }

  Future<void> setCommute(List<CommuteTrip> trips, {double? totalCost, double? totalMinutes}) async {
    _commute = trips;
    _commuteTotalCost = totalCost ?? _commuteTotalCost;
    _commuteTotalMinutes = totalMinutes ?? _commuteTotalMinutes;
    await _prefs!.setString('commute', CommuteTrip.encode(trips));
    await _prefs!.setDouble('commute_total_cost', _commuteTotalCost);
    await _prefs!.setDouble('commute_total_minutes', _commuteTotalMinutes);
    notifyListeners();
  }

  /// Logs one trip: adds the trip entry (or increments the existing one), and
  /// adds the cost to checking/savings as a normal expense so the numbers stay
  /// consistent with the rest of the app.
  Future<void> logCommuteTrip({
    required String from,
    required String to,
    required double minutes,
    required double cost,
  }) async {
    final trips = List<CommuteTrip>.from(_commute);
    CommuteTrip? existing;
    for (final t in trips) {
      if (t.from == from && t.to == to) {
        existing = t;
        break;
      }
    }
    if (existing == null) {
      trips.add(CommuteTrip(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        from: from,
        to: to,
        minutes: minutes,
        cost: cost,
      ));
    } else {
      final idx = trips.indexOf(existing);
      trips[idx] = existing.copyWith(
        minutes: (existing.minutes * existing.count + minutes) / (existing.count + 1),
        cost: (existing.cost * existing.count + cost) / (existing.count + 1),
        count: existing.count + 1,
      );
    }
    final totalCost = trips.fold<double>(0.0, (s, t) => s + t.cost * t.count);
    final totalMinutes = trips.fold<double>(0.0, (s, t) => s + t.minutes * t.count);

    if (cost > 0) {
      await setCheckingBalance(_checkingBalance - cost, title: 'Commute: $from → $to');
    }

    await setCommute(trips, totalCost: totalCost, totalMinutes: totalMinutes);
  }

  Future<void> setGoalPhotoPath(String v) async {
    _goalPhotoPath = v;
    await _prefs!.setString('goal_photo_path', v);
    notifyListeners();
  }

  Future<void> setKiddoMode(bool v) async {
    _kiddoMode = v;
    await _prefs!.setBool('kiddo_mode', v);
    notifyListeners();
  }

  Future<void> setAppPin(String v) async {
    _appPin = v;
    if (v.isEmpty) {
      await _prefs!.remove('app_pin');
    } else {
      await _prefs!.setString('app_pin', v);
    }
    notifyListeners();
  }

  Future<void> setTransactions(List<Tx> items) async {
    _transactions = items;
    await _prefs!.setString('transactions', Tx.encode(items));
    notifyListeners();
  }

  Future<void> addTransaction(
    Tx tx, {
    bool applyRoundUp = true,
  }) async {
    final stamped = tx.timestamp == null
        ? tx.copyWith(timestamp: DateTime.now().millisecondsSinceEpoch)
        : tx;
    _transactions.insert(0, stamped);

    // Round-ups: when an expense is logged, spare change to the nearest step
    // moves from checking into savings and accumulates in the round-up pot.
    if (applyRoundUp && _roundUpEnabled && !tx.positive && _roundUpStep > 0) {
      final spare = ((tx.amount / _roundUpStep).ceil() * _roundUpStep) - tx.amount;
      if (spare >= 0.005 && _checkingBalance >= spare) {
        _checkingBalance -= spare;
        _savingsBalance += spare;
        _roundUpPot += spare;
        _roundUpTotal += spare;
        _transactions.insert(
          0,
          Tx(
            title: 'Round-up savings',
            amount: spare,
            date: _today(),
            positive: false,
            category: 'roundup',
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await _prefs!.setDouble('checking_balance', _checkingBalance);
        await _prefs!.setDouble('savings_balance', _savingsBalance);
        await _prefs!.setDouble('round_up_pot', _roundUpPot);
        await _prefs!.setDouble('round_up_total', _roundUpTotal);
      }
    }

    await _prefs!.setString('transactions', Tx.encode(_transactions));
    notifyListeners();
  }

  /// Sweeps the accumulated round-up pot into Family Savings in one go.
  Future<double> sweepRoundUpPot() async {
    final pot = _roundUpPot;
    if (pot <= 0) return 0;
    _roundUpPot = 0;
    await _prefs!.setDouble('round_up_pot', 0);
    await setSavingsBalance(_savingsBalance + pot, title: 'Round-up sweep');
    return pot;
  }

  Future<void> clearAll() async {
    _bank = '';
    _userName = 'User';
    _userHandle = '';
    _availability = '';
    _accountNumber = '';
    _checkingBalance = 0.0;
    _savingsBalance = 0.0;
    _savingsGoal = 0.0;
    _apiKey = '';
    _apiModel = '';
    _cloudOcr = false;
    _notificationsEnabled = true;
    _nearbyAlerts = true;
    _spendZoneAlerts = true;
    _offlineRouting = false;
    _routingChosen = false;
    _transactions = [];
    _roundUpEnabled = false;
    _roundUpStep = 0.50;
    _roundUpPot = 0.0;
    _roundUpTotal = 0.0;
    _streakDays = 0;
    _lastSaveDay = '';
    _budgets = {};
    _wishlist = [];
    _recurring = [];
    _pledges = [];
    _challenges = [];
    _mapNotes = [];
    _goalPhotoPath = '';
    _commute = [];
    _commuteTotalCost = 0;
    _commuteTotalMinutes = 0;
    _kiddoMode = false;
    _appPin = '';
    _friends = [];
    _stories = [];
    _posts = [];
    _messages = [];
    _peerId = '';
    _meetup = null;
    _trails = [];
    _rooms = [];
    _deals = [];
    _prices = [];
    _errands = [];
    _carpools = [];
    _pools = [];
    _spendZones = [];
    _souSous = [];
    _groups = [];
    _groupSends = {};
    _communityPosts = [];
    _communityEvents = [];
    _helpRequests = [];
    _safetyCheckIns = [];
    _splits = [];
    _cheeredMoments = {};
    await RelayStore.instance.clear();
    await _prefs!.clear();
    // The database holds messages and community/help/safety rows: a full
    // wipe clears those too, so the next run starts from an empty schema.
    try {
      final db = database;
      await db.open();
      final all = await db.allMessages();
      await db.deleteMessages(all.map((m) => m.id));
      await db.replaceCommunityPosts(const []);
      await db.replaceCommunityEvents(const []);
      await db.replaceHelpRequests(const []);
      await db.replaceSafetyCheckIns(const []);
    } catch (_) {}
    await _prefs!.setBool('messages_db_migrated', true);
    notifyListeners();
  }
}
