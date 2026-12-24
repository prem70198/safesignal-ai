class TrustedContact {
  final String id;
  final String name;
  final String phone;
  final String relationshipKey; // 'mom', 'bro', 'fri', 'nei', 'campusTag'
  final bool isPrimary;
  final bool isCampusSecurity;

  const TrustedContact({
    required this.id,
    required this.name,
    required this.phone,
    required this.relationshipKey,
    this.isPrimary = false,
    this.isCampusSecurity = false,
  });

  String get initial => name.isNotEmpty ? name[0].toUpperCase() : '?';

  TrustedContact copyWith({
    String? id,
    String? name,
    String? phone,
    String? relationshipKey,
    bool? isPrimary,
    bool? isCampusSecurity,
  }) {
    return TrustedContact(
      id: id ?? this.id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      relationshipKey: relationshipKey ?? this.relationshipKey,
      isPrimary: isPrimary ?? this.isPrimary,
      isCampusSecurity: isCampusSecurity ?? this.isCampusSecurity,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'relationshipKey': relationshipKey,
        'isPrimary': isPrimary,
        'isCampusSecurity': isCampusSecurity,
      };

  factory TrustedContact.fromJson(Map<String, dynamic> json) {
    return TrustedContact(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      relationshipKey: json['relationshipKey']?.toString() ?? 'fri',
      isPrimary: json['isPrimary'] == true,
      isCampusSecurity: json['isCampusSecurity'] == true,
    );
  }
}
