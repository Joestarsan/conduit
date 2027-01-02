part of 'chat_voice_mode_controller.dart';

/// How long a realtime voice has to be quiet after an answer to be done with
/// it: it says "one moment" first and only then asks the chat's model.
const _quietAfterAnswer = Duration(seconds: 2);

/// A call that ends by itself once it has answered, as an assistant's does
/// where the person wants it so ([ChatVoiceModeController.start]).
final class _OneAnswer {
  // What a realtime voice has said since the person spoke.
  bool _asked = false;
  bool _answered = false;
  String _said = '';
  Timer? _quiet;

  void follow(RealtimeCallState call, void Function() end) {
    if (call.userCaption.isNotEmpty || call.working) _asked = true;
    final speaks = call.assistantSpeaking || call.answeredByVoice;
    if (speaks && call.assistantCaption.isNotEmpty) {
      _said = call.assistantCaption;
    }
    if (call.userSpeaking) _answered = false;
    if (_asked && speaks) _answered = true;
    if (!_answered ||
        call.held ||
        call.working ||
        call.userSpeaking ||
        call.assistantSpeaking ||
        asksBack(_said)) {
      return leave();
    }
    _quiet ??= Timer(_quietAfterAnswer, end);
  }

  void leave() {
    _quiet?.cancel();
    _quiet = null;
  }
}

/// A message of a Standard call, from its words on. One of an earlier call can
/// still be on its way while the next has its own.
final class _CallMessage {
  /// Null in a chat this message is to make.
  String? _saidIn;

  /// Null until the chat shows it.
  ChatSendPlaceholderHandle? sent;

  /// Stop was pressed while its words were on their way.
  bool stopped = false;

  /// The words go to the chat open now.
  void goesTo(Ref ref) => _saidIn = ref.read(activeConversationProvider)?.id;

  bool isInOpenChat(Ref ref) {
    if (sent case final sent?) return sent.ownsActiveChat(ref);
    final open = ref.read(activeConversationProvider)?.id;
    return _saidIn == null ||
        open == _saidIn ||
        isActiveConversationInPlaceRemap(ref, _saidIn, open);
  }
}

Set<String> _answerIds(List<ChatMessage> messages) => {
  for (final message in messages)
    if (message.role == 'assistant') message.id,
};

bool _isLastStreaming(ChatMessage message, List<ChatMessage> messages) {
  final last = messages.lastOrNull;
  return last != null &&
      last.id == message.id &&
      last.role == 'assistant' &&
      last.isStreaming;
}

extension _EndsAfterAnswer on ChatVoiceModeController {
  /// Ends a call for one answer whose reply is over, unless it was heard to
  /// its end and asks the person something, or the person said more while it
  /// waited in the chat. Says whether it does.
  bool _endedWithAnswer(Ref ref, {required bool heard}) {
    if (_oneAnswer == null || _saidMeanwhile.isNotEmpty) return false;
    final asks =
        heard &&
        (asksBack(_visibleAssistantText() ?? '') || _asksInALineOfHermes(ref));
    if (!asks) _inBackground(stop(), 'one-answer');
    return !asks;
  }

  /// Such a question needs no question mark.
  bool _asksInALineOfHermes(Ref ref) {
    final message = _activeAssistantMessage();
    return message != null &&
        endsWithQuestionOfHermes(
          message.content,
          chatId: ref.read(activeConversationProvider)?.id,
          model: message.model,
        );
  }

  /// Follows what Open WebUI asks over the socket, of which no message tells.
  /// On the container: a provider's own listening pauses while nobody watches
  /// it, as with the call's screen closed.
  void _followAsks(Ref ref) {
    final asks = ref.container.listen(
      openWebUiAsksHereProvider,
      (_, _) => _handleChatMessagesChanged(ref.read(chatMessagesProvider)),
    );
    // A stopped answer keeps the card it waited with.
    final stops = ref.container.listen(stoppedAnswersProvider, (_, stopped) {
      if (stopped.contains(_activeAssistantMessageId)) {
        _stoppedInChat = _activeAssistantMessageId;
        _handleChatMessagesChanged(ref.read(chatMessagesProvider));
      }
    });
    final chat = ref.container.listen(
      activeConversationProvider,
      (_, _) => _showThinks(ref),
    );
    ref
      ..onDispose(chat.close)
      ..onDispose(asks.close)
      ..onDispose(stops.close);
  }

  /// Ends the answer to [message], the call's last one where none is given, and
  /// only while the chat it was said in is open.
  void _stopAnswer(Ref ref, {_CallMessage? message, bool newWords = false}) {
    try {
      final its = message ?? _message;
      if (its != null && !its.isInOpenChat(ref)) return;
      endCallAnswer(ref, its?.sent, newWords: newWords);
    } catch (error, stackTrace) {
      DebugLogger.warning(
        'stop-generation-failed',
        scope: 'chat/voice_mode',
        data: {'error': error, 'stackTrace': stackTrace},
      );
    }
  }

  /// Whether [answer] waits for the person in the chat: the call says so once
  /// each time it begins to.
  bool _followWaiting(Ref ref, ChatMessage answer) {
    final waits =
        answer.id != _stoppedInChat &&
        answerWaitsForPerson(
          answer,
          asksHere: ref.read(openWebUiAsksHereProvider),
        );
    if (waits == _callState.waitsInChat) return waits;
    _showWaits(waits);
    final words = waits ? ref.read(coreStringsProvider).voiceCallChatWaits : '';
    _inBackground(_speech?.sayAside(words), 'aside');
    return waits;
  }

  /// [words], after those said while the answer waited in the chat.
  String _withSaidMeanwhile(String words) {
    final all = [..._saidMeanwhile, if (words.isNotEmpty) words].join(' ');
    _saidMeanwhile.clear();
    return all;
  }

  /// The answer is over. In a pause they go with what is said next.
  void _sendSaidMeanwhile(int token) {
    if (_paused || _saidMeanwhile.isEmpty) return;
    final words = _withSaidMeanwhile('');
    _inBackground(
      _handleFinalTranscript(
        (text: words, stillCaption: false, beforeMute: true),
        token,
      ),
      'said-meanwhile',
    );
  }

  /// Ends the answer to [message] that begins now, where Stop was pressed while
  /// its words were on their way, also if the call is over by now. Says whether
  /// the call is done with it.
  bool _stopsAsItBegins(Ref ref, _CallMessage message, int token) {
    if (message.stopped && !_disposed) {
      _stopAnswer(ref, message: message);
      _leaveAnswer(message, token);
      return true;
    }
    return !_isCurrent(token) || !_awaitingAssistant;
  }

  /// The call listens again, also where its speech was not got ready yet.
  void _leaveAnswer(_CallMessage message, int token) {
    if (!_isCurrent(token) || !identical(message, _message) || !_replying) {
      return;
    }
    _awaitingAssistant = true;
    _speechIsLost(token);
  }

  void _showThinks(Ref ref) {
    final thinks =
        _realtime == null &&
        _replying &&
        !_speechBegun &&
        (_message?.isInOpenChat(ref) ?? true);
    if (thinks != _callState.thinks) _show(thinks);
  }

  /// Nothing more is heard of the reply: its turn is over, and the call
  /// listens.
  void _speechIsLost(int token) {
    _assistantFinalized = true;
    _inBackground(
      _resumeAfterAssistantSpeech(token, playedOut: false),
      'resume',
    );
  }

  void _followOneAnswer(RealtimeCallState realtime, int token) =>
      _oneAnswer?.follow(realtime, () {
        if (_isCurrent(token)) _inBackground(stop(), 'one-answer');
      });

  /// The last two chunks played: the reply's last two once it [playedOut],
  /// or up to the one that was playing when it stopped.
  List<String> _spokenChunks({required bool playedOut}) {
    final chunks = _assistantSpeechChunks;
    final index = _activeAssistantSpeechChunkIndex;
    final end = playedOut || index < 0 || index >= chunks.length
        ? chunks.length
        : index + 1;
    return chunks.sublist(0, end);
  }
}
