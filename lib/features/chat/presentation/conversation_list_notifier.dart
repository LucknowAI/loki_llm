import 'package:flutter_riverpod/flutter_riverpod.dart' show StateProvider;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/providers/download_provider.dart';
import '../../../core/providers/inference_provider.dart';
import '../../agent/agent_model_support.dart';
import '../data/conversation_repository.dart';
import '../data/message_repository.dart';
import '../domain/conversation.dart';

part 'conversation_list_notifier.g.dart';

// Keep one draft alive when the user leaves the composer. It never appears
// in the persisted conversation list until the first user message is saved.
final chatDraftProvider = StateProvider<Conversation?>((ref) => null);

@riverpod
class ConversationListNotifier extends _$ConversationListNotifier {
  @override
  Future<List<Conversation>> build() async {
    return ref.watch(conversationRepositoryProvider).getAll();
  }

  /// Both the chat list and the Models screen open the same unsent draft.
  String createConversation({String systemPrompt = '', String modelId = ''}) {
    final draft = ref.read(chatDraftProvider);
    final now = DateTime.now();
    final next = draft == null
        ? Conversation(
            id: 'conv-${now.microsecondsSinceEpoch}',
            title: kNewChatTitle,
            systemPrompt: systemPrompt,
            modelId: modelId,
            createdAtMs: now.millisecondsSinceEpoch,
            updatedAtMs: now.millisecondsSinceEpoch,
          )
        : draft.copyWith(
            modelId: modelId.isEmpty ? draft.modelId : modelId,
            systemPrompt:
                systemPrompt.isEmpty ? draft.systemPrompt : systemPrompt,
          );
    ref.read(chatDraftProvider.notifier).state = next;
    return next.id;
  }

  Conversation? findConversation(String id) {
    final draft = ref.read(chatDraftProvider);
    if (draft?.id == id) return draft;
    return ref.read(conversationRepositoryProvider).getById(id);
  }

  void _update(Conversation conversation) {
    if (ref.read(chatDraftProvider)?.id == conversation.id) {
      ref.read(chatDraftProvider.notifier).state = conversation;
      return;
    }
    ref.read(conversationRepositoryProvider).save(conversation);
    ref.invalidateSelf();
  }

  void updateTitle(String conversationId, String title) {
    final conversation = findConversation(conversationId);
    if (conversation == null) return;
    _update(conversation.copyWith(
      title: title,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  void updateSystemPrompt(String conversationId, String systemPrompt) {
    final conversation = findConversation(conversationId);
    if (conversation == null) return;
    _update(conversation.copyWith(systemPrompt: systemPrompt));
  }

  void toggleRagEnabled(String conversationId) {
    final conversation = findConversation(conversationId);
    if (conversation == null) return;
    _update(conversation.copyWith(ragEnabled: !conversation.ragEnabled));
  }

  void toggleToolsEnabled(String conversationId) {
    final conversation = findConversation(conversationId);
    if (conversation == null) return;

    final enabling = !conversation.toolsEnabled;
    if (enabling) {
      final model = ref.read(inferenceNotifierProvider.notifier).loadedModel;
      if (!isAgentCapableModel(model?.id)) return;
    }

    _update(conversation.copyWith(toolsEnabled: !conversation.toolsEnabled));
  }

  void deleteConversation(String conversationId) {
    if (ref.read(chatDraftProvider)?.id == conversationId) {
      ref.read(chatDraftProvider.notifier).state = null;
      return;
    }
    final msgRepo = ref.read(messageRepositoryProvider);
    final storage = ref.read(fileStorageServiceProvider);
    // Fire-and-forget: attached images live on disk, not in ObjectBox, and
    // deleting them shouldn't block removing the conversation.
    for (final message in msgRepo.getMessages(conversationId)) {
      final imagePath = message.imagePath;
      if (imagePath != null) storage.deleteImage(imagePath);
    }
    msgRepo.deleteByConversationId(conversationId);
    ref.read(conversationRepositoryProvider).delete(conversationId);
    ref.invalidateSelf();
  }
}
