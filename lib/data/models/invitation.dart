import 'package:flutter/foundation.dart';

import '../../core/platform/app_platform.dart';
import 'ecosystem.dart';

enum InvitationStatus { pending, accepted, rejected, cancelled, expired }

/// An invitation belongs to exactly one ecosystem and one receiving device.
///
/// Accepting an invitation never grants membership in any other ecosystem.
@immutable
class Invitation {
  const Invitation({
    required this.id,
    required this.ecosystemId,
    required this.ecosystemName,
    required this.fromDeviceId,
    required this.fromDeviceName,
    required this.toDeviceId,
    required this.createdAt,
    required this.expiresAt,
    required this.members,
    this.revision = 1,
    this.ecosystemCreatedAt,
    this.createdBy,
    this.direction = InvitationDirection.incoming,
    this.status = InvitationStatus.pending,
  });

  final String id;
  final String ecosystemId;
  final String ecosystemName;
  final String fromDeviceId;
  final String fromDeviceName;
  final String toDeviceId;
  final DateTime createdAt;
  final DateTime expiresAt;
  final List<EcosystemMember> members;

  /// Membership revision the ecosystem had when the invite was sent.
  final int revision;
  final DateTime? ecosystemCreatedAt;
  final String? createdBy;
  final InvitationDirection direction;
  final InvitationStatus status;

  bool get isPending =>
      status == InvitationStatus.pending && DateTime.now().isBefore(expiresAt);

  bool get isIncoming => direction == InvitationDirection.incoming;

  Invitation copyWith({InvitationStatus? status}) {
    return Invitation(
      id: id,
      ecosystemId: ecosystemId,
      ecosystemName: ecosystemName,
      fromDeviceId: fromDeviceId,
      fromDeviceName: fromDeviceName,
      toDeviceId: toDeviceId,
      createdAt: createdAt,
      expiresAt: expiresAt,
      members: members,
      revision: revision,
      ecosystemCreatedAt: ecosystemCreatedAt,
      createdBy: createdBy,
      direction: direction,
      status: status ?? this.status,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'ecosystemId': ecosystemId,
    'ecosystemName': ecosystemName,
    'fromDeviceId': fromDeviceId,
    'fromDeviceName': fromDeviceName,
    'toDeviceId': toDeviceId,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'expiresAt': expiresAt.millisecondsSinceEpoch,
    'members': [for (final member in members) member.toJson()],
    'revision': revision,
    'ecosystemCreatedAt': ecosystemCreatedAt?.millisecondsSinceEpoch,
    'createdBy': createdBy,
    'direction': direction.name,
    'status': status.name,
  };

  factory Invitation.fromJson(Map<String, Object?> json) {
    final Object? members = json['members'];
    return Invitation(
      id: json['id']! as String,
      ecosystemId: json['ecosystemId']! as String,
      ecosystemName: (json['ecosystemName'] as String?) ?? 'Ecosystem',
      fromDeviceId: (json['fromDeviceId'] as String?) ?? '',
      fromDeviceName: (json['fromDeviceName'] as String?) ?? 'Unknown device',
      toDeviceId: (json['toDeviceId'] as String?) ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num?)?.toInt() ?? 0,
      ),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        (json['expiresAt'] as num?)?.toInt() ?? 0,
      ),
      members: List<EcosystemMember>.unmodifiable([
        if (members is List)
          for (final Object? item in members)
            if (item is Map)
              EcosystemMember.fromJson(Map<String, Object?>.from(item)),
      ]),
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      ecosystemCreatedAt: switch (json['ecosystemCreatedAt']) {
        final num value => DateTime.fromMillisecondsSinceEpoch(value.toInt()),
        _ => null,
      },
      createdBy: json['createdBy'] as String?,
      direction: json['direction'] == InvitationDirection.outgoing.name
          ? InvitationDirection.outgoing
          : InvitationDirection.incoming,
      status: InvitationStatus.values.firstWhere(
        (InvitationStatus value) => value.name == json['status'],
        orElse: () => InvitationStatus.pending,
      ),
    );
  }

  static AppPlatform platformFrom(Object? value) =>
      AppPlatformInfo.fromStorageKey(value as String?);
}

enum InvitationDirection { incoming, outgoing }
