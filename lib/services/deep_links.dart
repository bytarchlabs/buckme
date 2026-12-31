// Opening buckme:// links inside the app.
//
// The same links arrive from outside (Android intents, handled by main.dart)
// and from inside (a link written in a chat message), so the routing lives
// here once and both callers share it.

import 'package:flutter/widgets.dart';

import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/models/media_link.dart';
import 'package:buckme_savings/models/post.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/screens/marketplace_screen.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/friend_service.dart';

/// The scheme every in-app link uses (`buckme://add`, `buckme://post`,
/// `buckme://story`, `buckme://extension`, `buckme://media`).
const String buckmeLinkScheme = 'buckme';

/// Opens a buckme:// link on [navigator].
///
/// Returns false when the link isn't a BuckMe link or its content is gone;
/// [onUnavailable] is told why in the latter case.
bool openBuckmeLink(
  NavigatorState navigator,
  Uri uri, {
  void Function(String message)? onUnavailable,
}) {
  if (uri.scheme != buckmeLinkScheme) return false;
  final link = uri.toString();
  switch (uri.host) {
    case 'add':
      final invite = FriendService.parseInvite(link);
      if (invite == null) return false;
      // The Friends screen is an extension now: land on the Marketplace,
      // where the Friends extension is listed and can be installed.
      navigator.pushNamed('/marketplace');
      return true;
    case 'post':
      final id = Post.idFromLink(link);
      final post = id == null ? null : FeedService.findById(id);
      if (post == null) {
        onUnavailable?.call('This post is no longer available');
        return false;
      }
      navigator.pushNamed('/post-viewer', arguments: post);
      return true;
    case 'story':
      final id = Story.idFromLink(link);
      final story = id == null ? null : FeedService.findById(id, story: true);
      if (story == null) {
        onUnavailable?.call('This story is no longer available');
        return false;
      }
      navigator.pushNamed('/story-viewer', arguments: {
        'group': story.storyKey,
        'story': story.storyId,
      });
      return true;
    case 'extension':
      // buckme://extension?repo=owner/name[&id=com.example.weather]
      // or buckme://extension?url=https://example.com/extensions/manifest.json
      // (also accepts a GitHub link in ?url= or /owner/name).
      final parsed = ExtensionRegistry.parseInstallLink(link);
      if (parsed == null) {
        onUnavailable?.call('That extension link is not valid');
        return false;
      }
      navigator.pushNamed('/marketplace',
          arguments: MarketplaceRequest(
            repo: parsed.source,
            extensionId: parsed.extensionId,
          ));
      return true;
    case 'media':
      // buckme://media?extension=id&provider=id&url=...
      final request = MediaOpenRequest.fromUri(uri);
      if (request == null || !request.isValid) {
        onUnavailable?.call('That media link is not valid');
        return false;
      }
      navigator.pushNamed('/extension', arguments: {
        'id': request.extensionId,
        'media': request,
      });
      return true;
  }
  return false;
}
