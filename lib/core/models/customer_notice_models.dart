/// Model representing an authoritative customer notice delivered by ZERONNN TECHNOLOGIES.
class CustomerNotice {
  final String noticeId;
  final String title;
  final String message;
  final String noticeType;
  final String? actionLabel;
  final String? actionUrl;
  final bool requireAcknowledgement;
  final DateTime? createdAt;
  final DateTime? expiresAt;

  const CustomerNotice({
    required this.noticeId,
    required this.title,
    required this.message,
    this.noticeType = 'info',
    this.actionLabel,
    this.actionUrl,
    this.requireAcknowledgement = true,
    this.createdAt,
    this.expiresAt,
  });

  factory CustomerNotice.fromJson(Map<String, dynamic> json) {
    final rawId =
        json['noticeId'] ?? json['notice_id'] ?? json['id'] ?? '';
    final rawTitle =
        json['title'] ?? json['subject'] ?? json['heading'] ?? 'Important Notice';
    final rawMessage =
        json['message'] ?? json['body'] ?? json['content'] ?? json['description'] ?? '';
    final rawType =
        json['noticeType'] ??
        json['notice_type'] ??
        json['type'] ??
        json['severity'] ??
        json['priority'] ??
        'info';
    final rawActionLabel =
        json['actionLabel'] ?? json['action_label'] ?? json['ctaLabel'];
    final rawActionUrl =
        json['actionUrl'] ?? json['action_url'] ?? json['ctaUrl'] ?? json['url'];
    final rawCreated =
        json['createdAt'] ?? json['created_at'] ?? json['publishedAt'];
    final rawExpires = json['expiresAt'] ?? json['expires_at'];

    return CustomerNotice(
      noticeId: rawId.toString().trim(),
      title: rawTitle.toString().trim(),
      message: rawMessage.toString().trim(),
      noticeType: rawType.toString().trim().toLowerCase(),
      actionLabel: rawActionLabel?.toString().trim().isEmpty == true
          ? null
          : rawActionLabel?.toString().trim(),
      actionUrl: rawActionUrl?.toString().trim().isEmpty == true
          ? null
          : rawActionUrl?.toString().trim(),
      requireAcknowledgement:
          json['requireAcknowledgement'] != false &&
          json['require_acknowledgement'] != false,
      createdAt: rawCreated != null
          ? DateTime.tryParse(rawCreated.toString())
          : null,
      expiresAt: rawExpires != null
          ? DateTime.tryParse(rawExpires.toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'noticeId': noticeId,
      'title': title,
      'message': message,
      'noticeType': noticeType,
      if (actionLabel != null) 'actionLabel': actionLabel,
      if (actionUrl != null) 'actionUrl': actionUrl,
      'requireAcknowledgement': requireAcknowledgement,
      if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      if (expiresAt != null) 'expiresAt': expiresAt!.toIso8601String(),
    };
  }
}

/// Authoritative result from checking Zeronnn Technologies customer notices & reachability.
class CustomerNoticeCheckResult {
  final bool isReachable;
  final List<CustomerNotice> notices;
  final String? error;

  const CustomerNoticeCheckResult({
    required this.isReachable,
    this.notices = const [],
    this.error,
  });
}
