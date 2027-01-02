part of 'chat_voice_mode_controller_test.dart';

/// The call's answer, which waits for the person in the chat or not.
Future<void> _reply(
  _QuietCall call, {
  required bool waits,
  String words = 'I will ask first.',
}) async {
  call.container.read(chatMessagesProvider.notifier).setMessages([
    ChatMessage(
      id: 'reply',
      role: 'assistant',
      content: words,
      timestamp: DateTime.utc(2026),
      isStreaming: waits,
      metadata: {
        kDirectMcpApprovalMetadataKey: {
          'state': waits ? 'pending' : 'allowOnce',
          'id': 'x',
        },
      },
    ),
  ]);
  await pumpEventQueue();
}

void _talkOverTests() {
  group('words said while the answer waits in the chat', () {
    Future<_QuietCall> waiting() async {
      final call = await _startQuietCall(bargeIn: true);
      await call.say('water the garden');
      await _reply(call, waits: true);
      await call.say('and the roses');
      await call.say('and the herbs');
      check(call.state.waitsInChat).isTrue();
      check(call.sent).deepEquals(['water the garden']);
      return call;
    }

    test('go as one message once that was spoken', () async {
      final call = await waiting();
      await _reply(call, waits: false);
      check(call.sent).deepEquals(['water the garden']);
      await call.endSpeech();
      check(call.sent).deepEquals([
        'water the garden',
        'and the roses and the herbs',
      ]);
    });

    test('go out in a call for one answer, too, which ends after theirs',
        () async {
      final call = _QuietCall(bargeIn: true);
      await call.controller.start(startNewConversation: false, oneAnswer: true);
      await call.say('water the garden');
      await _reply(call, waits: true);
      await call.say('and the roses');
      await _reply(call, waits: false);
      await call.endSpeech();
      check(call.sent).deepEquals(['water the garden', 'and the roses']);
      check(call.state.phase).equals(ChatVoiceModePhase.sending);

      await call.answer(id: 'next', words: 'Both are done.');
      await call.endSpeech();
      check(call.state.phase).equals(ChatVoiceModePhase.ended);
    });

    test('go with those that talk over it afterwards', () async {
      final call = await waiting();
      await _reply(call, waits: false);
      await call.say('but not the pond');
      check(call.sent).deepEquals([
        'water the garden',
        'and the roses and the herbs but not the pond',
      ]);
    });

    test('are not the call\'s own, heard back', () async {
      final call = await _startQuietCall(bargeIn: true);
      await call.say('water the garden');
      await _reply(call, waits: true);
      call.tts.emitChunkStarted(-1);
      await pumpEventQueue();
      await call.say(
        call.container.read(coreStringsProvider).voiceCallChatWaits,
      );
      await _reply(call, waits: false);
      await call.endSpeech();
      check(call.sent).deepEquals(['water the garden']);
    });
  });

  test(
    'a hold leaves an answer that waits in the chat alone',
    () => onFakeTime(() async {
      final call = _QuietCall();
      await call.controller.start(startNewConversation: false, holdToTalk: true);
      await call.controller.beginTalking();
      await call.say('water the garden');
      await call.controller.endTalking(HoldToTalkEnd.send);
      await _settled();
      check(call.sent).deepEquals(['water the garden']);
      await _reply(call, waits: true);

      final begins = call.input.beginCalls;
      await call.controller.beginTalking();
      await Future<void>.delayed(const Duration(seconds: 1));
      check(call.state.waitsInChat).isTrue();
      check(call.input.beginCalls).equals(begins);
      await _stopsAtOnce(call.controller);
    }),
  );

  for (final sent in [false, true]) {
    test('Stop while the call thinks ends the answer, '
        '${sent ? 'once the words are sent' : 'also with the words on their way'}',
        () async {
      final call = await _startQuietCall(bargeIn: true);
      final sending = call.sending = Completer<void>();
      if (sent) sending.complete();
      await call.say('water the garden');
      check(call.state.phase).equals(ChatVoiceModePhase.sending);
      check(call.state.canStop).isTrue();
      check(call.state.canStopSpeaking).isFalse();
      await call.controller.cancelSpeaking();
      await pumpEventQueue();
      check(call.state.phase).equals(ChatVoiceModePhase.listening);
      check(call.state.canStop).isFalse();

      final stops = call.stops;
      if (!sent) sending.complete();
      await pumpEventQueue();
      check(call.sent).deepEquals(['water the garden']);
      // The answer that begins now.
      check(call.stops).isGreaterThan(sent ? 0 : stops);
      await call.answer();
      check(call.tts.fedTexts).isEmpty();
      check(call.state.phase).equals(ChatVoiceModePhase.listening);

      call.sending = null;
      await call.say('and the roses');
      check(call.state.phase).equals(ChatVoiceModePhase.sending);
      final before = call.stops;
      await pumpEventQueue();
      check(call.stops).equals(before);
    });
  }

  for (final (moment, sent, named) in [
    ('before its message is there', false, false),
    ('on the way', false, true),
    ('sent', true, true),
  ]) {
    test('Stop leaves another chat\'s answer alone, and is offered again in '
        'the call\'s own: $moment', () async {
      final call = _QuietCall(bargeIn: true);
      Conversation chat(String id) => Conversation(
        id: 'local:$id',
        title: id,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        metadata: const {'backend': 'direct'},
      );
      final open = call.container.read(activeConversationProvider.notifier);
      open.set(chat('harbour'));
      if (named) call.chat = chat('harbour');
      await call.controller.start(startNewConversation: false);
      final sending = call.sending = Completer<void>();
      if (sent) sending.complete();
      await call.say('water the garden');
      check(call.state.canStop).isTrue();

      open.set(chat('orchard'));
      await pumpEventQueue();
      check(call.state.canStop).isFalse();
      open.set(chat('harbour'));
      await pumpEventQueue();
      check(call.state.canStop).isTrue();

      open.set(chat('orchard'));
      await call.controller.cancelSpeaking();
      if (!sent) sending.complete();
      await pumpEventQueue();
      check(call.stops).equals(0);
    });
  }

  test('Stop ends the answer of a call for one answer, too, which is over by '
      'then', () async {
    final call = _QuietCall(bargeIn: true);
    await call.controller.start(startNewConversation: false, oneAnswer: true);
    final sending = call.sending = Completer<void>();
    await call.say('water the garden');
    await call.controller.cancelSpeaking();
    await pumpEventQueue();
    check(call.state.phase).equals(ChatVoiceModePhase.ended);
    final stops = call.stops;
    sending.complete();
    await pumpEventQueue();
    check(call.stops).equals(stops + 1);
  });

  for (final (how, act) in <(String, Future<void> Function(ChatVoiceModeController))>[
    ('muted', (call) => call.toggleMute()),
    ('paused', (call) => call.pause()),
  ]) {
    test('Stop is there while a $how call thinks, and goes with the answer',
        () async {
      final call = await _startQuietCall();
      await call.say('water the garden');
      await act(call.controller);
      await pumpEventQueue();
      check(call.state.phase).not((it) => it.equals(ChatVoiceModePhase.sending));
      check(call.state.canStop).isTrue();
      await call.controller.cancelSpeaking();
      await pumpEventQueue();
      check(call.stops).equals(1);
      check(call.state.canStop).isFalse();
    });
  }

  test('Stop is there while the call thinks over words said with the button '
      'held', () => onFakeTime(() async {
    final call = _QuietCall();
    await call.controller.start(startNewConversation: false, holdToTalk: true);
    await call.controller.beginTalking();
    await call.say('water the garden');
    await call.controller.endTalking(HoldToTalkEnd.send);
    await _settled();
    check(call.state.phase).equals(ChatVoiceModePhase.muted);
    check(call.state.canStop).isTrue();
    await _stopsAtOnce(call.controller);
  }));

  test('Stop before the words go out ends their answer as it begins', () async {
    final call = await _startQuietCall();
    final gate = call.input.nextResponseWaitHandoffGate = Completer<void>();
    await call.say('water the garden');
    check(call.state.canStop).isTrue();
    await call.controller.cancelSpeaking();
    gate.complete();
    await pumpEventQueue();
    check(call.sent).deepEquals(['water the garden']);
    check(call.stops).equals(1);
    check(call.state.phase).equals(ChatVoiceModePhase.listening);
  });

  test('a send that fails after Stop does not end the call', () async {
    final call = await _startQuietCall();
    final sending = call.sending = Completer<void>();
    await call.say('water the garden');
    await call.controller.cancelSpeaking();
    sending.completeError(StateError('no network'));
    await pumpEventQueue();
    check(call.state.phase).equals(ChatVoiceModePhase.listening);
  });

  test('speech that fails while the words are on their way does not stop their '
      'answer', () async {
    final call = await _startQuietCall(bargeIn: true);
    final sending = call.sending = Completer<void>();
    await call.say('water the garden');
    call.tts.emitError('no voice');
    await pumpEventQueue();
    sending.complete();
    await pumpEventQueue();
    check(call.sent).deepEquals(['water the garden']);
    check(call.stops).equals(0);
  });

  test('speech that can not be got ready after Stop leaves the call listening',
      () async {
    final call = await _startQuietCall();
    final gate = call.tts.startStreamingGate = Completer<void>();
    await call.say('water the garden');
    check(call.state.canStop).isTrue();
    await call.controller.cancelSpeaking();
    gate.completeError(StateError('no voice'));
    await pumpEventQueue();
    check(call.sent).isEmpty();
    check(call.state.canStop).isFalse();
    check(call.state.phase).equals(ChatVoiceModePhase.listening);
  });

  Conversation harbour() => Conversation(
    id: 'local:harbour',
    title: 'Harbour',
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    metadata: const {'backend': 'direct'},
  );

  test('Stop with the words on their way ends nothing else the chat writes',
      () async {
    final call = _QuietCall(bargeIn: true);
    call.container.read(activeConversationProvider.notifier).set(harbour());
    await call.controller.start(startNewConversation: false);
    final sending = call.sending = Completer<void>();
    await call.say('water the garden');
    await call.controller.cancelSpeaking();
    await pumpEventQueue();
    check(call.stops).equals(0);
    check(call.state.phase).equals(ChatVoiceModePhase.listening);
    sending.complete();
    await pumpEventQueue();
    check(call.stops).equals(1);
  });

  test('two calls stopped with their words on the way each end their answer',
      () async {
    final call = _QuietCall(bargeIn: true);
    call.container.read(activeConversationProvider.notifier).set(harbour());
    final sends = <Completer<void>>[];
    for (final words in ['water the garden', 'and the roses']) {
      await call.controller.start(startNewConversation: false);
      sends.add(call.sending = Completer<void>());
      await call.say(words);
      await call.controller.cancelSpeaking();
      await call.controller.stop();
    }
    check(call.stops).equals(0);
    for (final (index, send) in sends.indexed) {
      send.complete();
      await pumpEventQueue();
      check(call.stops).equals(index + 1);
    }
  });

  test('Stop while the words still silence the old answer ends theirs, too',
      () async {
    final call = _QuietCall(bargeIn: true);
    call.container.read(activeConversationProvider.notifier).set(harbour());
    call
      ..chat = harbour()
      ..answerId = 'old';
    await call.controller.start(startNewConversation: false);
    await call.say('water the garden');
    await call.answer(id: 'old', more: true);

    call.answerId = 'new';
    final silenced = call.tts.stopGate = Completer<void>();
    await call.say('and the roses');
    check(call.sent).deepEquals(['water the garden']);
    await call.controller.cancelSpeaking();
    silenced.complete();
    await pumpEventQueue();
    check(call.sent).deepEquals(['water the garden', 'and the roses']);
    check(call.stopped.last).equals('new');
    check(call.state.phase).equals(ChatVoiceModePhase.listening);
  });

  test("an older call's message that shows late is not what Stop ends",
      () async {
    final call = _QuietCall(bargeIn: true);
    call.container.read(activeConversationProvider.notifier).set(harbour());
    call.chat = harbour();
    await call.controller.start(startNewConversation: false);
    final late = call.shows = Completer<void>();
    call.answerId = 'old';
    await call.say('water the garden');
    await call.controller.stop();

    call
      ..shows = null
      ..answerId = 'new';
    await call.controller.start(startNewConversation: false);
    await call.say('and the roses');
    late.complete();
    await pumpEventQueue();
    await call.controller.cancelSpeaking();
    await pumpEventQueue();
    check(call.stopped).deepEquals(['new']);
  });

  for (final (kept, notice) in [
    (true, ChatVoiceModeNotice.wordsWait),
    (false, ChatVoiceModeNotice.transcriptNotSaved),
  ]) {
    test('words that did not go out are told of once as ${notice.name}, and '
        'the call listens on', () async {
      final call = await _startQuietCall(bargeIn: true);
      call.refuses = VoiceWordsNotSent(kept: kept);
      await call.say('and the roses');
      check(call.state.notice).equals(notice);
      check(call.state.noticeCount).equals(1);
      check(call.state.phase).equals(ChatVoiceModePhase.listening);

      call.refuses = null;
      await call.say('and the herbs');
      check(call.sent).deepEquals(['and the herbs']);
      check(call.state.noticeCount).equals(1);
    });
  }
}
