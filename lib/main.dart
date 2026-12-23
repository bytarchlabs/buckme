import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/offline_pack_service.dart';
import 'package:buckme_savings/services/offline_router.dart';
import 'package:buckme_savings/services/road_map_sync.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/services/proximity_alert_service.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/screens/splash_screen.dart';
import 'package:buckme_savings/screens/onboarding_screen.dart';
import 'package:buckme_savings/screens/home_screen.dart';
import 'package:buckme_savings/screens/story_viewer_screen.dart';
import 'package:buckme_savings/screens/post_viewer_screen.dart';
import 'package:buckme_savings/screens/messages_screen.dart';
import 'package:buckme_savings/screens/chat_screen.dart';
import 'package:buckme_savings/screens/checking_screen.dart';
import 'package:buckme_savings/screens/savings_screen.dart';
import 'package:buckme_savings/screens/buck_yourself_screen.dart';
import 'package:buckme_savings/screens/transactions_screen.dart';
import 'package:buckme_savings/screens/atm_screen.dart';
import 'package:buckme_savings/screens/settings_screen.dart';
import 'package:buckme_savings/screens/scan_receipt_screen.dart';
import 'package:buckme_savings/screens/spending_screen.dart';
import 'package:buckme_savings/screens/add_spending_screen.dart';
import 'package:buckme_savings/screens/backup_screen.dart';
import 'package:buckme_savings/screens/reminders_screen.dart';
import 'package:buckme_savings/screens/updates_screen.dart';
import 'package:buckme_savings/screens/insights_screen.dart';
import 'package:buckme_savings/screens/receipt_archive_screen.dart';
import 'package:buckme_savings/screens/goals_plus_screen.dart';
import 'package:buckme_savings/screens/budget_screen.dart';
import 'package:buckme_savings/screens/kiddo_screen.dart';
import 'package:buckme_savings/screens/ask_buck_screen.dart';
import 'package:buckme_savings/screens/ai_tools_screen.dart';
import 'package:buckme_savings/screens/model_management_screen.dart';
import 'package:buckme_savings/screens/chat_model_screen.dart';
import 'package:buckme_savings/screens/tips_screen.dart';
import 'package:buckme_savings/screens/friends_screen.dart';
import 'package:buckme_savings/screens/price_compare_screen.dart';
import 'package:buckme_savings/screens/errands_screen.dart';
import 'package:buckme_savings/screens/community_screen.dart';
import 'package:buckme_savings/screens/help_screen.dart';
import 'package:buckme_savings/screens/safety_screen.dart';
import 'package:buckme_savings/screens/extensions_screen.dart';
import 'package:buckme_savings/screens/extension_screen.dart';
import 'package:buckme_savings/screens/marketplace_screen.dart';
import 'package:buckme_savings/extensions/runtime.dart';
import 'package:buckme_savings/services/extension_update_service.dart';
import 'package:buckme_savings/screens/carpool_screen.dart';
import 'package:buckme_savings/screens/bulk_pool_screen.dart';
import 'package:buckme_savings/screens/no_spend_screen.dart';
import 'package:buckme_savings/screens/receipt_split_screen.dart';
import 'package:buckme_savings/screens/sou_sou_screen.dart';
import 'package:buckme_savings/screens/commute_screen.dart';
import 'package:buckme_savings/screens/offline_packs_screen.dart';
import 'package:buckme_savings/screens/offline_pack_preview_screen.dart';
import 'package:buckme_savings/widgets/app_gate.dart';
import 'package:buckme_savings/services/update_service.dart';
import 'package:buckme_savings/services/tip_service.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/deep_links.dart';
import 'package:buckme_savings/services/receipt_store.dart';

/// Lets the background update checker show dialogs on the running app.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Lets deep links report a link whose content is gone.
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

void _linkUnavailable(String message) {
  appMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(message)));
}

/// Opens a buckme:// link: friend invites and shared posts/stories.
void _openDeepLink(Uri uri) {
  final nav = appNavigatorKey.currentState;
  if (nav == null) return;
  openBuckmeLink(nav, uri, onUnavailable: _linkUnavailable);
}

/// Listens for buckme:// links, from launch and while running.
Future<void> _handleDeepLinks() async {
  final links = AppLinks();
  // While running (and after a cold start, see below).
  links.uriLinkStream.listen(_openDeepLink);
  // Cold start: the link that launched the app. The navigator only exists
  // after the first frames, so retry briefly before giving up.
  final Uri? initial = await links.getInitialLink();
  if (initial == null || initial.scheme != buckmeLinkScheme) return;
  for (var i = 0; i < 40; i++) {
    final nav = appNavigatorKey.currentState;
    if (nav != null && nav.widget.observers.isNotEmpty) {
      _openDeepLink(initial);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Color(0xFF000000),
    statusBarIconBrightness: Brightness.light,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: Color(0xFF000000),
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  await AppData().init();
  // Prefer the on-device road graph whenever it is already downloaded; the
  // check is async and must never hold up startup.
  unawaited(offlineRouterInstance
      .isReady()
      .then((ready) => AppData().applyRoutingMode(roadGraphReady: ready)));
  await NotificationService.instance.init();
  // Notification taps open the matching screen (e.g. a tip opens /tips).
  // Retries briefly: a tap that launched the app arrives before the
  // navigator has built its first route.
  NotificationService.instance.onOpenRoute = (route) async {
    for (var i = 0; i < 40; i++) {
      final nav = appNavigatorKey.currentState;
      if (nav != null && nav.widget.observers.isNotEmpty) {
        nav.pushNamed(route);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  };
  // Friend invites and shared posts/stories (buckme://add, buckme://post,
  // buckme://story): from a cold start or while the app is running.
  unawaited(_handleDeepLinks());
  unawaited(LiveLocationService.instance.start());
  unawaited(ProximityAlertService.instance.start());
  unawaited(NoSpendService.instance.start());
  // Once a day, if enabled: let the local model write a tip and notify it.
  // Runs only when a chat model is ready, so it never blocks startup.
  unawaited(TipService.instance.maybeAutoTip());
  // Stay reachable to friends (incoming friend requests and stories) for
  // as long as the app runs.
  unawaited(FriendService.instance.start(name: AppData.instance.userName));
  // Keep the offline road map downloaded and updated in the background
  // whenever the phone has internet; notifications report the progress.
  unawaited(RoadMapSync.instance.start());
  // Install extension updates in the background (immediately when stale,
  // then every 6 hours while the app runs).
  unawaited(ExtensionUpdateService.instance.start());
  // Warm the extension interpreter off the first frame.
  unawaited(ExtensionRuntime.instance.warmup());
  runApp(const BuckMeApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(UpdateService.instance.autoCheckAndInstall(appNavigatorKey));
  });
}

class BuckMeApp extends StatelessWidget {
  const BuckMeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: AppData.instance,
      child: AppGate(
        child: MaterialApp(
      title: 'BuckMe',
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      scaffoldMessengerKey: appMessengerKey,
      theme: AppTheme.dark,
      initialRoute: '/splash',
      onGenerateRoute: (settings) {
        Widget page;
        // Routes may arrive with a query string (e.g. from a notification
        // payload like /chat?peer=…), so switch on the bare path.
        final uri = settings.name == null
            ? null
            : Uri.tryParse(settings.name!);
        final path = uri?.path ?? settings.name;
        final query = uri?.queryParameters ?? const <String, String>{};
        switch (path) {
          case '/splash':
            page = const SplashScreen();
            break;
          case '/onboarding':
            page = const OnboardingScreen();
            break;
          case '/':
            page = const HomeScreen();
            break;
          case '/story-viewer': {
            final group = query['group'];
            final story = query['story'];
            final arg = settings.arguments;
            final argMap = arg is Map
                ? arg.map((k, v) => MapEntry(k.toString(), v))
                : const <String, Object?>{};
            page = StoryViewerScreen(
              startKey: group ??
                  argMap['group']?.toString() ??
                  (arg is String ? arg : null),
              startStoryId:
                  story ?? argMap['story']?.toString(),
            );
            break;
          }
          case '/messages':
            page = const MessagesScreen();
            break;
          case '/chat': {
            final args = settings.arguments;
            final argMap = args is Map
                ? args.map((k, v) => MapEntry(k.toString(), v))
                : const <String, Object?>{};
            String pick(String key) {
              final fromQuery = query[key];
              if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;
              return argMap[key]?.toString() ?? '';
            }

            page = ChatScreen(
              peerId: pick('peer'),
              groupId: pick('group'),
              friendName: pick('name'),
              friendHandle: pick('handle'),
            );
            break;
          }
          case '/post-viewer': {
            final arg = settings.arguments;
            page = arg is FeedMoment
                ? PostViewerScreen(moment: arg)
                : const Scaffold(
                    backgroundColor: AppTheme.bg,
                    body: SizedBox.shrink(),
                  );
            break;
          }
          case '/checking':
            page = const CheckingScreen();
            break;
          case '/savings':
            page = const SavingsScreen();
            break;
          case '/buck-yourself':
            page = const BuckYourselfScreen();
            break;
          case '/transactions':
            page = const TransactionsScreen();
            break;
          case '/atm':
            page = AtmScreen(
              focus: settings.arguments is ({double lat, double lng})
                  ? settings.arguments as ({double lat, double lng})
                  : null,
            );
            break;
          case '/settings':
            page = const SettingsScreen();
            break;
          case '/scan-receipt':
            page = const ScanReceiptScreen();
            break;
          case '/spending':
            page = const SpendingScreen();
            break;
          case '/add-spending':
            page = const AddSpendingScreen();
            break;
          case '/backup':
            page = const BackupScreen();
            break;
          case '/reminders':
            page = const RemindersScreen();
            break;
          case '/updates':
            page = const UpdatesScreen();
            break;
          case '/insights':
            page = const InsightsScreen();
            break;
          case '/receipts':
            page = const ReceiptArchiveScreen();
            break;
          case '/goals-plus':
            page = const GoalsPlusScreen();
            break;
          case '/budgets':
            page = const BudgetScreen();
            break;
          case '/kiddo':
            page = const KiddoScreen();
            break;
          case '/ask-buck':
            page = const AskBuckScreen();
            break;
          case '/ai-tools':
            page = const AiToolsScreen();
            break;
          case '/models':
            page = const ModelManagementScreen();
            break;
          case '/chat-model':
            page = const ChatModelScreen();
            break;
          case '/tips':
            page = const TipsScreen();
            break;
          case '/friends':
            page = FriendsScreen(
              invite: settings.arguments
                      is ({String peerId, String name, String handle})
                  ? settings.arguments
                      as ({String peerId, String name, String handle})
                  : null,
            );
            break;
          case '/price-compare':
            page = const PriceCompareScreen();
            break;
          case '/errands':
            page = const ErrandsScreen();
            break;
          case '/community':
            page = const CommunityScreen();
            break;
          case '/help':
            page = const HelpScreen();
            break;
          case '/safety':
            page = const SafetyScreen();
            break;
          case '/extensions':
            page = const ExtensionsScreen();
            break;
          case '/marketplace': {
            final arg = settings.arguments;
            page = MarketplaceScreen(
              request: arg is MarketplaceRequest ? arg : null,
            );
            break;
          }
          case '/extension': {
            final id = settings.arguments is String
                ? settings.arguments as String
                : query['id'] ?? '';
            page = ExtensionScreen(extensionId: id);
            break;
          }
          case '/carpool':
            page = const CarpoolScreen();
            break;
          case '/bulk-pool':
            page = const BulkPoolScreen();
            break;
          case '/no-spend':
            page = const NoSpendScreen();
            break;
          case '/sou-sou':
            page = const SouSouScreen();
            break;
          case '/receipt-split':
            page = ReceiptSplitScreen(
              receipt: settings.arguments is Receipt
                  ? settings.arguments as Receipt
                  : null,
            );
            break;
          case '/commute':
            page = const CommuteScreen();
            break;
          case '/offline-packs':
            page = const OfflinePacksScreen();
            break;
          case '/offline-packs-preview': {
            final pack = settings.arguments is OfflinePack
                ? settings.arguments as OfflinePack
                : null;
            page = pack == null
                ? const OfflinePacksScreen()
                : OfflinePackPreviewScreen(pack: pack);
            break;
          }
          default:
            page = const HomeScreen();
        }
        return PageRouteBuilder(
          settings: settings,
          pageBuilder: (_, __, ___) => page,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final fade = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
            final slide = Tween<Offset>(begin: const Offset(0.06, 0), end: Offset.zero).animate(fade);
            return FadeTransition(
              opacity: fade,
              child: SlideTransition(position: slide, child: child),
            );
          },
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 220),
        );
      },
      ),
      ),
    );
  }
}
