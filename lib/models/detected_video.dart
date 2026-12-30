class DetectedVideo {
  final String url;
  final String mediaType;
  final String name;
  final String pageTitle;
  final String referer;
  final bool isAudio;
  final bool isSubtitle;
  final bool isSocialPage;
  final DateTime detectedAt;

  DetectedVideo({
    required this.url,
    required this.mediaType,
    required this.name,
    this.pageTitle = '',
    this.referer = '',
    this.isAudio = false,
    this.isSubtitle = false,
    this.isSocialPage = false,
    DateTime? detectedAt,
  }) : detectedAt = detectedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'url': url,
    'mediaType': mediaType,
    'name': name,
    'pageTitle': pageTitle,
    'referer': referer,
    'isAudio': isAudio,
    'isSubtitle': isSubtitle,
    'isSocialPage': isSocialPage,
    'detectedAt': detectedAt.toIso8601String(),
  };

  factory DetectedVideo.fromJson(Map<String, dynamic> json) => DetectedVideo(
    url: (json['url'] ?? '').toString(),
    mediaType: (json['mediaType'] ?? 'Video').toString(),
    name: (json['name'] ?? 'Video Stream').toString(),
    pageTitle: (json['pageTitle'] ?? '').toString(),
    referer: (json['referer'] ?? '').toString(),
    isAudio: json['isAudio'] == true,
    isSubtitle: json['isSubtitle'] == true,
    isSocialPage: json['isSocialPage'] == true,
    detectedAt:
        DateTime.tryParse((json['detectedAt'] ?? '').toString()) ??
        DateTime.now(),
  );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DetectedVideo && other.url == url;
  }

  @override
  int get hashCode => url.hashCode;
}
