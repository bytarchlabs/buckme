// Creates location stories and delivers them to friends.
//
// The photo is degraded to a small JPEG before it is embedded (see
// StoryImage): a story has to fit comfortably through a WebRTC data channel.

import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/social.dart';

import 'friend_service.dart';
import 'story_image.dart';

class StoryService {
  StoryService._();
  static final StoryService instance = StoryService._();

  /// Builds a story at a place, shrinking [photo] when one is given, keeps it
  /// locally and shares it with friends.
  ///
  /// Returns the number of friends it was sent to (0 when nobody is
  /// connected; the story is still saved).
  Future<int> publish({
    required StoryPlace place,
    required String placeName,
    required String address,
    required double lat,
    required double lng,
    required String caption,
    Uint8List? photo,
  }) async {
    String? image;
    if (photo != null && photo.isNotEmpty) {
      final degraded = degradeStoryImage(photo);
      image = degraded?.base64;
    }
    final story = Story(
      id: const Uuid().v4(),
      author: AppData.instance.userName,
      authorPeerId: AppData.instance.peerId,
      place: place,
      placeName: placeName,
      address: address,
      lat: lat,
      lng: lng,
      caption: caption.trim(),
      timestamp: DateTime.now().millisecondsSinceEpoch,
      imageBase64: image,
      mine: true,
    );
    final list = List<Story>.from(AppData.instance.stories)..insert(0, story);
    await AppData.instance.setStories(list);
    return FriendService.instance.shareStory(story);
  }

  /// Saves a story a friend sent.
  Future<void> receive(Story story) async {
    final list = List<Story>.from(AppData.instance.stories)
      ..removeWhere((s) => s.id == story.id)
      ..insert(0, story.copyWith(mine: false));
    await AppData.instance.setStories(list);
  }

  Future<void> delete(String id) async {
    final list = List<Story>.from(AppData.instance.stories)
      ..removeWhere((s) => s.id == id);
    await AppData.instance.setStories(list);
  }
}
