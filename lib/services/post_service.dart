// Creates public posts and delivers them to peers.
//
// A public post lasts 24 hours. Its optional photo is degraded to a small
// JPEG (see StoryImage) before sharing so it fits through the peer network.
// Posts are not limited to friends: they are broadcast to connected phones,
// nearby devices and the gossip relay so anyone on BuckMe can receive them.

import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/models/post.dart';

import 'friend_service.dart';
import 'story_image.dart';
import 'story_service.dart';

class PostService {
  PostService._();
  static final PostService instance = PostService._();

  /// Builds a public post, keeps it locally for 24 hours and shares it.
  ///
  /// Pass the map spot's [placeName], [address] and coordinates when posting
  /// from a place; all are optional.
  ///
  /// Returns how many phones it was sent to directly (0 when nobody is
  /// reachable right now; the post is still saved and queued for the relay).
  Future<int> publish({
    required String text,
    Uint8List? photo,
    String placeName = '',
    String address = '',
    double? lat,
    double? lng,
  }) async {
    // Posts are public, so they belong to the social extensions: refuse
    // when none of them is installed.
    if (!StoryService.canSharePublicStory) {
      throw StateError('Install the Feed or Community extension to post');
    }
    String? image;
    if (photo != null && photo.isNotEmpty) {
      final degraded = degradeStoryImage(photo);
      image = degraded?.base64;
    }
    var cleanText = text.trim();
    if (cleanText.length > Post.maxLength) {
      cleanText = cleanText.substring(0, Post.maxLength);
    }
    if (cleanText.isEmpty && image == null) {
      throw ArgumentError('Add some text or a photo first');
    }
    var cleanPlace = placeName.trim();
    if (cleanPlace.length > Post.maxPlaceLength) {
      cleanPlace = cleanPlace.substring(0, Post.maxPlaceLength);
    }
    var cleanAddress = address.trim();
    if (cleanAddress.length > Post.maxPlaceLength) {
      cleanAddress = cleanAddress.substring(0, Post.maxPlaceLength);
    }
    final coordsOk = lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
    final name = AppData.instance.userName.trim();
    final handle = AppData.instance.userHandle
        .trim()
        .replaceFirst(RegExp(r'^@+'), '');
    final post = Post(
      id: const Uuid().v4(),
      author: name.isEmpty ? 'BuckMe user' : name,
      authorHandle: handle,
      authorPeerId: FriendService.instance.myPeerId,
      text: cleanText,
      timestamp: DateTime.now().millisecondsSinceEpoch,
      imageBase64: image,
      mine: true,
      placeName: cleanPlace,
      address: cleanAddress,
      lat: coordsOk ? lat : null,
      lng: coordsOk ? lng : null,
    );
    final list = List<Post>.from(AppData.instance.posts)..insert(0, post);
    await AppData.instance.setPosts(list);
    return FriendService.instance.sharePost(post);
  }

  /// Saves a public post received from another peer (or imported).
  Future<void> receive(Post post) async {
    final list = List<Post>.from(AppData.instance.allPosts)
      ..removeWhere((p) => p.id == post.id)
      ..insert(0, post.copyWith(mine: false));
    await AppData.instance.setPosts(list);
  }

  /// Deletes a post. Own posts are removed everywhere (locally, directly and
  /// through the relay); other people's are only hidden on this phone.
  Future<void> delete(String id) async {
    Post? existing;
    for (final p in AppData.instance.allPosts) {
      if (p.id == id) {
        existing = p;
        break;
      }
    }
    if (existing == null) return;
    final myId = FriendService.instance.myPeerId;
    if (existing.mine || (myId.isNotEmpty && existing.authorPeerId == myId)) {
      await FriendService.instance.removePost(id);
      return;
    }
    final list = List<Post>.from(AppData.instance.allPosts)
      ..removeWhere((p) => p.id == id);
    await AppData.instance.setPosts(list);
  }
}
