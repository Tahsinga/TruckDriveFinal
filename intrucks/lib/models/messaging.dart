class Conversation {
  final String id;
  final String name;
  final List<String> participants;

  Conversation({
    required this.id,
    required this.name,
    this.participants = const [],
  });

  factory Conversation.fromJson(Map<String, dynamic> json) {
    // Assuming backend returns roomId as 'id' or 'roomId'
    final roomId = (json['id'] ?? json['roomId'] ?? '').toString();
    final name = json['name']?.toString() ?? 'Conversation $roomId';
    
    final members = (json['member'] as List?) ?? (json['participants'] as List?) ?? [];
    final participantNames = members.map((m) {
      if (m is Map) return m['username']?.toString() ?? '';
      return m.toString();
    }).where((n) => n.isNotEmpty).toList();

    return Conversation(
      id: roomId,
      name: name,
      participants: participantNames,
    );
  }
}
