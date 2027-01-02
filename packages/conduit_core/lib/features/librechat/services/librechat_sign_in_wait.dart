/// A tool of a running answer whose server waits for the person to sign in to it, in
/// LibreChat's web page. LibreChat sends the step with a link (`auth`) and until when it
/// waits (`expires_at`), and once more without them as it goes on. The link is an
/// unchecked text from a server, and LibreChat takes it only from a browser of its own:
/// it is neither shown nor opened.
library;

import 'package:clock/clock.dart';

const _oauthPrefix = 'oauth_mcp_';

/// Whether [part] only asks for a sign-in, before the answer begins. Its place is the
/// first part's of the answer.
bool isLibreChatSignInPrompt(Map<String, dynamic>? part) {
  final call = part?['tool_call'];
  return call is Map && isLibreChatSignInPromptName(call['name']);
}

bool isLibreChatSignInPromptName(Object? name) =>
    name is String && name.startsWith(_oauthPrefix);

/// What [call], a `tool_call` part's, waits for a sign-in to; null while it doesn't.
String? libreChatSignInServer(Map<String, dynamic> call) {
  final auth = call['auth'];
  if (auth is! String || auth.isEmpty || call['progress'] == 1) return null;
  if (call['output'] != null) return null;
  final until = _untilOf(call);
  if (until != null && !clock.now().isBefore(until)) return null;
  final name = call['name'];
  return name is String && name.isNotEmpty ? _serverOf(name) : null;
}

/// What the first tool in [parts] that waits for a sign-in waits for; null once none does.
String? libreChatSignInWait(List<Map<String, dynamic>> parts) {
  for (final part in parts) {
    if (part['tool_call'] case final Map<String, dynamic> call) {
      if (libreChatSignInServer(call) case final server?) return server;
    }
  }
  return null;
}

/// When the first of the waits in [parts] runs out.
DateTime? libreChatSignInEnds(List<Map<String, dynamic>> parts) {
  DateTime? first;
  for (final part in parts) {
    final call = part['tool_call'];
    if (call is! Map<String, dynamic> || libreChatSignInServer(call) == null) {
      continue;
    }
    final until = _untilOf(call);
    if (until != null && (first == null || until.isBefore(first))) {
      first = until;
    }
  }
  return first;
}

DateTime? _untilOf(Map<String, dynamic> call) => switch (call['expires_at']) {
  final num ms when ms.isFinite && ms.abs() < 8640000000000000 =>
    DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true),
  _ => null,
};

/// The server in a tool's [name], as LibreChat puts the two together
/// (`splitMCPToolKey`, `isActionTool`): `tool_mcp_server`, or `tool_action_tide_test`
/// for an Action, with `_` or `---` for the domain's dots. A domain longer than ten
/// characters is encoded, in ten. The tool's own name where there is none to read.
String _serverOf(String name) {
  if (isLibreChatSignInPromptName(name)) {
    return name.substring(_oauthPrefix.length);
  }
  final mcp = name.indexOf('_mcp_');
  final action = name.indexOf('_action_');
  // `_action_` in a tool's name has the server after it; in an Action's it is the last.
  if (action > 0 && (mcp < 0 || mcp < action)) {
    final cut = name.lastIndexOf('_action_');
    final domain = name.substring(cut + '_action_'.length);
    final dotted = domain.replaceAll('---', '.').replaceAll('_', '.');
    final encoded = domain.length == 10 && !dotted.contains('.');
    return domain.isEmpty || encoded ? name.substring(0, cut) : dotted;
  }
  final server = mcp < 0
      ? ''
      : name.substring(name.lastIndexOf('_mcp_') + '_mcp_'.length);
  return server.isEmpty ? name : server;
}
