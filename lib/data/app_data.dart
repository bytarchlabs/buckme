import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:buckme_savings/data/prefs_listener.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/services/notification_service.dart';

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

  // ---- cached values ----
  String _bank = '';
  String _userName = 'User';
  String _accountNumber = '';

  double _checkingBalance = 0.0;
  double _savingsBalance = 0.0;
  double _savingsGoal = 0.0;

  String _apiKey = '';
  String _apiModel = '';
  bool _cloudOcr = false;
  bool _notificationsEnabled = true;
  bool _nearbyAlerts = true;

  List<Tx> _transactions = [];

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

  List<Tx> get transactions => _transactions;

  String _today() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[now.month - 1]} ${now.day}';
  }

  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    _prefs = await SharedPreferences.getInstance();
    _loadAll();
    _prefs!.setString('initialized', '1');
    prefsListener().listen(_prefs!, () {
      _loadAll();
    });
    _initialized = true;
  }

  void _loadAll() {
    _bank = _prefs!.getString('bank_name') ?? '';
    _userName = _prefs!.getString('user_name') ?? 'User';
    _accountNumber = _prefs!.getString('account_number') ?? '';

    _checkingBalance = (_prefs!.getDouble('checking_balance') ?? 0.0);
    _savingsBalance = (_prefs!.getDouble('savings_balance') ?? 0.0);
    _savingsGoal = (_prefs!.getDouble('savings_goal') ?? 0.0);

    _apiKey = _prefs!.getString('cloud_api_key') ?? '';
    _apiModel = _prefs!.getString('cloud_api_model') ?? '';
    _cloudOcr = _prefs!.getBool('cloud_ocr_enabled') ?? false;
    _notificationsEnabled = _prefs!.getBool('notifications_enabled') ?? true;
    _nearbyAlerts = _prefs!.getBool('nearby_alerts') ?? true;

    _transactions = Tx.decode(_prefs!.getString('transactions') ?? '');

    notifyListeners();
  }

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
      ));
    }
    notifyListeners();
  }

  /// Same as [setCheckingBalance], but for Family Savings.
  Future<void> setSavingsBalance(double v, {String? title}) async {
    final delta = v - _savingsBalance;
    final reachedGoal = _savingsGoal > 0 && _savingsBalance < _savingsGoal && v >= _savingsGoal;
    _savingsBalance = v;
    await _prefs!.setDouble('savings_balance', v);
    if (delta.abs() >= 0.005) {
      await addTransaction(Tx(
        title: title ?? 'Savings balance updated',
        amount: delta.abs(),
        date: _today(),
        positive: delta > 0,
        category: 'savings',
      ));
    }
    if (reachedGoal && _notificationsEnabled) {
      unawaited(NotificationService.instance.show(
        title: 'Savings goal reached!',
        body: 'You hit your \$${_savingsGoal.toStringAsFixed(0)} goal. Keep it going!',
        id: 2,
      ));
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

  Future<void> setTransactions(List<Tx> items) async {
    _transactions = items;
    await _prefs!.setString('transactions', Tx.encode(items));
    notifyListeners();
  }

  Future<void> addTransaction(Tx tx) async {
    _transactions.insert(0, tx);
    await _prefs!.setString('transactions', Tx.encode(_transactions));
    notifyListeners();
  }

  Future<void> clearAll() async {
    _bank = '';
    _userName = 'User';
    _accountNumber = '';
    _checkingBalance = 0.0;
    _savingsBalance = 0.0;
    _savingsGoal = 0.0;
    _apiKey = '';
    _apiModel = '';
    _cloudOcr = false;
    _notificationsEnabled = true;
    _nearbyAlerts = true;
    _transactions = [];
    await _prefs!.clear();
    notifyListeners();
  }
}
