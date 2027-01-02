import 'package:checks/checks.dart';
import 'package:clock/clock.dart';
import 'package:conduit_core/features/chat/providers/chat_providers.dart';
import 'package:conduit_core/models/chat_message.dart';
import 'package:conduit_core/testing.dart';
import 'package:riverpod/riverpod.dart';
import 'package:test/test.dart';

/// A tool that waits for a sign-in, in an answer of `librechat_chat_turns_test.dart`.
void signInWaitCases(
  ({ProviderContainer container, ScriptedLibreChat chat}) Function() rig, {
  required List<ChatMessage> Function() visible,
  required String Function() shown,
  required Future<void> Function(bool Function() condition) until,
}) {
  test('a tool that waits for a sign-in says so in place of its name, until it is '
      'signed in to or the time is up', () async {
    final (:container, :chat) = rig();
    for (final signsIn in [true, false]) {
      var now = DateTime.utc(2027, 3, 9, 14);
      final ends = now.add(const Duration(milliseconds: 1));
      await withClock(Clock(() => now), () async {
        final started = chat.streams.length;
        final send = sendMessageWithContainer(container, 'Free berths?', null);
        await until(() => chat.streams.length > started);
        Map<String, dynamic> calls({String? auth}) => {
          'type': 'tool_calls',
          'tool_calls': [
            {'id': 'call_1', 'name': 'berths_mcp_Harbour', 'args': ''},
          ],
          if (auth != null) ...{
            'auth': auth,
            'expires_at': ends.millisecondsSinceEpoch,
          },
        };
        chat
          ..created('u-$signsIn', 'Free berths?')
          ..text('a-$signsIn', 'Looking')
          ..emit({
            'event': 'on_run_step',
            'data': {
              'id': 'step-tool',
              'runId': 'a-$signsIn',
              'index': 1,
              'stepDetails': calls(),
            },
          })
          ..emit({
            'event': 'on_run_step_delta',
            'data': {
              'id': 'step-tool',
              'delta': calls(auth: 'https://id.example.test/?state=private'),
            },
          });
        const words = 'Sign in to Harbour in LibreChat on the web';
        await until(() => shown().contains(words));
        check(shown())
          ..contains('status="in_progress"')
          ..not((it) => it.contains('private'));
        Object? waits() => visible().last.metadata?[kLibreChatSignInWaitKey];
        check(waits()).equals(words);
        if (signsIn) {
          chat.emit({
            'event': 'on_run_step_delta',
            'data': {'id': 'step-tool', 'delta': calls()},
          });
        } else {
          now = ends;
        }
        await until(() => !shown().contains(words));
        check(waits()).isNull();
        check(shown())
          ..contains('berths')
          ..contains('status="in_progress"');
        container.read(stopGenerationProvider)();
        await send;
        await until(() => !visible().last.isStreaming);
        check(visible().last.content).not((it) => it.contains(words));
      });
    }
  });

  test('an answer waits while one of its tools does, under the id the server gives '
      'it too, and a stop ends that', () async {
    final (:container, :chat) = rig();
    final started = chat.streams.length;
    final send = sendMessageWithContainer(container, 'Free berths?', null);
    await until(() => chat.streams.length > started);
    final ends = clock.now().add(const Duration(hours: 1));
    Map<String, dynamic> step(int index, {String? server, bool waits = true}) => {
      'event': server == null ? 'on_run_step_delta' : 'on_run_step',
      'data': {
        'id': 'step-$index',
        if (server != null) ...{
          'runId': 'a-two',
          'index': index,
          'stepDetails': {
            'type': 'tool_calls',
            'tool_calls': [
              {'id': 'call_$index', 'name': 'berths_mcp_$server', 'args': ''},
            ],
          },
        } else
          'delta': {
            'type': 'tool_calls',
            'tool_calls': [
              {'id': 'call_$index', 'args': ''},
            ],
            if (waits) ...{
              'auth': 'https://id.example.test/?state=private',
              'expires_at': ends.millisecondsSinceEpoch,
            },
          },
      },
    };
    Object? waits() => visible().last.metadata?[kLibreChatSignInWaitKey];
    String words(String server) => 'Sign in to $server in LibreChat on the web';
    chat
      ..created('u-two', 'Free berths?')
      ..emit(step(0, server: 'Harbour'))
      ..emit(step(1, server: 'Marina'))
      ..emit(step(0))
      ..emit(step(1));
    await until(() => shown().contains(words('Marina')));
    check(visible().last.id).equals('a-two');
    check(waits()).equals(words('Harbour'));

    chat.emit(step(0, waits: false));
    await until(() => !shown().contains(words('Harbour')));
    check(waits()).equals(words('Marina'));

    container.read(stopGenerationProvider)();
    await send;
    await until(() => !visible().last.isStreaming);
    check(waits()).isNull();
  });
}
