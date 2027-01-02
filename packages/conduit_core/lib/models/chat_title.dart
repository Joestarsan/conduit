import 'package:conduit_core/features/chat/utils/shown_question_text.dart';
import 'package:conduit_core/models/chat_message.dart';

/// The title a chat carries until it has a name: Open WebUI and LibreChat
/// both store this English text, and so does the app.
const String kNewChatTitle = 'New Chat';

/// Whether [title] only says that the chat has no name yet. Each UI then
/// shows its own language's "New Chat"; what is stored stays as it is.
bool isPlaceholderChatTitle(String title) {
  final trimmed = title.trim();
  return trimmed.isEmpty ||
      trimmed.toLowerCase() == kNewChatTitle.toLowerCase();
}

/// Whether a chat titled so still gets a title from its first messages: exactly
/// what is stored for one that has none. For drawing it is
/// [isPlaceholderChatTitle]; somebody may have named theirs "new chat".
bool awaitsGeneratedTitle(String title) =>
    title.isEmpty || title == kNewChatTitle;

final RegExp _lineEnd = RegExp(r'[\n\r\v\f\u2028\u2029]');
final RegExp _spaces = RegExp(r'\s+');

/// [text] for a row of one line: a space in place of each line end and the
/// spaces around it. A text without one stays as it is.
String onOneLine(String text) =>
    text.contains(_lineEnd) ? text.replaceAll(_spaces, ' ').trim() : text;

/// The name in [title], on one line; empty while the chat has none
/// ([isPlaceholderChatTitle]). A title that is a chat's first message can hold
/// line ends, and a one-line field drops those with the space they stood for.
String chatNameOf(String title) =>
    isPlaceholderChatTitle(title) ? '' : onOneLine(title);

/// What is stored for a chat given [name], with the title it [was] stored
/// with: that one, as it is, where [name] is the name it has already.
String storedTitleFor(String name, {required String? was}) =>
    was != null && name == chatNameOf(was) ? was : name;

/// [chatNameOf] as it is drawn: with its title generation off, Open WebUI
/// stores a chat's first message as the title, with the markup of what was
/// picked in it. Rename takes [chatNameOf], with that markup.
String shownChatNameOf(String title) => shownQuestionText(chatNameOf(title));

/// What stands for the title of a chat that has none: the first line of its
/// first message, as that is drawn.
String titleFromFirstMessage(List<ChatMessage> messages) => messages.isEmpty
    ? ''
    : shownQuestionText(messages.first.content).split('\n').first;
