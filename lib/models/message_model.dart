enum MessageSender { user, assistant, system }

class MessageModel {
  const MessageModel({
    required this.text,
    required this.sender,
    required this.createdAt,
  });

  final String text;
  final MessageSender sender;
  final DateTime createdAt;
}
