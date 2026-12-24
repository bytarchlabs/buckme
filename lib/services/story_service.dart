// Creates location stories and delivers them to friends.
//
// The photo is degraded to a small JPEG before it is embedded (see
// StoryImage): a story has to fit comfortably through a WebRTC data channel.

import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/models/social.dart';

import 'friend_service.dart';
import 'story_image.dart';

class StoryService {
  StoryService._();
  static final StoryService instance = StoryService._();

  /// The extensions whose presence provides the social surfaces (Feed,
  /// Community board). A public story can only be created while one of them
  /// is installed and enabled.
  static const List<String> publicStoryProviders = [
    'com.example.feed',
    'com.example.community',
    'com.example.social',
  ];

  /// True when a public story may be created (see [publicStoryProviders]).
  /// Synchronous because the manager keeps its records in memory once loaded.
  static bool get canSharePublicStory => publicStoryProviders
      .any((id) => ExtensionManager.instance.hasEnabled(id));

  /// Builds a story at a place, shrinking [photo] when one is given, keeps it
  /// locally and, when [isPublic] is true, shares it with friends/peers.
  ///
  /// Returns the number of phones it was sent to (0 when local-only or when
  /// nobody is reachable; the story is still saved).
  Future<int> publish({
    required StoryPlace place,
    required String placeName,
    required String address,
    required double lat,
    required double lng,
    required String caption,
    Uint8List? photo,
    bool isPublic = true,
  }) async {
    // A public story is a social feature: it is only allowed while one of
    // the extensions that provides the social surfaces is installed. Local
    // stories never leave the phone and are always allowed.
    if (isPublic && !canSharePublicStory) {
      throw StateError('Install the Feed or Community extension to share');
    }
    String? image;
    if (photo != null && photo.isNotEmpty) {
      final degraded = degradeStoryImage(photo);
      image = degraded?.base64;
    }
    var cleanCaption = caption.trim();
    if (cleanCaption.length > Story.maxCaptionLength) {
      cleanCaption = cleanCaption.substring(0, Story.maxCaptionLength);
    }
    if (cleanCaption.isEmpty && image == null) {
      throw ArgumentError('Add a caption or a photo first');
    }
    var cleanPlace = placeName.trim();
    if (cleanPlace.length > Story.maxPlaceLength) {
      cleanPlace = cleanPlace.substring(0, Story.maxPlaceLength);
    }
    var cleanAddress = address.trim();
    if (cleanAddress.length > Story.maxAddressLength) {
      cleanAddress = cleanAddress.substring(0, Story.maxAddressLength);
    }
    final story = Story(
      id: const Uuid().v4(),
      author: AppData.instance.userName,
      authorPeerId: FriendService.instance.myPeerId,
      place: place,
      placeName: cleanPlace,
      address: cleanAddress,
      lat: lat,
      lng: lng,
      caption: cleanCaption,
      timestamp: DateTime.now().millisecondsSinceEpoch,
      imageBase64: image,
      mine: true,
      isPublic: isPublic,
    );
    final list = List<Story>.from(AppData.instance.stories)..insert(0, story);
    await AppData.instance.setStories(list);
    if (!isPublic) return 0;
    return FriendService.instance.shareStory(story);
  }

  /// Saves a story a friend sent.
  Future<void> receive(Story story) async {
    final list = List<Story>.from(AppData.instance.allStories)
      ..removeWhere((s) => s.id == story.id)
      ..insert(0, story.copyWith(mine: false));
    await AppData.instance.setStories(list);
  }

  /// Deletes a story. Own stories are removed everywhere (locally, directly
  /// and through the relay); other people's are only hidden on this phone.
  Future<void> delete(String id) async {
    Story? existing;
    for (final s in AppData.instance.allStories) {
      if (s.id == id) {
        existing = s;
        break;
      }
    }
    if (existing == null) return;
    final myId = FriendService.instance.myPeerId;
    if (existing.mine || (myId.isNotEmpty && existing.authorPeerId == myId)) {
      await FriendService.instance.removeStory(id);
      return;
    }
    final list = List<Story>.from(AppData.instance.allStories)
      ..removeWhere((s) => s.id == id);
    await AppData.instance.setStories(list);
  }
}
