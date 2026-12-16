import 'package:flutter/foundation.dart';

import '../../core/platform/app_platform.dart';

/// One accepted member of an ecosystem.
@immutable
class EcosystemMember {
  const EcosystemMember({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.joinedAt,
  });

  final String deviceId;
  final String name;
  final AppPlatform platform;
  final DateTime joinedAt;

  EcosystemMember copyWith({String? name, AppPlatform? platform}) {
    return EcosystemMember(
      deviceId: deviceId,
      name: name ?? this.name,
      platform: platform ?? this.platform,
      joinedAt: joinedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'name': name,
    'platform': platform.storageKey,
    'joinedAt': joinedAt.millisecondsSinceEpoch,
  };

  factory EcosystemMember.fromJson(Map<String, Object?> json) {
    return EcosystemMember(
      deviceId: json['deviceId']! as String,
      name: (json['name'] as String?) ?? 'Unknown device',
      platform: AppPlatformInfo.fromStorageKey(json['platform'] as String?),
      joinedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['joinedAt'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}

/// An independent ecosystem: its own identity, membership and Amethyst Table.
@immutable
class Ecosystem {
  const Ecosystem({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.createdBy,
    required this.revision,
    required this.members,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final String createdBy;

  /// Monotonic membership revision used to ignore stale membership syncs.
  final int revision;
  final List<EcosystemMember> members;

  bool contains(String deviceId) =>
      members.any((member) => member.deviceId == deviceId);

  EcosystemMember? member(String deviceId) {
    for (final EcosystemMember member in members) {
      if (member.deviceId == deviceId) return member;
    }
    return null;
  }

  Ecosystem withMembership(List<EcosystemMember> next, {int? revision}) {
    return Ecosystem(
      id: id,
      name: name,
      createdAt: createdAt,
      createdBy: createdBy,
      revision: revision ?? this.revision + 1,
      members: List<EcosystemMember>.unmodifiable(next),
    );
  }

  Ecosystem copyWith({
    String? name,
    int? revision,
    List<EcosystemMember>? members,
  }) {
    return Ecosystem(
      id: id,
      name: name ?? this.name,
      createdAt: createdAt,
      createdBy: createdBy,
      revision: revision ?? this.revision,
      members: members ?? this.members,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'createdBy': createdBy,
    'revision': revision,
    'members': [for (final member in members) member.toJson()],
  };

  factory Ecosystem.fromJson(Map<String, Object?> json) {
    final Object? members = json['members'];
    return Ecosystem(
      id: json['id']! as String,
      name: (json['name'] as String?) ?? 'Ecosystem',
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
      createdBy: (json['createdBy'] as String?) ?? '',
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      members: List<EcosystemMember>.unmodifiable([
        if (members is List)
          for (final Object? item in members)
            if (item is Map)
              EcosystemMember.fromJson(Map<String, Object?>.from(item)),
      ]),
    );
  }
}
