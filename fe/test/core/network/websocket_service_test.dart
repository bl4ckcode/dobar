import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:barz/core/services/websocket/websocket_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late int connections;

  Future<WebSocketService> serve(
    Future<void> Function(WebSocket socket) onSocket, {
    int maxReconnectAttempts = 3,
  }) async {
    connections = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      connections++;
      await onSocket(await WebSocketTransformer.upgrade(request));
    });
    addTearDown(() => server.close(force: true));
    final service = WebSocketService(
      baseUrl: 'ws://127.0.0.1:${server.port}',
      path: '/ws/orders/1/status',
      reconnectDelay: const Duration(milliseconds: 5),
      maxReconnectAttempts: maxReconnectAttempts,
    );
    addTearDown(service.dispose);
    return service;
  }

  test('gives up on a server that accepts and drops every socket', () async {
    final service = await serve((socket) => socket.close(1011));
    final gaveUp = service.stateStream.firstWhere(
      (state) => state == WebSocketState.error,
    );
    await service.connect();
    await gaveUp.timeout(const Duration(seconds: 5));
    expect(connections, 4, reason: 'the first attempt plus three retries');
  });

  test('a socket that delivered data gets its full retries back', () async {
    final service = await serve((socket) async {
      socket.add(jsonEncode({'type': 'connected'}));
      await socket.close();
    });
    final messages = service.messages.take(6).toList();
    await service.connect();
    expect(
      await messages.timeout(const Duration(seconds: 5)),
      hasLength(6),
      reason: 'more connections than maxReconnectAttempts allows in a row',
    );
  });

  test('stopping while connecting leaves no socket open', () async {
    final closed = Completer<void>();
    final service = await serve((socket) async {
      socket.listen((_) {}, onDone: closed.complete);
    });
    final connecting = service.connect();
    await service.dispose();
    await connecting;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(service.isConnected, isFalse);
    if (connections > 0) {
      await closed.future.timeout(const Duration(seconds: 5));
    }
  });
}
