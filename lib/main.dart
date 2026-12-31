import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/offline_pack_service.dart';
import 'package:buckme_savings/services/offline_router.dart';
import 'package:buckme_savings/services/road_map_sync.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/services/proximity_alert_service.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/models/media_link.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/cast_service.dart';
import 'package:buckme_savings/services/extension_task_service.dart';
import 'package:buckme_savings/screens/splash_screen.dart';
import 'package:buckme_savings/screens/onboarding_screen.dart';
import 'package:buckme_savings/screens/home_screen.dart';
import 'package:buckme_savings/screens/story_viewer_screen.dart';
import 'package:buckme_savings/screens/post_viewer_screen.dart';
import 'package:buckme_savings/screens/chat_screen.dart';
import 'package:buckme_savings/screens/buck_yourself_screen.dart';
import 'package:buckme_savings/screens/atm_screen.dart';
import 'package:buckme_savings/screens/settings_screen.dart';
import 'package:buckme_savings/screens/scan_receipt_screen.dart';
import 'package:buckme_savings/screens/backup_screen.dart';
import 'package:buckme_savings/screens/kiddo_screen.dart';
import 'package:buckme_savings/screens/model_management_screen.dart';
import 'package:buckme_savings/screens/chat_model_screen.dart';
import 'package:buckme_savings/screens/extensions_screen.dart';
import 'package:buckme_savings/screens/extension_screen.dart';
import 'package:buckme_savings/screens/marketplace_screen.dart';
import 'package:buckme_savings/extensions/runtime.dart';
import 'package:buckme_savings/extractors/site_extractors.dart';
import 'package:buckme_savings/services/youtube_native.dart';
import 'package:buckme_savings/services/media_settings.dart';
import 'package:buckme_savings/services/extension_update_service.dart';
import 'package:buckme_savings/services/extension_defaults_service.dart';
import 'package:buckme_savings/screens/offline_packs_screen.dart';
import 'package:buckme_savings/screens/offline_pack_preview_screen.dart';
import 'package:buckme_savings/widgets/app_gate.dart';
import 'package:buckme_savings/services/update_service.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/services/tip_service.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/deep_links.dart';
import 'package:buckme_savings/services/navigator_key.dart';

export 'package:buckme_savings/services/navigator_key.dart'
    show appNavigatorKey;

/// Lets deep links report a link whose content is gone.
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Task name of the periodic extension update check.
const String _extensionUpdateTask = 'extension-updates';

/// WorkManager entrypoint, run in a headless isolate while the app is closed:
/// checks the extension registry and installs updates, then notifies.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == 'ext-background') {
      try {
        final config = inputData?['config']?.toString() ?? '';
        if (config.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          final raw = prefs.getString(config);
          if (raw != null && raw.isNotEmpty) {
            final cfg = jsonDecode(raw);
            if (cfg is Map) {
              final url = (cfg['url'] ?? '').toString();
              final method = (cfg['method'] ?? 'GET').toString().toUpperCase();
              final postBody = (cfg['postBody'] ?? '').toString();
              if (url.isNotEmpty) {
                final uri = Uri.tryParse(url);
                if (uri != null) {
                  String note = '';
                  try {
                    final res = method == 'POST'
                        ? await http
                            .post(uri, body: postBody)
                            .timeout(const Duration(seconds: 25))
                        : await http
                            .get(uri)
                            .timeout(const Duration(seconds: 25));
                    note = 'HTTP ' + res.statusCode.toString();
                    final snippet = res.body.replaceAll(
                        RegExp(r'\s+'), ' ');
                    if (snippet.isNotEmpty) {
                      note += ' - ' +
                          (snippet.length > 120
                              ? snippet.substring(0, 120)
                              : snippet);
                    }
                  } catch (e) {
                    note = 'Task ran (request failed)';
                  }
                  final title = (cfg['title'] ?? '').toString();
                  final body = (cfg['body'] ?? '').toString();
                  await NotificationService.instance.show(
                    title: title.isEmpty ? 'Background task' : title,
                    body: body.isEmpty ? note : (body + ' - ' + note),
                    id: config.hashCode.remainder(100000).abs(),
                  );
                }
              }
            }
          }
        }
      } catch (_) {}
    }
    if (task == _extensionUpdateTask) {
      try {
        final updated = await ExtensionUpdateService.instance.checkNow();
        if (updated > 0) {
          await NotificationService.instance.show(
            title: 'Extensions updated',
            body: updated == 1
                ? '1 extension was updated in the background.'
                : '$updated extensions were updated in the background.',
            id: 4242,
          );
        }
      } catch (_) {}
    }
    return true;
  });
}

/// Registers the periodic extension update task (Android only). WorkManager
/// runs it in the background - even when the app is closed - at most every
/// 15 minutes, and the OS may delay it further under Doze.
Future<void> _startBackgroundWork() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await Workmanager().initialize(callbackDispatcher);
    await Workmanager().registerPeriodicTask(
      _extensionUpdateTask,
      _extensionUpdateTask,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  } catch (_) {}
}

void _linkUnavailable(String message) {
  appMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(message)));
}

/// Opens a buckme:// link: friend invites and shared posts/stories.
Uri? _lastDeepLink;
DateTime? _lastDeepLinkAt;

void _openDeepLink(Uri uri) {
  // The stream and the initial link can both carry the launching intent:
  // handle each link once.
  final now = DateTime.now();
  final last = _lastDeepLinkAt;
  if (uri == _lastDeepLink &&
      last != null &&
      now.difference(last) < const Duration(seconds: 5)) {
    return;
  }
  _lastDeepLink = uri;
  _lastDeepLinkAt = now;
  unawaited(_openDeepLinkWhenReady(uri));
}

/// Pushes the link once the navigator exists: a link that launched the app
/// arrives before the first frame.
Future<void> _openDeepLinkWhenReady(Uri uri) async {
  for (var i = 0; i < 40; i++) {
    final nav = appNavigatorKey.currentState;
    if (nav != null) {
      debugPrint('deep link $uri');
      openBuckmeLink(nav, uri, onUnavailable: _linkUnavailable);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  debugPrint('deep link dropped: navigator never became ready ($uri)');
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
  _openDeepLink(initial);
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
  // Configure the Chromecast receiver before any media player can be opened.
  try {
    await CastService.instance.initialize();
  } catch (_) {
    // The Cast button stays hidden when the platform support is unavailable.
  }
  // Prefer the on-device road graph whenever it is already downloaded; the
  // check is async and must never hold up startup.
  unawaited(offlineRouterInstance
      .isReady()
      .then((ready) => AppData().applyRoutingMode(roadGraphReady: ready)));
  await NotificationService.instance.init();
  // Extension installs show their progress in the root messenger.
  ExtensionTaskService.instance.messengerKey = appMessengerKey;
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
  // Install the catalog's default extensions once, before the user opens
  // the marketplace.
  unawaited(ExtensionDefaultsService.instance.installDefaultsIfNeeded());
  // Make sure there is a chat model: reuse an installed one, otherwise
  // download the small default in the background (unless the user opted
  // out). Nothing is bundled in the APK.
  unawaited(EdgeChatService.instance.ensureDefaultModelIfNeeded());
  // Warm the extension interpreter off the first frame.
  unawaited(ExtensionRuntime.instance.warmup());
  // Periodic extension updates while the app is closed (WorkManager).
  unawaited(_startBackgroundWork());
  // YouTube resolving on Android goes through the NewPipe bridge.
  youtubeNativeResolver = YoutubeNative.resolve;
  await MediaSettings.load();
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
        // payload like /chat?peer=â€¦), so switch on the bare path.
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
          case '/buck-yourself':
            page = const BuckYourselfScreen();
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
          case '/backup':
            page = const BackupScreen();
            break;
          case '/kiddo':
            page = const KiddoScreen();
            break;
          case '/models':
            page = const ModelManagementScreen();
            break;
          case '/chat-model':
            page = const ChatModelScreen();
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
            final arg = settings.arguments;
            var id = query['id'] ?? '';
            MediaOpenRequest? media;
            if (arg is String) {
              id = arg;
            } else if (arg is Map) {
              id = (arg['id'] ?? id).toString();
              final rawMedia = arg['media'];
              if (rawMedia is MediaOpenRequest) {
                media = rawMedia;
              } else if (rawMedia is Map) {
                media = MediaOpenRequest.fromMap(rawMedia);
              }
            }
            page = ExtensionScreen(extensionId: id, media: media);
            break;
          }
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

