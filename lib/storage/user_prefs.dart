import 'package:shared_preferences/shared_preferences.dart';
import 'package:buckme_savings/models/transaction.dart';

class UserPrefs {
  static Future<String> getName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('user_name') ?? 'User';
  }

  static Future<String> getAccountNumber() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('account_number') ?? '';
  }

  static Future<String> getBankName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('bank_name') ?? '';
  }

  static Future<void> saveBankName(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bank_name', value);
  }

  static Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }

  static Future<bool> isOnboarded() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('onboarded') ?? false;
  }

  // Balances
  static Future<double> getCheckingBalance() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('checking_balance') ?? 0.0;
  }

  static Future<double> getSavingsBalance() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('savings_balance') ?? 0.0;
  }

  static Future<double> getSavingsGoal() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('savings_goal') ?? 0.0;
  }

  static Future<void> saveCheckingBalance(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('checking_balance', v);
  }

  static Future<void> saveSavingsBalance(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('savings_balance', v);
  }

  static Future<void> saveSavingsGoal(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('savings_goal', v);
  }

  // Cloud API (bytarch)
  static Future<String> getApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('cloud_api_key') ?? '';
  }

  static Future<void> saveApiKey(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('cloud_api_key', v);
  }

  static Future<String> getApiModel() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('cloud_api_model') ?? '';
  }

  static Future<void> saveApiModel(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('cloud_api_model', v);
  }

  static Future<bool> getCloudOcrEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('cloud_ocr_enabled') ?? false;
  }

  static Future<void> saveCloudOcrEnabled(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('cloud_ocr_enabled', v);
  }

  // Checking limit
  static Future<double> getCheckingLimit() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('checking_limit') ?? 100000.0;
  }

  static Future<void> saveCheckingLimit(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('checking_limit', v);
  }

  // Transactions
  static Future<List<Tx>> getTransactions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('transactions') ?? '';
    return Tx.decode(raw);
  }

  static Future<void> saveTransactions(List<Tx> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('transactions', Tx.encode(items));
  }

  static Future<void> addTransaction(Tx tx) async {
    final items = await getTransactions();
    items.insert(0, tx);
    await saveTransactions(items);
  }
}
