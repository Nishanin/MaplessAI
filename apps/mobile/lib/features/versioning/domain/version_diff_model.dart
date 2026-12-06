/// Modified element detail in version diff
class ModifiedEntity {
  final String id;
  final Map<String, dynamic> before;
  final Map<String, dynamic> after;

  const ModifiedEntity({
    required this.id,
    required this.before,
    required this.after,
  });

  factory ModifiedEntity.fromJson(Map<String, dynamic> json) {
    return ModifiedEntity(
      id: json['id']?.toString() ?? json['key']?.toString() ?? '',
      before: (json['before'] as Map<String, dynamic>?) ?? const {},
      after: (json['after'] as Map<String, dynamic>?) ?? const {},
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'before': before, 'after': after};
}

/// Diff summary metrics matching contracts/version-diff.schema.json
class DiffSummary {
  final int nodesChanged;
  final int edgesChanged;
  final int floorsChanged;
  final int semanticMetadataChanged;

  const DiffSummary({
    this.nodesChanged = 0,
    this.edgesChanged = 0,
    this.floorsChanged = 0,
    this.semanticMetadataChanged = 0,
  });

  int get totalChanges =>
      nodesChanged + edgesChanged + floorsChanged + semanticMetadataChanged;

  factory DiffSummary.fromJson(Map<String, dynamic> json) {
    return DiffSummary(
      nodesChanged: json['nodesChanged'] as int? ?? 0,
      edgesChanged: json['edgesChanged'] as int? ?? 0,
      floorsChanged: json['floorsChanged'] as int? ?? 0,
      semanticMetadataChanged: json['semanticMetadataChanged'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'nodesChanged': nodesChanged,
    'edgesChanged': edgesChanged,
    'floorsChanged': floorsChanged,
    'semanticMetadataChanged': semanticMetadataChanged,
  };
}

/// Deep version diff domain model matching contracts/version-diff.schema.json
class VersionDiffModel {
  final String buildingId;
  final int baseVersion;
  final int targetVersion;
  final List<Map<String, dynamic>> nodesAdded;
  final List<Map<String, dynamic>> nodesRemoved;
  final List<ModifiedEntity> nodesModified;
  final List<Map<String, dynamic>> edgesAdded;
  final List<Map<String, dynamic>> edgesRemoved;
  final List<ModifiedEntity> edgesModified;
  final List<Map<String, dynamic>> floorsAdded;
  final List<Map<String, dynamic>> floorsRemoved;
  final List<ModifiedEntity> floorsModified;
  final List<Map<String, dynamic>> semanticMetadataAdded;
  final List<Map<String, dynamic>> semanticMetadataRemoved;
  final List<ModifiedEntity> semanticMetadataModified;
  final DiffSummary summary;
  final String? message;

  const VersionDiffModel({
    required this.buildingId,
    required this.baseVersion,
    required this.targetVersion,
    this.nodesAdded = const [],
    this.nodesRemoved = const [],
    this.nodesModified = const [],
    this.edgesAdded = const [],
    this.edgesRemoved = const [],
    this.edgesModified = const [],
    this.floorsAdded = const [],
    this.floorsRemoved = const [],
    this.floorsModified = const [],
    this.semanticMetadataAdded = const [],
    this.semanticMetadataRemoved = const [],
    this.semanticMetadataModified = const [],
    this.summary = const DiffSummary(),
    this.message,
  });

  factory VersionDiffModel.fromJson(Map<String, dynamic> json) {
    final diffObj = (json['diff'] as Map<String, dynamic>?) ?? json;

    final nAdded =
        (diffObj['nodesAdded'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final nRemoved =
        (diffObj['nodesRemoved'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final nModified =
        (diffObj['nodesModified'] as List<dynamic>?)
            ?.map(
              (e) =>
                  ModifiedEntity.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList() ??
        const [];

    final eAdded =
        (diffObj['edgesAdded'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final eRemoved =
        (diffObj['edgesRemoved'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final eModified =
        (diffObj['edgesModified'] as List<dynamic>?)
            ?.map(
              (e) =>
                  ModifiedEntity.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList() ??
        const [];

    final fAdded =
        (diffObj['floorsAdded'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final fRemoved =
        (diffObj['floorsRemoved'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final fModified =
        (diffObj['floorsModified'] as List<dynamic>?)
            ?.map(
              (e) =>
                  ModifiedEntity.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList() ??
        const [];

    final mAdded =
        (diffObj['semanticMetadataAdded'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final mRemoved =
        (diffObj['semanticMetadataRemoved'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final mModified =
        (diffObj['semanticMetadataModified'] as List<dynamic>?)
            ?.map(
              (e) =>
                  ModifiedEntity.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList() ??
        const [];

    final summaryObj = diffObj['summary'] != null
        ? DiffSummary.fromJson(diffObj['summary'] as Map<String, dynamic>)
        : DiffSummary(
            nodesChanged: nAdded.length + nRemoved.length + nModified.length,
            edgesChanged: eAdded.length + eRemoved.length + eModified.length,
            floorsChanged: fAdded.length + fRemoved.length + fModified.length,
            semanticMetadataChanged:
                mAdded.length + mRemoved.length + mModified.length,
          );

    return VersionDiffModel(
      buildingId: json['buildingId']?.toString() ?? '',
      baseVersion: json['baseVersion'] as int? ?? 1,
      targetVersion: json['targetVersion'] as int? ?? 1,
      nodesAdded: nAdded,
      nodesRemoved: nRemoved,
      nodesModified: nModified,
      edgesAdded: eAdded,
      edgesRemoved: eRemoved,
      edgesModified: eModified,
      floorsAdded: fAdded,
      floorsRemoved: fRemoved,
      floorsModified: fModified,
      semanticMetadataAdded: mAdded,
      semanticMetadataRemoved: mRemoved,
      semanticMetadataModified: mModified,
      summary: summaryObj,
      message: json['message'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'buildingId': buildingId,
    'baseVersion': baseVersion,
    'targetVersion': targetVersion,
    'diff': {
      'nodesAdded': nodesAdded,
      'nodesRemoved': nodesRemoved,
      'nodesModified': nodesModified.map((e) => e.toJson()).toList(),
      'edgesAdded': edgesAdded,
      'edgesRemoved': edgesRemoved,
      'edgesModified': edgesModified.map((e) => e.toJson()).toList(),
      'floorsAdded': floorsAdded,
      'floorsRemoved': floorsRemoved,
      'floorsModified': floorsModified.map((e) => e.toJson()).toList(),
      'semanticMetadataAdded': semanticMetadataAdded,
      'semanticMetadataRemoved': semanticMetadataRemoved,
      'semanticMetadataModified': semanticMetadataModified
          .map((e) => e.toJson())
          .toList(),
      'summary': summary.toJson(),
    },
    if (message != null) 'message': message,
  };
}
