// The HTTP transport to a plugin, with one guarantee added to mcp_dart: a tool
// call or an action never reaches the plugin twice (verbindung.dart).

import 'package:mcp_dart/mcp_dart.dart';

import 'verbindung.dart' show methodeAktion;

/// Whether [method] may change something, so that running it twice does harm.
bool _mustNotRepeat(String method) => method == Method.toolsCall || method == methodeAktion;

/// A call or an action whose answer can no longer come: the connection broke, or
/// the session changed. Whether the plugin ran it is unknown.
class InterruptedRequest implements Exception {
  const InterruptedRequest(this.session, this.cause);

  /// The session the request was sent in.
  final String? session;

  /// What mcp_dart reported.
  final Object cause;

  @override
  String toString() => '$cause';
}

/// Keeps mcp_dart from repeating a call or an action that may already have
/// reached the plugin.
///
/// `McpClient.request` answers every [StaleSessionError] with a new session and
/// sends the request there once more; nothing else in mcp_dart, package:http or
/// dart:io sends a POST again as moocp uses them (no OAuth, no credentials; a
/// redirected POST becomes a GET). The error has several causes, and only one
/// proves that the plugin did not take the request: its session was rejected
/// before or instead of running it. The others come after sending, when the
/// session changed in the meantime or when resuming the broken SSE answer was
/// rejected. For those, [send] throws [InterruptedRequest], which the client
/// passes on.
///
/// This relies on the plugin using HTTP 404 as MCP defines it, for an unknown
/// session only. A plugin that runs a call and then answers 404 gets it again.
///
/// The harmless repetition stays: without it, the first call after a restart
/// nobody noticed would fail although the restarted plugin could run it.
/// Resuming a broken SSE answer in the same session stays too; that only
/// fetches the answer.
class AtMostOnceTransport extends StreamableHttpClientTransport {
  AtMostOnceTransport(super.url, {super.opts});

  @override
  Future<void> send(
    JsonRpcMessage message, {
    int? relatedRequestId,
    String? resumptionToken,
    void Function(String)? onResumptionToken,
  }) async {
    if (message is! JsonRpcRequest || !_mustNotRepeat(message.method)) {
      return super.send(
        message,
        relatedRequestId: relatedRequestId,
        resumptionToken: resumptionToken,
        onResumptionToken: onResumptionToken,
      );
    }
    final session = sessionId;
    var answerBegan = resumptionToken != null;
    try {
      await super.send(
        message,
        relatedRequestId: relatedRequestId,
        resumptionToken: resumptionToken,
        // mcp_dart resumes only an answer that carried an event ID, and
        // reports every ID here first.
        onResumptionToken: (token) {
          answerBegan = true;
          onResumptionToken?.call(token);
        },
      );
    } on StaleSessionError catch (e, stack) {
      if (!answerBegan && e.message == _rejected) rethrow;
      Error.throwWithStackTrace(InterruptedRequest(session, e), stack);
    } on McpError catch (e, stack) {
      // With any other code the plugin did answer, for example with HTTP 500.
      if (e.code != ErrorCode.connectionClosed.value) rethrow;
      Error.throwWithStackTrace(InterruptedRequest(session, e), stack);
    } catch (e, stack) {
      Error.throwWithStackTrace(InterruptedRequest(session, e), stack);
    }
  }

  /// What mcp_dart says when the session was rejected. It has no other mark
  /// for the difference to a session that changed after sending. If the text
  /// changes, calls fail instead of being repeated.
  static const _rejected = 'Session not found';
}
