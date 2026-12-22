import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/commute.dart';
import 'package:buckme_savings/models/bulk_pool.dart';
import 'package:buckme_savings/models/carpool.dart';
import 'package:buckme_savings/models/deal.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/models/event_room.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/models/meetup.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/post.dart';
import 'package:buckme_savings/models/price_entry.dart';
import 'package:buckme_savings/models/receipt_split.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/models/sou_sou.dart';
import 'package:buckme_savings/models/spend_zone.dart';
import 'package:buckme_savings/models/trail.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/services/receipt_store.dart';
import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/safety_check_in.dart';

/// Phase 5 export/backup: serializes all BuckMe app data into a single JSON
/// file, shares it with other apps (email, Drive, etc.), and can import it back.
class BackupService {
  BackupService._();
  static final BackupService instance = BackupService._();

  static const int version = 1;

  /// Build a JSON payload of all persisted app data.
  Future<Map<String, dynamic>> buildPayload(AppData data) async {
    final receipts = await ReceiptStore.instance.load();

    final txs = data.transactions.map((t) => t.toJson()).toList();
    final wishes = data.wishlist.map((e) => e.toJson()).toList();
    final recurring = data.recurring.map((e) => e.toJson()).toList();
    final pledges = data.pledges.map((e) => e.toJson()).toList();
    final challenges = data.challenges.map((e) => e.toJson()).toList();
    final notes = data.mapNotes.map((e) => e.toJson()).toList();
    final commute = data.commuteTrips.map((e) => e.toJson()).toList();
    final friends = data.friends.map((e) => e.toJson()).toList();
    final stories = data.stories.map((e) => e.toJson()).toList();
    final posts = data.posts.map((e) => e.toJson()).toList();
    final messages = data.messages.map((e) => e.toJson()).toList();
    final trails = data.trails.map((e) => e.toJson()).toList();
    final rooms = data.rooms.map((e) => e.toJson()).toList();
    final deals = data.deals.map((e) => e.toJson()).toList();
    final prices = data.prices.map((e) => e.toJson()).toList();
    final errands = data.errands.map((e) => e.toJson()).toList();
    final carpools = data.carpools.map((e) => e.toJson()).toList();
    final pools = data.pools.map((e) => e.toJson()).toList();
    final spendZones = data.spendZones.map((e) => e.toJson()).toList();
    final souSous = data.souSous.map((e) => e.toJson()).toList();
    final splits = data.splits.map((e) => e.toJson()).toList();
    final receiptList = receipts.map((r) => r.toJson()).toList();
    final communityPosts = data.communityPosts.map((e) => e.toJson()).toList();
    final communityEvents = data.communityEvents.map((e) => e.toJson()).toList();
    final helpRequests = data.helpRequests.map((e) => e.toJson()).toList();
    final safetyCheckIns = data.safetyCheckIns.map((e) => e.toJson()).toList();

    final info = await PackageInfo.fromPlatform();

    return {
      'version': version,
      'appVersion': info.version,
      'exportedAt': DateTime.now().toIso8601String(),
      'bank': data.bank,
      'userName': data.userName,
      'userHandle': data.userHandle,
      'accountNumber': data.accountNumber,
      'checkingBalance': data.checkingBalance,
      'savingsBalance': data.savingsBalance,
      'savingsGoal': data.savingsGoal,
      'apiKey': data.apiKey,
      'apiModel': data.apiModel,
      'cloudOcr': data.cloudOcr,
      'notificationsEnabled': data.notificationsEnabled,
      'nearbyAlerts': data.nearbyAlerts,
      'spendZoneAlerts': data.spendZoneAlerts,
      'transactions': txs,
      'roundUpEnabled': data.roundUpEnabled,
      'roundUpStep': data.roundUpStep,
      'roundUpPot': data.roundUpPot,
      'roundUpTotal': data.roundUpTotal,
      'streakDays': data.streakDays,
      'lastSaveDay': data.lastSaveDay,
      'budgets': data.budgets,
      'wishlist': wishes,
      'recurring': recurring,
      'pledges': pledges,
      'challenges': challenges,
      'mapNotes': notes,
      'goalPhotoPath': data.goalPhotoPath,
      'kiddoMode': data.kiddoMode,
      'appPin': data.appPin,
      'commute': commute,
      'commuteTotalCost': data.commuteTotalCost,
      'commuteTotalMinutes': data.commuteTotalMinutes,
      'friends': friends,
      'stories': stories,
      'posts': posts,
      'messages': messages,
      'meetup': data.meetup?.toJson(),
      'trails': trails,
      'rooms': rooms,
      'deals': deals,
      'prices': prices,
      'errands': errands,
      'carpools': carpools,
      'pools': pools,
      'spendZones': spendZones,
      'souSous': souSous,
      'splits': splits,
      'cheeredMoments': data.cheeredMoments.toList(),
      'receipts': receiptList,
      'communityPosts': communityPosts,
      'communityEvents': communityEvents,
      'helpRequests': helpRequests,
      'safetyCheckIns': safetyCheckIns,
    };
  }

  /// Write the payload JSON to a file and return its path.
  Future<String> writeBackupFile(AppData data) async {
    final payload = await buildPayload(data);
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/buckme_backup_${DateTime.now().millisecondsSinceEpoch}.json');
    await file.writeAsString(jsonEncode(payload));
    return file.path;
  }

  /// Export: write the backup file and share it via the system share sheet.
  Future<void> export(AppData data, BuildContext context) async {
    final path = await writeBackupFile(data);
    await Share.shareXFiles(
      [XFile(path)],
      subject: 'BuckMe backup',
      text: 'Your BuckMe savings app data export.',
    );
  }

  /// Import: read a JSON file path and apply all values to AppData.
  Future<void> import(AppData data, String path) async {
    final file = File(path);
    if (!await file.exists()) throw Exception('Backup file not found');
    final raw = await file.readAsString();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;

    await data.setBank(decoded['bank']?.toString() ?? '');
    await data.setUserName(decoded['userName']?.toString() ?? 'User');
    await data.setUserHandle(decoded['userHandle']?.toString() ?? '');
    await data.setAccountNumber(decoded['accountNumber']?.toString() ?? '');
    await data.setCheckingBalance((decoded['checkingBalance'] as num?)?.toDouble() ?? 0.0);
    await data.setSavingsBalance((decoded['savingsBalance'] as num?)?.toDouble() ?? 0.0);
    await data.setSavingsGoal((decoded['savingsGoal'] as num?)?.toDouble() ?? 0.0);
    await data.setApiKey(decoded['apiKey']?.toString() ?? '');
    await data.setApiModel(decoded['apiModel']?.toString() ?? '');
    await data.setCloudOcr(decoded['cloudOcr'] as bool? ?? false);
    await data.setNotificationsEnabled(decoded['notificationsEnabled'] as bool? ?? true);
    await data.setNearbyAlerts(decoded['nearbyAlerts'] as bool? ?? true);
    await data.setSpendZoneAlerts(decoded['spendZoneAlerts'] as bool? ?? true);

    final txs = (decoded['transactions'] as List<dynamic>?)
        ?.map((e) => Tx.fromJson(e as Map<String, dynamic>))
        .toList() ??
        [];
    await data.setTransactions(txs);

    await data.setRoundUpEnabled(decoded['roundUpEnabled'] as bool? ?? false);
    await data.setRoundUpStep((decoded['roundUpStep'] as num?)?.toDouble() ?? 0.5);
    await data.setRoundUpPot((decoded['roundUpPot'] as num?)?.toDouble() ?? 0.0);
    await data.setBudgets(Map<String, double>.from(decoded['budgets'] ?? {}));
    await data.setWishlist((decoded['wishlist'] as List<dynamic>?)
        ?.map((e) => WishItem.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setRecurring((decoded['recurring'] as List<dynamic>?)
        ?.map((e) => RecurringItem.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setPledges((decoded['pledges'] as List<dynamic>?)
        ?.map((e) => Pledge.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setChallenges((decoded['challenges'] as List<dynamic>?)
        ?.map((e) => Challenge.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setMapNotes((decoded['mapNotes'] as List<dynamic>?)
        ?.map((e) => MapNote.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setGoalPhotoPath(decoded['goalPhotoPath']?.toString() ?? '');
    await data.setKiddoMode(decoded['kiddoMode'] as bool? ?? false);
    await data.setAppPin(decoded['appPin']?.toString() ?? '');

    final commute = (decoded['commute'] as List<dynamic>?)
        ?.map((e) => CommuteTrip.fromJson(e as Map<String, dynamic>))
        .toList() ?? [];
    await data.setCommute(
      commute,
      totalCost: (decoded['commuteTotalCost'] as num?)?.toDouble(),
      totalMinutes: (decoded['commuteTotalMinutes'] as num?)?.toDouble(),
    );

    await data.setFriends((decoded['friends'] as List<dynamic>?)
        ?.map((e) => Friend.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setStories((decoded['stories'] as List<dynamic>?)
        ?.map((e) => Story.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setPosts((decoded['posts'] as List<dynamic>?)
        ?.map((e) => Post.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setMessages((decoded['messages'] as List<dynamic>?)
        ?.map((e) => DirectMessage.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    final meetup = decoded['meetup'];
    await data.setMeetup(meetup is Map<String, dynamic>
        ? MeetupPin.fromJson(meetup)
        : null);
    await data.setTrails((decoded['trails'] as List<dynamic>?)
        ?.map((e) => Trail.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setRooms((decoded['rooms'] as List<dynamic>?)
        ?.map((e) => EventRoom.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setDeals((decoded['deals'] as List<dynamic>?)
        ?.map((e) => DealPin.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setPrices((decoded['prices'] as List<dynamic>?)
        ?.map((e) => PriceEntry.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setErrands((decoded['errands'] as List<dynamic>?)
        ?.map((e) => Errand.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setCarpools((decoded['carpools'] as List<dynamic>?)
        ?.map((e) => CarpoolRide.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setPools((decoded['pools'] as List<dynamic>?)
        ?.map((e) => BulkPool.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setSpendZones((decoded['spendZones'] as List<dynamic>?)
        ?.map((e) => SpendZone.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setSouSous((decoded['souSous'] as List<dynamic>?)
        ?.map((e) => SouSou.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setSplits((decoded['splits'] as List<dynamic>?)
        ?.map((e) => ReceiptSplit.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setCheeredMoments(
        (decoded['cheeredMoments'] as List<dynamic>?)
                ?.map((e) => e.toString()) ??
            const <String>[]);

    final receipts = (decoded['receipts'] as List<dynamic>?)
        ?.map((e) => Receipt.fromJson(e as Map<String, dynamic>))
        .toList() ?? [];
    for (final r in receipts) {
      await ReceiptStore.instance.add(r);
    }

    // Community/help/safety stores (added in backup v2; absent in v1 files).
    await data.setCommunityPosts((decoded['communityPosts'] as List<dynamic>?)
        ?.map((e) => CommunityPost.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setCommunityEvents((decoded['communityEvents'] as List<dynamic>?)
        ?.map((e) => CommunityEvent.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setHelpRequests((decoded['helpRequests'] as List<dynamic>?)
        ?.map((e) => HelpRequest.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
    await data.setSafetyCheckIns((decoded['safetyCheckIns'] as List<dynamic>?)
        ?.map((e) => SafetyCheckIn.fromJson(e as Map<String, dynamic>))
        .toList() ?? []);
  }
}
