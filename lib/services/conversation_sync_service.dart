import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/chat_message.dart';

class SyncedConversation {
  const SyncedConversation({required this.id, required this.messages});

  final String id;
  final List<ChatMessage> messages;
}

/// Shared conversation storage used by Varnix Android, Windows and Web.
class ConversationSyncService {
  SupabaseClient get _client => Supabase.instance.client;

  String? get _userId => _client.auth.currentUser?.id;

  Future<SyncedConversation?> loadLatestConversation() async {
    final userId = _userId;
    if (userId == null) return null;

    final latest = await _client
        .from('conversations')
        .select('id')
        .eq('user_id', userId)
        .order('updated_at', ascending: false)
        .limit(1)
        .maybeSingle();
    if (latest == null) return null;

    final conversationId = latest['id'].toString();
    final rows = await _client
        .from('messages')
        .select('id,role,content,created_at')
        .eq('conversation_id', conversationId)
        .eq('user_id', userId)
        .order('created_at');

    final messages = (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .where((row) =>
            row['role'] == 'user' || row['role'] == 'assistant')
        .map((row) => ChatMessage(
              id: row['id'].toString(),
              role: row['role'].toString(),
              content: row['content'].toString(),
              timestamp: DateTime.tryParse(
                    row['created_at']?.toString() ?? '',
                  )?.toLocal() ??
                  DateTime.now(),
            ))
        .toList();

    return SyncedConversation(id: conversationId, messages: messages);
  }

  Future<String> createConversation({
    required String title,
    required List<ChatMessage> initialMessages,
  }) async {
    final userId = _userId;
    if (userId == null) throw StateError('ابتدا وارد حساب وارنیکس شو.');

    final created = await _client
        .from('conversations')
        .insert({
          'user_id': userId,
          'title': title.trim().isEmpty
              ? 'گفت‌وگوی جدید'
              : title.trim().substring(
                  0,
                  title.trim().length > 80 ? 80 : title.trim().length,
                ),
        })
        .select('id')
        .single();
    final id = created['id'].toString();

    try {
      if (initialMessages.isNotEmpty) {
        await _client.from('messages').insert(
              initialMessages
                  .where((message) =>
                      message.role == 'user' || message.role == 'assistant')
                  .map((message) => _messageRow(id, userId, message))
                  .toList(),
            );
      }
      await touchConversation(id);
      return id;
    } catch (_) {
      await _client
          .from('conversations')
          .delete()
          .eq('id', id)
          .eq('user_id', userId);
      rethrow;
    }
  }

  Future<void> appendMessage(String conversationId, ChatMessage message) async {
    final userId = _userId;
    if (userId == null) throw StateError('نشست کاربری در دسترس نیست.');
    await _client.from('messages').insert(
          _messageRow(conversationId, userId, message),
        );
    await touchConversation(conversationId);
  }

  Future<void> touchConversation(String conversationId) async {
    final userId = _userId;
    if (userId == null) return;
    await _client
        .from('conversations')
        .update({'updated_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', conversationId)
        .eq('user_id', userId);
  }

  Future<void> clearAllConversations() async {
    final userId = _userId;
    if (userId == null) return;
    await _client.from('messages').delete().eq('user_id', userId);
    await _client.from('conversations').delete().eq('user_id', userId);
  }

  Map<String, dynamic> _messageRow(
    String conversationId,
    String userId,
    ChatMessage message,
  ) {
    return {
      'conversation_id': conversationId,
      'user_id': userId,
      'role': message.role,
      'content': message.content,
      'created_at': message.timestamp.toUtc().toIso8601String(),
    };
  }
}
