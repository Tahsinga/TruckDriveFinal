import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../models/messaging.dart';

class MessagingProvider extends ChangeNotifier {
  final _api = ApiClient.instance;

  /// Initiates a conversation related to a trip.
  /// Returns the conversation roomId (String).
  Future<String?> messageOnTrip(int tripId) async {
    try {
      final response = await _api.dio.post('/trips/$tripId/message/');
      final data = response.data;
      if (data is Map<String, dynamic>) {
        // Backend returns {"room_id": ..., "name": ...}; roomId is what we need for the socket.
        final roomId = data['room_id'] ?? data['roomId'] ?? data['id'];
        return roomId?.toString();
      }
      return null;
    } catch (e) {
      debugPrint('Error starting message on trip: $e');
      return null;
    }
  }

  /// Fetches all conversations for the current user.
  Future<List<Conversation>> getConversations() async {
    try {
      final response = await _api.dio.get('/messaging/conversations/');
      final results = (response.data['results'] ?? response.data) as List;
      return results.map((data) => Conversation.fromJson(data)).toList();
    } catch (e) {
      debugPrint('Error fetching conversations: $e');
      return [];
    }
  }
}
