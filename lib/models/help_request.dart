// Help requests: a friend asks the circle for something specific - a ride,
// a borrowed item, a hand with a task or a recommendation - and whoever can
// help answers. Requests are broadcast the same way as errands and expire.
//
// This is the "help" half of the community system: local listings (buy and
// sell) come later.

import 'dart:convert';

/// What kind of help is being asked for.
enum HelpKind { ride, borrow, assist, recommend }

/// Where a request is in its life.
enum HelpStatus { open, offered, done }

class HelpRequest {
  const HelpRequest({
    required this.id,
    required this.kind,
    required this.title,
    this.detail = '',
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
    required this.updatedAt,
    this.status = HelpStatus.open,
    this.offeredBy,
    this.offeredByName,
    this.doneAt,
  });

  /// How long a request stays visible.
  static const Duration lifetime = Duration(hours: 48);

  static const int maxTitleLength = 80;
  static const int maxDetailLength = 300;

  final String id;
  final HelpKind kind;

  /// What is needed, e.g. "Ride to the airport".
  final String title;

  /// Extra context, e.g. "Friday 6am, two bags".
  final String detail;

  /// Peer id (and display name) of whoever asked.
  final String createdBy;
  final String createdByName;
  final int createdAt;

  /// Last change time; newer updates win when syncing.
  final int updatedAt;

  final HelpStatus status;

  /// Who offered help, once someone answered.
  final String? offeredBy;
  final String? offeredByName;
  final int? doneAt;

  bool get isLive {
    if (status == HelpStatus.done) {
      // Done requests stay visible for an hour, then drop off.
      return doneAt != null &&
          DateTime.now().millisecondsSinceEpoch - doneAt! < 3600000;
    }
    return DateTime.now().millisecondsSinceEpoch - createdAt <
        lifetime.inMilliseconds;
  }

  bool get isOpen => status == HelpStatus.open;

  /// Human label for the kind.
  String get kindLabel => switch (kind) {
        HelpKind.ride => 'Ride',
        HelpKind.borrow => 'Borrow',
        HelpKind.assist => 'A hand',
        HelpKind.recommend => 'Recommend',
      };

  HelpRequest copyWith({
    int? updatedAt,
    HelpStatus? status,
    String? offeredBy,
    String? offeredByName,
    int? doneAt,
  }) =>
      HelpRequest(
        id: id,
        kind: kind,
        title: title,
        detail: detail,
        createdBy: createdBy,
        createdByName: createdByName,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        status: status ?? this.status,
        offeredBy: offeredBy ?? this.offeredBy,
        offeredByName: offeredByName ?? this.offeredByName,
        doneAt: doneAt ?? this.doneAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'title': title,
        'detail': detail,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'status': status.name,
        if (offeredBy != null) 'offered_by': offeredBy,
        if (offeredByName != null) 'offered_by_name': offeredByName,
        if (doneAt != null) 'done_at': doneAt,
      };

  factory HelpRequest.fromJson(Map<String, dynamic> j) {
    int ts(String key) {
      final raw = j[key];
      return raw is num
          ? raw.toInt()
          : int.tryParse(raw?.toString() ?? '') ?? 0;
    }

    final kind = HelpKind.values.firstWhere(
      (k) => k.name == (j['kind']?.toString() ?? ''),
      orElse: () => HelpKind.assist,
    );
    final status = HelpStatus.values.firstWhere(
      (s) => s.name == (j['status']?.toString() ?? ''),
      orElse: () => HelpStatus.open,
    );
    final rawTitle = j['title']?.toString() ?? '';
    final rawDetail = j['detail']?.toString() ?? '';
    return HelpRequest(
      id: j['id']?.toString() ?? '',
      kind: kind,
      title: rawTitle.length > maxTitleLength
          ? rawTitle.substring(0, maxTitleLength)
          : rawTitle,
      detail: rawDetail.length > maxDetailLength
          ? rawDetail.substring(0, maxDetailLength)
          : rawDetail,
      createdBy: (j['created_by']?.toString() ?? '').trim(),
      createdByName: j['created_by_name']?.toString() ?? '',
      createdAt: ts('created_at'),
      updatedAt: ts('updated_at'),
      status: status,
      offeredBy: j['offered_by']?.toString(),
      offeredByName: j['offered_by_name']?.toString(),
      doneAt: j['done_at'] is num ? (j['done_at'] as num).toInt() : null,
    );
  }

  static String encode(List<HelpRequest> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<HelpRequest> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => HelpRequest.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
