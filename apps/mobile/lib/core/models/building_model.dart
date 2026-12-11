/// Building domain model matching contracts/building.schema.json
class BuildingModel {
  final String id;
  final String name;
  final String address;
  final String category;
  final double latitude;
  final double longitude;
  final Map<String, dynamic> metadata;
  final bool isPublished;
  final bool isArchived;
  final String? publicMapId;
  final bool qrEnabled;
  final String? qrFloorId;

  const BuildingModel({
    required this.id,
    required this.name,
    required this.address,
    required this.category,
    required this.latitude,
    required this.longitude,
    this.metadata = const {},
    this.isPublished = false,
    this.isArchived = false,
    this.publicMapId,
    this.qrEnabled = false,
    this.qrFloorId,
  });

  factory BuildingModel.fromJson(Map<String, dynamic> json) {
    return BuildingModel(
      id: json['id'] as String,
      name: json['name'] as String,
      address: json['address'] as String,
      category: json['category'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      metadata: (json['metadata'] as Map<String, dynamic>?) ?? const {},
      isPublished: json['isPublished'] == true || json['is_published'] == true,
      isArchived: json['isArchived'] == true || json['is_archived'] == true,
      publicMapId: json['publicMapId']?.toString() ?? json['public_map_id']?.toString(),
      qrEnabled: json['qrEnabled'] == true || json['qr_enabled'] == true,
      qrFloorId: json['qrFloorId']?.toString() ?? json['qr_floor_id']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'address': address,
      'category': category,
      'latitude': latitude,
      'longitude': longitude,
      'metadata': metadata,
    };
  }

  BuildingModel copyWith({
    String? id,
    String? name,
    String? address,
    String? category,
    double? latitude,
    double? longitude,
    Map<String, dynamic>? metadata,
    bool? isPublished,
    bool? isArchived,
    String? publicMapId,
    bool? qrEnabled,
    String? qrFloorId,
  }) {
    return BuildingModel(
      id: id ?? this.id,
      name: name ?? this.name,
      address: address ?? this.address,
      category: category ?? this.category,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      metadata: metadata ?? this.metadata,
      isPublished: isPublished ?? this.isPublished,
      isArchived: isArchived ?? this.isArchived,
      publicMapId: publicMapId ?? this.publicMapId,
      qrEnabled: qrEnabled ?? this.qrEnabled,
      qrFloorId: qrFloorId ?? this.qrFloorId,
    );
  }
}
