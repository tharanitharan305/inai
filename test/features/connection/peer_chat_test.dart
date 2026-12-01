import 'dart:async';
import 'dart:convert';

import 'package:double_ratchet/double_ratchet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inai/features/connection/peer_chat.dart';
import 'package:inai/features/connection/peer_chat_crypto.dart';

void main() {
  test(
    'Signal-derived sessions encrypt, decrypt, and survive restart',
    () async {
      final aliceStorage = _MemoryStore();
      final bobStorage = _MemoryStore();
      final alice = PeerChatCrypto(aliceStorage, 'alice');
      final bob = PeerChatCrypto(bobStorage, 'bob');
      await alice.initialize();
      await bob.initialize();
      final chatId = 'a' * 32;
      final aliceAddress = '${alice.userId}:$chatId';
      final bobAddress = '${bob.userId}:$chatId';
      final bobBundle = await bob.createPreKeyBundle();

      await alice.startSession(bobAddress, bobBundle);
      final firstMessage = await alice.encrypt(
        bobAddress,
        utf8.encode('hello from Alice'),
      );
      final tampered = [...firstMessage];
      tampered[tampered.length - 1] ^= 1;
      await expectLater(
        bob.decrypt(aliceAddress, tampered),
        throwsA(isA<InvalidMessageException>()),
      );
      expect(
        utf8.decode(await bob.decrypt(aliceAddress, firstMessage)),
        'hello from Alice',
      );

      final reply = await bob.encrypt(
        aliceAddress,
        utf8.encode('hello from Bob'),
      );
      final restoredAlice = PeerChatCrypto(aliceStorage, 'alice');
      await restoredAlice.initialize();
      expect(
        utf8.decode(await restoredAlice.decrypt(bobAddress, reply)),
        'hello from Bob',
      );
    },
  );

  test(
    'QR identity is signed, expires, and contains no private seed',
    () async {
      final store = _MemoryStore();
      final crypto = PeerChatCrypto(store, 'alice');
      await crypto.initialize();
      final issuedAt = DateTime.utc(2026, 11, 30, 8);
      final endpoint = PeerEndpoint(
        userId: crypto.userId,
        username: 'Alice',
        projectId: 'alice-inai-base',
        appId: '1:123:web:inai',
        apiKey: 'AIzaSyPublicFirebaseKey123',
        messagingSenderId: '123',
        databaseId: '(default)',
        preKeyBundle: await crypto.createPreKeyBundle(now: issuedAt),
      );
      final invite = PeerInvite(
        endpoint: endpoint,
        invitationId: '0123456789abcdef0123456789abcdef',
        invitationSecret:
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        issuedAt: issuedAt,
        expiresAt: issuedAt.add(inaiInviteLifetime),
      );
      final payload = invite.toQrPayload();
      final decoded = PeerInvite.fromQrPayload(
        payload,
        now: issuedAt.add(const Duration(minutes: 1)),
      );
      final storedSeed = store.values['alice.identity-seed']!;

      expect(decoded.endpoint.userId, crypto.userId);
      expect(decoded.endpoint.projectId, 'alice-inai-base');
      expect(payload, isNot(contains(storedSeed)));
      expect(
        () => PeerInvite.fromQrPayload(
          payload,
          now: issuedAt.add(const Duration(minutes: 31)),
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('resetting a conversation removes only its local chat state', () async {
    final store = _MemoryStore();
    final crypto = PeerChatCrypto(store, 'alice');
    await crypto.initialize();
    final chatId = List.filled(32, 'a').join();
    final peerAddress = 'peer:$chatId';
    await crypto.writeLocal('history.$chatId', 'messages');
    await crypto.writeLocal('sentSequence.$chatId', '2');
    await crypto.writeLocal('receivedSequence.$chatId', '1');
    await crypto.writeLocal('history.other-chat', 'keep');

    await crypto.resetConversation(chatId, peerAddress);

    expect(await crypto.readLocal('history.$chatId'), isNull);
    expect(await crypto.readLocal('sentSequence.$chatId'), isNull);
    expect(await crypto.readLocal('receivedSequence.$chatId'), isNull);
    expect(await crypto.readLocal('history.other-chat'), 'keep');
    expect(store.values['alice.identity-seed'], isNotNull);
  });

  test(
    'pending mutual QR connection opens only after encrypted handshake',
    () async {
      final alice = await _owner('Alice', 'alice-inai-base');
      final bob = await _owner('Bob', 'bobby-inai-base');
      final repository = _FakePeerChatRepository(owner: bob);
      final viewModel = PeerChatViewModel(repository: repository);
      await viewModel.setupOwner(
        projectId: bob.endpoint.projectId,
        displayName: bob.endpoint.username,
      );

      await viewModel.respondToInvite(alice.invite);
      expect(viewModel.response, isNotNull);
      expect(viewModel.isChatOpen, isFalse);

      repository.connection!.isEstablished = true;
      repository.messages.add(const []);
      await Future<void>.delayed(Duration.zero);
      expect(viewModel.isChatOpen, isTrue);

      await viewModel.sendMessage('secret hello');
      expect(repository.sentMessages, ['secret hello']);
      viewModel.closeChat();
      expect(viewModel.connection, isNull);
      expect(viewModel.isChatOpen, isFalse);
      viewModel.dispose();
    },
  );

  test('resetting a pending attempt clears its selected state', () async {
    final alice = await _owner('Alice', 'alice-inai-base');
    final bob = await _owner('Bob', 'bobby-inai-base');
    final repository = _FakePeerChatRepository(owner: bob);
    final viewModel = PeerChatViewModel(repository: repository);
    await viewModel.setupOwner(
      projectId: bob.endpoint.projectId,
      displayName: bob.endpoint.username,
    );

    await viewModel.respondToInvite(alice.invite);
    final connection = repository.connection!;
    await viewModel.removePendingConnection(connection);

    expect(repository.removedConnections, [connection.chatId]);
    expect(viewModel.connection, isNull);
    expect(viewModel.response, isNull);
    expect(viewModel.isChatOpen, isFalse);
    viewModel.dispose();
  });
}

Future<PeerChatOwner> _owner(String username, String projectId) async {
  final crypto = PeerChatCrypto(_MemoryStore(), 'test.$projectId');
  await crypto.initialize();
  final now = DateTime.now().toUtc();
  final endpoint = PeerEndpoint(
    userId: crypto.userId,
    username: username,
    projectId: projectId,
    appId: '1:123:web:inai',
    apiKey: 'AIzaSyPublicFirebaseKey123',
    messagingSenderId: '123',
    databaseId: '(default)',
    preKeyBundle: await crypto.createPreKeyBundle(),
  );
  return PeerChatOwner(
    endpoint: endpoint,
    invite: PeerInvite(
      endpoint: endpoint,
      invitationId: '0123456789abcdef0123456789abcdef',
      invitationSecret:
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      issuedAt: now,
      expiresAt: now.add(inaiInviteLifetime),
    ),
    crypto: crypto,
  );
}

class _MemoryStore implements PeerKeyValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _FakePeerChatRepository implements PeerChatRepository {
  _FakePeerChatRepository({required this.owner});

  final PeerChatOwner owner;
  final messages = StreamController<List<PeerChatMessage>>.broadcast(
    sync: true,
  );
  final sentMessages = <String>[];
  final removedConnections = <String>[];
  PeerChatConnection? connection;

  @override
  void dispose() => messages.close();

  @override
  Future<PeerChatOwner> prepareOwner({
    required String projectId,
    required String displayName,
  }) async => owner;

  @override
  Future<PeerConnectionAttempt> respondToInvite({
    required PeerChatOwner owner,
    required PeerInvite invite,
  }) async {
    final response = PeerResponse(
      endpoint: owner.endpoint,
      invitationId: invite.invitationId,
      invitationSecret: invite.invitationSecret,
      issuedAt: DateTime.now().toUtc(),
      expiresAt: invite.expiresAt,
    );
    connection = PeerChatConnection(
      localEndpoint: owner.endpoint,
      peerEndpoint: invite.endpoint,
      chatId: invite.invitationId,
      crypto: owner.crypto,
      isEstablished: false,
    );
    return PeerConnectionAttempt(connection: connection!, response: response);
  }

  @override
  Future<PeerChatConnection> confirmResponse({
    required PeerChatOwner owner,
    required PeerResponse response,
  }) async {
    connection = PeerChatConnection(
      localEndpoint: owner.endpoint,
      peerEndpoint: response.endpoint,
      chatId: response.invitationId,
      crypto: owner.crypto,
      isEstablished: true,
    );
    return connection!;
  }

  @override
  Stream<List<PeerChatMessage>> watchMessages(PeerChatConnection connection) =>
      messages.stream;

  @override
  Future<void> sendMessage(PeerChatConnection connection, String text) async {
    sentMessages.add(text);
  }

  @override
  Future<void> removePendingConnection(PeerChatConnection connection) async {
    removedConnections.add(connection.chatId);
  }
}
