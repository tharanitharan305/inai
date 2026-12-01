import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:double_ratchet/double_ratchet.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebridge_flutter/firebridge_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'inai_chat_rules.dart';
import 'peer_chat_crypto.dart';

const inaiInviteLifetime = Duration(minutes: 30);
const inaiMessageLimit = 2000;
const _chatCollection = 'public_chats';
const _messageCollection = 'messages';
const _historyLimit = 1000;

class PeerEndpoint {
  const PeerEndpoint({
    required this.userId,
    required this.username,
    required this.projectId,
    required this.appId,
    required this.apiKey,
    required this.messagingSenderId,
    required this.databaseId,
    required this.preKeyBundle,
  });

  final String userId;
  final String username;
  final String projectId;
  final String appId;
  final String apiKey;
  final String messagingSenderId;
  final String databaseId;
  final String preKeyBundle;

  Map<String, Object?> toJson() => {
    'userId': userId,
    'username': username,
    'projectId': projectId,
    'appId': appId,
    'apiKey': apiKey,
    'messagingSenderId': messagingSenderId,
    'databaseId': databaseId,
    'preKeyBundle': preKeyBundle,
  };

  factory PeerEndpoint.fromJson(Map<String, dynamic> json) {
    final userId = json['userId'];
    final username = json['username'];
    final projectId = json['projectId'];
    final appId = json['appId'];
    final apiKey = json['apiKey'];
    final messagingSenderId = json['messagingSenderId'];
    final databaseId = json['databaseId'];
    final encodedBundle = json['preKeyBundle'];
    if (userId is! String ||
        !_userIdPattern.hasMatch(userId) ||
        username is! String ||
        username.trim().isEmpty ||
        username.length > 120 ||
        projectId is! String ||
        !_projectIdPattern.hasMatch(projectId) ||
        appId is! String ||
        appId.isEmpty ||
        appId.length > 256 ||
        apiKey is! String ||
        apiKey.length < 10 ||
        apiKey.length > 256 ||
        messagingSenderId is! String ||
        messagingSenderId.isEmpty ||
        messagingSenderId.length > 64 ||
        databaseId is! String ||
        !_databaseIdPattern.hasMatch(databaseId) ||
        encodedBundle is! String ||
        encodedBundle.isEmpty ||
        encodedBundle.length > 2048) {
      throw const FormatException('The peer identity is incomplete.');
    }

    final bundle = PreKeyBundle.decode(base64Url.decode(encodedBundle));
    final expectedUserId = base64Url
        .encode(bundle.identityKey.ed25519)
        .replaceAll('=', '');
    if (userId != expectedUserId) {
      throw const FormatException(
        'The peer identity does not match the signing public key.',
      );
    }
    return PeerEndpoint(
      userId: userId,
      username: username.trim(),
      projectId: projectId,
      appId: appId,
      apiKey: apiKey,
      messagingSenderId: messagingSenderId,
      databaseId: databaseId,
      preKeyBundle: encodedBundle,
    );
  }
}

class PeerInvite {
  const PeerInvite({
    required this.endpoint,
    required this.invitationId,
    required this.invitationSecret,
    required this.issuedAt,
    required this.expiresAt,
  });

  final PeerEndpoint endpoint;
  final String invitationId;
  final String invitationSecret;
  final DateTime issuedAt;
  final DateTime expiresAt;

  String toQrPayload() => jsonEncode({
    'app': 'inai',
    'type': 'peer-invite',
    'version': 2,
    ...endpoint.toJson(),
    'invitationId': invitationId,
    'invitationSecret': invitationSecret,
    'issuedAt': issuedAt.toUtc().millisecondsSinceEpoch,
    'expiresAt': expiresAt.toUtc().millisecondsSinceEpoch,
  });

  static PeerInvite fromQrPayload(String payload, {DateTime? now}) {
    final json = _decodeQrPayload(payload, 'peer-invite');
    final endpoint = PeerEndpoint.fromJson(json);
    final invitationId = json['invitationId'];
    final invitationSecret = json['invitationSecret'];
    final issuedAtMs = json['issuedAt'];
    final expiresAtMs = json['expiresAt'];
    if (invitationId is! String ||
        !_invitationIdPattern.hasMatch(invitationId) ||
        invitationSecret is! String ||
        !_invitationSecretPattern.hasMatch(invitationSecret) ||
        issuedAtMs is! int ||
        expiresAtMs is! int) {
      throw const FormatException('The INAI invitation is incomplete.');
    }
    final issuedAt = DateTime.fromMillisecondsSinceEpoch(
      issuedAtMs,
      isUtc: true,
    );
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(
      expiresAtMs,
      isUtc: true,
    );
    final currentTime = (now ?? DateTime.now()).toUtc();
    if (issuedAt.isAfter(currentTime.add(const Duration(minutes: 5))) ||
        !expiresAt.isAfter(currentTime) ||
        !expiresAt.isAfter(issuedAt) ||
        expiresAt.difference(issuedAt) > inaiInviteLifetime) {
      throw const FormatException(
        'This invitation has expired. Ask the person to show a new QR code.',
      );
    }
    return PeerInvite(
      endpoint: endpoint,
      invitationId: invitationId,
      invitationSecret: invitationSecret,
      issuedAt: issuedAt,
      expiresAt: expiresAt,
    );
  }
}

class PeerResponse {
  const PeerResponse({
    required this.endpoint,
    required this.invitationId,
    required this.invitationSecret,
    required this.issuedAt,
    required this.expiresAt,
  });

  final PeerEndpoint endpoint;
  final String invitationId;
  final String invitationSecret;
  final DateTime issuedAt;
  final DateTime expiresAt;

  String toQrPayload() => jsonEncode({
    'app': 'inai',
    'type': 'peer-response',
    'version': 2,
    ...endpoint.toJson(),
    'invitationId': invitationId,
    'invitationSecret': invitationSecret,
    'issuedAt': issuedAt.toUtc().millisecondsSinceEpoch,
    'expiresAt': expiresAt.toUtc().millisecondsSinceEpoch,
  });

  static PeerResponse fromQrPayload(String payload, {DateTime? now}) {
    final json = _decodeQrPayload(payload, 'peer-response');
    final endpoint = PeerEndpoint.fromJson(json);
    final invitationId = json['invitationId'];
    final invitationSecret = json['invitationSecret'];
    final issuedAtMs = json['issuedAt'];
    final expiresAtMs = json['expiresAt'];
    if (invitationId is! String ||
        !_invitationIdPattern.hasMatch(invitationId) ||
        invitationSecret is! String ||
        !_invitationSecretPattern.hasMatch(invitationSecret) ||
        issuedAtMs is! int ||
        expiresAtMs is! int) {
      throw const FormatException('The INAI response QR is incomplete.');
    }
    final issuedAt = DateTime.fromMillisecondsSinceEpoch(
      issuedAtMs,
      isUtc: true,
    );
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(
      expiresAtMs,
      isUtc: true,
    );
    final currentTime = (now ?? DateTime.now()).toUtc();
    if (issuedAt.isAfter(currentTime.add(const Duration(minutes: 5))) ||
        !expiresAt.isAfter(currentTime) ||
        !expiresAt.isAfter(issuedAt) ||
        expiresAt.difference(issuedAt) > inaiInviteLifetime) {
      throw const FormatException(
        'This response has expired. Ask the person to scan a new invitation.',
      );
    }
    return PeerResponse(
      endpoint: endpoint,
      invitationId: invitationId,
      invitationSecret: invitationSecret,
      issuedAt: issuedAt,
      expiresAt: expiresAt,
    );
  }
}

class PeerChatOwner {
  PeerChatOwner({
    required this.endpoint,
    required this.invite,
    required this.crypto,
    List<PeerChatConnection> connections = const [],
  }) : connections = [...connections];

  final PeerEndpoint endpoint;
  final PeerInvite invite;
  final PeerChatCrypto crypto;
  final List<PeerChatConnection> connections;
}

class PeerChatConnection {
  PeerChatConnection({
    required this.localEndpoint,
    required this.peerEndpoint,
    required this.chatId,
    required this.crypto,
    required this.isEstablished,
    this.peerHandshakeReceived = false,
  });

  final PeerEndpoint localEndpoint;
  final PeerEndpoint peerEndpoint;
  final String chatId;
  final PeerChatCrypto crypto;
  bool isEstablished;
  bool peerHandshakeReceived;
  List<PeerChatMessage> localMessages = [];
  int lastSequence = 0;
  final Set<String> processedMessageIds = {};

  String get peerAddress => '${peerEndpoint.userId}:$chatId';

  Map<String, Object?> toJson() => {
    'chatId': chatId,
    'peerEndpoint': peerEndpoint.toJson(),
    'isEstablished': isEstablished,
    'peerHandshakeReceived': peerHandshakeReceived,
  };
}

class PeerConnectionAttempt {
  const PeerConnectionAttempt({
    required this.connection,
    required this.response,
  });

  final PeerChatConnection connection;
  final PeerResponse response;
}

class PeerChatMessage {
  const PeerChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.createdAt,
    required this.isMine,
  });

  final String id;
  final String senderId;
  final String senderName;
  final String text;
  final DateTime createdAt;
  final bool isMine;

  Map<String, Object?> toJson() => {
    'id': id,
    'senderId': senderId,
    'senderName': senderName,
    'text': text,
    'createdAt': createdAt.toUtc().millisecondsSinceEpoch,
    'isMine': isMine,
  };

  factory PeerChatMessage.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final senderId = json['senderId'];
    final senderName = json['senderName'];
    final text = json['text'];
    final createdAt = json['createdAt'];
    final isMine = json['isMine'];
    if (id is! String ||
        senderId is! String ||
        senderName is! String ||
        text is! String ||
        createdAt is! int ||
        isMine is! bool) {
      throw const FormatException('Stored chat history is invalid.');
    }
    return PeerChatMessage(
      id: id,
      senderId: senderId,
      senderName: senderName,
      text: text,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt, isUtc: true),
      isMine: isMine,
    );
  }
}

abstract interface class PeerChatRepository {
  void dispose();

  Future<PeerChatOwner> prepareOwner({
    required String projectId,
    required String displayName,
  });

  Future<PeerConnectionAttempt> respondToInvite({
    required PeerChatOwner owner,
    required PeerInvite invite,
  });

  Future<PeerChatConnection> confirmResponse({
    required PeerChatOwner owner,
    required PeerResponse response,
  });

  Stream<List<PeerChatMessage>> watchMessages(PeerChatConnection connection);

  Future<void> sendMessage(PeerChatConnection connection, String text);

  Future<void> removePendingConnection(PeerChatConnection connection);
}

typedef PeerChatCryptoFactory = PeerChatCrypto Function(String projectId);
typedef FirestoreRulesDeployer =
    Future<void> Function(
      String projectId, {
      required String source,
      required List<String> replaceableSources,
    });

class FirebasePeerChatRepository implements PeerChatRepository {
  FirebasePeerChatRepository({
    http.Client? client,
    Future<String> Function()? getCloudAccessToken,
    FirestoreRulesDeployer? firestoreRulesDeployer,
    PeerChatCryptoFactory? cryptoFactory,
  }) : _client = client ?? http.Client(),
       _getCloudAccessToken =
           getCloudAccessToken ?? Firebridge.auth.getValidAccessToken,
       _firestoreRulesDeployer =
           firestoreRulesDeployer ??
           ((projectId, {required source, required replaceableSources}) =>
               Firebridge.projects.deployFirestoreRules(
                 projectId,
                 source: source,
                 replaceableSources: replaceableSources,
               )),
       _cryptoFactory =
           cryptoFactory ??
           ((projectId) => PeerChatCrypto(
             FlutterSecurePeerKeyValueStore(),
             'inai.$projectId',
           ));

  final http.Client _client;
  final Future<String> Function() _getCloudAccessToken;
  final FirestoreRulesDeployer _firestoreRulesDeployer;
  final PeerChatCryptoFactory _cryptoFactory;
  final Map<String, FirebaseApp> _firebaseApps = {};
  final Map<String, PeerChatOwner> _owners = {};

  @override
  void dispose() => _client.close();

  @override
  Future<PeerChatOwner> prepareOwner({
    required String projectId,
    required String displayName,
  }) async {
    final normalizedName = _validatedDisplayName(displayName);
    final config = await _ensureWebConfig(projectId);
    await _firestoreRulesDeployer(
      projectId,
      source: inaiChatFirestoreRules,
      replaceableSources: [inaiLegacyChatFirestoreRules],
    );

    final crypto = _cryptoFactory(projectId);
    await crypto.initialize();
    final issuedAt = DateTime.now().toUtc();
    final invite = PeerInvite(
      endpoint: PeerEndpoint(
        userId: crypto.userId,
        username: normalizedName,
        projectId: projectId,
        appId: config.appId,
        apiKey: config.apiKey,
        messagingSenderId: config.messagingSenderId,
        databaseId: '(default)',
        preKeyBundle: await crypto.createPreKeyBundle(),
      ),
      invitationId: _createHex(16),
      invitationSecret: _createHex(32),
      issuedAt: issuedAt,
      expiresAt: issuedAt.add(inaiInviteLifetime),
    );
    final connections = await _loadConnections(crypto, invite.endpoint);
    final owner = PeerChatOwner(
      endpoint: invite.endpoint,
      invite: invite,
      crypto: crypto,
      connections: connections,
    );
    _owners[projectId] = owner;
    return owner;
  }

  @override
  Future<PeerConnectionAttempt> respondToInvite({
    required PeerChatOwner owner,
    required PeerInvite invite,
  }) async {
    if (invite.expiresAt.isBefore(DateTime.now().toUtc())) {
      throw const FormatException('This invitation has expired.');
    }
    if (invite.endpoint.projectId == owner.endpoint.projectId ||
        invite.endpoint.userId == owner.endpoint.userId) {
      throw const FormatException('This QR code belongs to your own identity.');
    }
    final bundle = PreKeyBundle.decode(
      base64Url.decode(invite.endpoint.preKeyBundle),
    );
    if (!await bundle.verify(inaiPeerChatProtocol)) {
      throw const FormatException('The peer pre-key signature is invalid.');
    }
    final responseTime = DateTime.now().toUtc();
    final responseEndpoint = PeerEndpoint(
      userId: owner.crypto.userId,
      username: owner.endpoint.username,
      projectId: owner.endpoint.projectId,
      appId: owner.endpoint.appId,
      apiKey: owner.endpoint.apiKey,
      messagingSenderId: owner.endpoint.messagingSenderId,
      databaseId: owner.endpoint.databaseId,
      preKeyBundle: await owner.crypto.createPreKeyBundle(),
    );
    final response = PeerResponse(
      endpoint: responseEndpoint,
      invitationId: invite.invitationId,
      invitationSecret: invite.invitationSecret,
      issuedAt: responseTime,
      expiresAt: invite.expiresAt,
    );
    final connection = PeerChatConnection(
      localEndpoint: responseEndpoint,
      peerEndpoint: invite.endpoint,
      chatId: invite.invitationId,
      crypto: owner.crypto,
      isEstablished: false,
    );
    await _storeConnection(owner, connection);
    return PeerConnectionAttempt(connection: connection, response: response);
  }

  @override
  Future<PeerChatConnection> confirmResponse({
    required PeerChatOwner owner,
    required PeerResponse response,
  }) async {
    if (response.invitationId != owner.invite.invitationId ||
        response.invitationSecret != owner.invite.invitationSecret) {
      throw const FormatException(
        'This response does not match the invitation you showed.',
      );
    }
    if (!response.expiresAt.isAfter(DateTime.now().toUtc())) {
      throw const FormatException('This response QR has expired.');
    }
    if (response.endpoint.projectId == owner.endpoint.projectId ||
        response.endpoint.userId == owner.endpoint.userId) {
      throw const FormatException(
        'This response belongs to your own identity.',
      );
    }
    final connection = PeerChatConnection(
      localEndpoint: owner.endpoint,
      peerEndpoint: response.endpoint,
      chatId: response.invitationId,
      crypto: owner.crypto,
      isEstablished: true,
    );
    await owner.crypto.startSession(
      connection.peerAddress,
      response.endpoint.preKeyBundle,
    );
    await _storeConnection(owner, connection);
    await _sendEncryptedPayload(connection, {'type': 'connection-ready'});
    return connection;
  }

  @override
  Stream<List<PeerChatMessage>> watchMessages(
    PeerChatConnection connection,
  ) async* {
    connection.localMessages = await _loadHistory(connection);
    final savedSequence = await connection.crypto.readLocal(
      'receivedSequence.${connection.chatId}',
    );
    final initialSequence = int.tryParse(savedSequence ?? '') ?? 0;
    connection.lastSequence = initialSequence;
    yield _sortedMessages(connection.localMessages);

    final firestore = FirebaseFirestore.instanceFor(
      app: await _firebaseApp(connection.peerEndpoint),
      databaseId: connection.peerEndpoint.databaseId,
    );
    final updates = firestore
        .collection('$_chatCollection/${connection.chatId}/$_messageCollection')
        .where('sequence', isGreaterThan: initialSequence)
        .orderBy('sequence')
        .snapshots();

    await for (final snapshot in updates) {
      final documents = [...snapshot.docs]
        ..sort(
          (a, b) => (a.data()['sequence'] as int).compareTo(
            b.data()['sequence'] as int,
          ),
        );
      for (final document in documents) {
        if (connection.processedMessageIds.contains(document.id)) continue;
        final data = document.data();
        final sequence = data['sequence'];
        if (sequence is! int ||
            sequence <= connection.lastSequence ||
            data['messageId'] != document.id ||
            data['conversationId'] != connection.chatId ||
            data['senderId'] != connection.peerEndpoint.userId ||
            data['recipientId'] != connection.localEndpoint.userId ||
            data['encryptionVersion'] != 1 ||
            data['ciphertext'] is! String ||
            data['sentAt'] is! Timestamp) {
          throw StateError(
            'A message in the public chat collection has invalid metadata.',
          );
        }
        final sentAt = (data['sentAt'] as Timestamp).toDate().toUtc();
        final ciphertext = base64Url.decode(data['ciphertext'] as String);
        await connection.crypto.decrypt(
          connection.peerAddress,
          ciphertext,
          onPlaintext: (plaintext) async {
            final payload = jsonDecode(utf8.decode(plaintext));
            if (payload is! Map<String, dynamic> ||
                payload['version'] != 1 ||
                payload['type'] is! String) {
              throw const FormatException('Encrypted message payload invalid.');
            }
            if (payload['type'] == 'connection-ready') {
              connection.isEstablished = true;
              connection.peerHandshakeReceived = true;
              await _persistConnections(connection);
              return;
            }
            if (payload['type'] != 'chat' ||
                payload['text'] is! String ||
                !(connection.isEstablished)) {
              throw const FormatException(
                'Encrypted chat payload is not valid for this connection.',
              );
            }
            connection.peerHandshakeReceived = true;
            await _persistConnections(connection);
            final message = PeerChatMessage(
              id: document.id,
              senderId: connection.peerEndpoint.userId,
              senderName: connection.peerEndpoint.username,
              text: payload['text'] as String,
              createdAt: sentAt,
              isMine: false,
            );
            await _appendHistory(connection, message);
          },
        );
        connection.processedMessageIds.add(document.id);
        connection.lastSequence = sequence;
        await connection.crypto.writeLocal(
          'receivedSequence.${connection.chatId}',
          '$sequence',
        );
      }
      yield _sortedMessages(connection.localMessages);
    }
  }

  @override
  Future<void> sendMessage(PeerChatConnection connection, String text) async {
    final normalized = text.trim();
    if (!connection.isEstablished) {
      throw StateError('The QR connection has not been confirmed yet.');
    }
    if (normalized.isEmpty || normalized.length > inaiMessageLimit) {
      throw StateError(
        'Messages must be between 1 and $inaiMessageLimit characters.',
      );
    }
    final id = _createHex(16);
    await _sendEncryptedPayload(connection, {
      'type': 'chat',
      'text': normalized,
    }, messageId: id);
    await _appendHistory(
      connection,
      PeerChatMessage(
        id: id,
        senderId: connection.localEndpoint.userId,
        senderName: connection.localEndpoint.username,
        text: normalized,
        createdAt: DateTime.now().toUtc(),
        isMine: true,
      ),
    );
  }

  @override
  Future<void> removePendingConnection(PeerChatConnection connection) async {
    if (connection.peerHandshakeReceived) {
      throw StateError('Established conversations cannot be reset here.');
    }
    final owner = _owners[connection.localEndpoint.projectId];
    if (owner == null) {
      throw StateError('The local project identity is not available.');
    }
    await owner.crypto.resetConversation(
      connection.chatId,
      connection.peerAddress,
    );
    owner.connections.removeWhere((item) => item.chatId == connection.chatId);
    await owner.crypto.writeLocal(
      'connections',
      jsonEncode(owner.connections.map((item) => item.toJson()).toList()),
    );
  }

  Future<void> _sendEncryptedPayload(
    PeerChatConnection connection,
    Map<String, Object?> payload, {
    String? messageId,
  }) async {
    final id = messageId ?? _createHex(16);
    final currentSequence =
        int.tryParse(
          await connection.crypto.readLocal(
                'sentSequence.${connection.chatId}',
              ) ??
              '',
        ) ??
        0;
    final sequence = currentSequence + 1;
    await connection.crypto.writeLocal(
      'sentSequence.${connection.chatId}',
      '$sequence',
    );
    final encrypted = await connection.crypto.encrypt(
      connection.peerAddress,
      utf8.encode(jsonEncode({'version': 1, ...payload})),
    );
    await Firebridge.use(
          connection.localEndpoint.projectId,
          databaseId: connection.localEndpoint.databaseId,
        ).firestore
        .collection('$_chatCollection/${connection.chatId}/$_messageCollection')
        .doc(id)
        .set({
          'messageId': id,
          'conversationId': connection.chatId,
          'senderId': connection.localEndpoint.userId,
          'recipientId': connection.peerEndpoint.userId,
          'ciphertext': base64Url.encode(encrypted),
          'encryptionVersion': 1,
          'sequence': sequence,
          'sentAt': DateTime.now().toUtc(),
        });
  }

  Future<void> _appendHistory(
    PeerChatConnection connection,
    PeerChatMessage message,
  ) async {
    if (connection.localMessages.any((existing) => existing.id == message.id)) {
      return;
    }
    connection.localMessages.add(message);
    if (connection.localMessages.length > _historyLimit) {
      connection.localMessages.removeRange(
        0,
        connection.localMessages.length - _historyLimit,
      );
    }
    await connection.crypto.writeLocal(
      'history.${connection.chatId}',
      jsonEncode(
        connection.localMessages.map((item) => item.toJson()).toList(),
      ),
    );
  }

  Future<List<PeerChatMessage>> _loadHistory(
    PeerChatConnection connection,
  ) async {
    final encoded = await connection.crypto.readLocal(
      'history.${connection.chatId}',
    );
    if (encoded == null) return [];
    final decoded = jsonDecode(encoded);
    if (decoded is! List<dynamic>) {
      throw const FormatException('Stored chat history is invalid.');
    }
    return decoded.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Stored chat message is invalid.');
      }
      return PeerChatMessage.fromJson(item);
    }).toList();
  }

  List<PeerChatMessage> _sortedMessages(List<PeerChatMessage> messages) {
    final sorted = [...messages]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List.unmodifiable(sorted);
  }

  Future<void> _storeConnection(
    PeerChatOwner owner,
    PeerChatConnection connection,
  ) async {
    final existingIndex = owner.connections.indexWhere(
      (item) => item.chatId == connection.chatId,
    );
    if (existingIndex < 0) {
      owner.connections.add(connection);
    } else {
      owner.connections[existingIndex] = connection;
    }
    await _persistConnections(connection);
  }

  Future<void> _persistConnections(PeerChatConnection connection) async {
    final owner = _owners[connection.localEndpoint.projectId];
    if (owner == null) return;
    await owner.crypto.writeLocal(
      'connections',
      jsonEncode(owner.connections.map((item) => item.toJson()).toList()),
    );
  }

  Future<List<PeerChatConnection>> _loadConnections(
    PeerChatCrypto crypto,
    PeerEndpoint localEndpoint,
  ) async {
    final encoded = await crypto.readLocal('connections');
    if (encoded == null) return [];
    final decoded = jsonDecode(encoded);
    if (decoded is! List<dynamic>) {
      throw const FormatException('Stored connections are invalid.');
    }
    return decoded.map((item) {
      if (item is! Map<String, dynamic> ||
          item['chatId'] is! String ||
          !_invitationIdPattern.hasMatch(item['chatId'] as String) ||
          item['peerEndpoint'] is! Map<String, dynamic> ||
          item['isEstablished'] is! bool) {
        throw const FormatException('Stored connection is invalid.');
      }
      return PeerChatConnection(
        localEndpoint: localEndpoint,
        peerEndpoint: PeerEndpoint.fromJson(
          item['peerEndpoint'] as Map<String, dynamic>,
        ),
        chatId: item['chatId'] as String,
        crypto: crypto,
        isEstablished: item['isEstablished'] as bool,
        peerHandshakeReceived:
            item['peerHandshakeReceived'] as bool? ??
            item['isEstablished'] as bool,
      );
    }).toList();
  }

  Future<FirebaseApp> _firebaseApp(PeerEndpoint endpoint) async {
    final appName = 'inai_${endpoint.projectId}';
    final existing = _firebaseApps[endpoint.projectId];
    if (existing != null) return existing;
    FirebaseApp? app;
    for (final existingApp in Firebase.apps) {
      if (existingApp.name == appName) {
        app = existingApp;
        break;
      }
    }
    final firebaseApp =
        app ??
        await Firebase.initializeApp(
          name: appName,
          options: FirebaseOptions(
            apiKey: endpoint.apiKey,
            appId: endpoint.appId,
            messagingSenderId: endpoint.messagingSenderId,
            projectId: endpoint.projectId,
          ),
        );
    _firebaseApps[endpoint.projectId] = firebaseApp;
    return firebaseApp;
  }

  Future<_FirebaseWebConfig> _ensureWebConfig(String projectId) async {
    final cloudToken = await _getCloudAccessToken();
    final appsUri = Uri.https(
      'firebase.googleapis.com',
      '/v1beta1/projects/$projectId/webApps',
      {'pageSize': '100'},
    );
    var response = await _client.get(
      appsUri,
      headers: {'Authorization': 'Bearer $cloudToken'},
    );
    var body = _decodeResponse(response, 'Firebase web app lookup');
    final apps = (body['apps'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .toList();
    Map<String, dynamic>? app;
    if (apps.isNotEmpty) {
      app = apps.cast<Map<String, dynamic>?>().firstWhere(
        (candidate) =>
            candidate?['displayName'] == 'INAI Web' ||
            candidate?['displayName'] == 'INAI',
        orElse: () => apps.first,
      );
    }
    if (app == null) {
      response = await _client.post(
        appsUri.replace(queryParameters: const {}),
        headers: {
          'Authorization': 'Bearer $cloudToken',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'displayName': 'INAI Web'}),
      );
      final operation = _decodeResponse(response, 'Firebase web app creation');
      app = await _waitForWebApp(operation, cloudToken);
    }

    final appId = app['appId'] as String? ?? '';
    if (appId.isEmpty) {
      throw StateError('Firebase did not return the INAI Web app ID.');
    }
    response = await _client.get(
      Uri.https(
        'firebase.googleapis.com',
        '/v1beta1/projects/$projectId/webApps/$appId/config',
      ),
      headers: {'Authorization': 'Bearer $cloudToken'},
    );
    body = _decodeResponse(response, 'Firebase web app configuration');
    final apiKey = body['apiKey'] as String? ?? '';
    final messagingSenderId = body['messagingSenderId'] as String? ?? '';
    if (apiKey.isEmpty || messagingSenderId.isEmpty) {
      throw StateError(
        'Firebase did not return complete public Web app configuration.',
      );
    }
    return _FirebaseWebConfig(
      appId: appId,
      apiKey: apiKey,
      messagingSenderId: messagingSenderId,
    );
  }

  Future<Map<String, dynamic>> _waitForWebApp(
    Map<String, dynamic> operation,
    String cloudToken,
  ) async {
    final operationName = operation['name'] as String? ?? '';
    if (operationName.isEmpty) {
      throw StateError('Firebase did not return a web app creation operation.');
    }
    for (var attempt = 0; attempt < 30; attempt++) {
      if (operation['done'] == true) {
        final error = operation['error'] as Map<String, dynamic>?;
        if (error != null) {
          throw StateError(
            'Firebase web app creation failed: '
            '${error['message'] ?? 'unknown error'}.',
          );
        }
        final result = operation['response'] as Map<String, dynamic>?;
        if (result == null) {
          throw StateError(
            'Firebase created the app without returning details.',
          );
        }
        return result;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
      final response = await _client.get(
        Uri.https('firebase.googleapis.com', '/v1beta1/$operationName'),
        headers: {'Authorization': 'Bearer $cloudToken'},
      );
      operation = _decodeResponse(response, 'Firebase web app provisioning');
    }
    throw TimeoutException('Firebase web app setup timed out.');
  }

  Map<String, dynamic> _decodeResponse(http.Response response, String action) {
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw StateError(
        '$action failed with an invalid response (HTTP ${response.statusCode}).',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded is Map<String, dynamic>
          ? decoded['error'] as Map<String, dynamic>?
          : null;
      throw StateError(
        '$action failed: '
        '${error?['message'] ?? 'HTTP ${response.statusCode}'}.',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw StateError('$action returned an invalid response.');
    }
    return decoded;
  }

  String _validatedDisplayName(String displayName) {
    final normalized = displayName.trim();
    if (normalized.isEmpty || normalized.length > 120) {
      throw const FormatException(
        'Your display name must be between 1 and 120 characters.',
      );
    }
    return normalized;
  }

  String _createHex(int byteCount) {
    final random = Random.secure();
    return List<int>.generate(
      byteCount,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }
}

class _FirebaseWebConfig {
  const _FirebaseWebConfig({
    required this.appId,
    required this.apiKey,
    required this.messagingSenderId,
  });

  final String appId;
  final String apiKey;
  final String messagingSenderId;
}

class PeerChatViewModel extends ChangeNotifier {
  PeerChatViewModel({required this.repository});

  final PeerChatRepository repository;
  PeerChatOwner? _owner;
  PeerChatConnection? _connection;
  PeerResponse? _response;
  List<PeerChatConnection> _connections = const [];
  List<PeerChatMessage> _messages = const [];
  String? _errorMessage;
  bool _isSettingUp = false;
  bool _isConnecting = false;
  bool _isLoadingMessages = false;
  bool _isSending = false;
  bool _isChatOpen = false;
  bool _isDisposed = false;
  StreamSubscription<List<PeerChatMessage>>? _messageSubscription;

  PeerChatOwner? get owner => _owner;
  PeerChatConnection? get connection => _connection;
  PeerResponse? get response => _response;
  List<PeerChatConnection> get connections => List.unmodifiable(_connections);
  List<PeerChatMessage> get messages => List.unmodifiable(_messages);
  String? get errorMessage => _errorMessage;
  bool get isSettingUp => _isSettingUp;
  bool get isConnecting => _isConnecting;
  bool get isLoadingMessages => _isLoadingMessages;
  bool get isSending => _isSending;
  bool get isChatOpen => _isChatOpen;

  Future<void> setupOwner({
    required String projectId,
    required String displayName,
  }) async {
    if (_isSettingUp || _isConnecting) return;
    _isSettingUp = true;
    _errorMessage = null;
    _notify();
    try {
      _owner = await repository.prepareOwner(
        projectId: projectId,
        displayName: displayName,
      );
      _connections = List.of(_owner!.connections);
    } catch (error) {
      _errorMessage = 'Could not prepare your secure QR identity: $error';
    } finally {
      _isSettingUp = false;
      _notify();
    }
  }

  Future<void> respondToInvite(PeerInvite invite) async {
    final owner = _owner;
    if (owner == null || _isConnecting) return;
    _isConnecting = true;
    _errorMessage = null;
    _notify();
    try {
      final attempt = await repository.respondToInvite(
        owner: owner,
        invite: invite,
      );
      _response = attempt.response;
      _connections = List.of(owner.connections);
      await openConnection(attempt.connection);
    } catch (error) {
      _errorMessage = 'Could not respond to this invitation: $error';
    } finally {
      _isConnecting = false;
      _notify();
    }
  }

  Future<void> confirmResponse(PeerResponse response) async {
    final owner = _owner;
    if (owner == null || _isConnecting) return;
    _isConnecting = true;
    _errorMessage = null;
    _notify();
    try {
      final connection = await repository.confirmResponse(
        owner: owner,
        response: response,
      );
      _response = null;
      _connections = List.of(owner.connections);
      await openConnection(connection);
    } catch (error) {
      _errorMessage = 'Could not confirm this QR response: $error';
    } finally {
      _isConnecting = false;
      _notify();
    }
  }

  Future<void> openConnection(PeerChatConnection connection) async {
    await _messageSubscription?.cancel();
    _connection = connection;
    _messages = List.of(connection.localMessages);
    _isChatOpen = connection.isEstablished;
    _isLoadingMessages = true;
    _errorMessage = null;
    _notify();
    _messageSubscription = repository
        .watchMessages(connection)
        .listen(
          (messages) {
            _messages = messages;
            if (connection.isEstablished) {
              _isChatOpen = true;
              _response = null;
            }
            _isLoadingMessages = false;
            _notify();
          },
          onError: (Object error, StackTrace stackTrace) {
            final details = error.toString();
            _errorMessage =
                details.contains('FirebaseCoreHostApi.initializeCore')
                ? 'Firebase Core did not initialize in this web build. Stop '
                      'the app, run `flutter clean` and `flutter pub get`, '
                      'then restart it before retrying.'
                : 'Secure message sync failed: $error';
            _isLoadingMessages = false;
            _notify();
          },
        );
  }

  void closeChat() {
    _isChatOpen = false;
    _messageSubscription?.cancel();
    _messageSubscription = null;
    _connection = null;
    _messages = const [];
    _notify();
  }

  Future<void> sendMessage(String text) async {
    final connection = _connection;
    final normalized = text.trim();
    if (connection == null || !_isChatOpen || _isSending) return;
    if (normalized.isEmpty || normalized.length > inaiMessageLimit) {
      _errorMessage =
          'Enter a message between 1 and $inaiMessageLimit characters.';
      _notify();
      return;
    }
    _isSending = true;
    _errorMessage = null;
    _notify();
    try {
      await repository.sendMessage(connection, normalized);
      _messages = List.of(connection.localMessages);
    } catch (error) {
      _errorMessage = 'Could not send this message: $error';
    } finally {
      _isSending = false;
      _notify();
    }
  }

  Future<void> removePendingConnection(PeerChatConnection connection) async {
    if (connection.peerHandshakeReceived || _isConnecting) return;
    _isConnecting = true;
    _errorMessage = null;
    _notify();
    try {
      if (_connection?.chatId == connection.chatId) {
        await _messageSubscription?.cancel();
        _messageSubscription = null;
      }
      await repository.removePendingConnection(connection);
      _connections.removeWhere((item) => item.chatId == connection.chatId);
      if (_connection?.chatId == connection.chatId) {
        _connection = null;
        _messages = const [];
        _isChatOpen = false;
        _response = null;
      }
    } catch (error) {
      _errorMessage = 'Could not reset this pending attempt: $error';
    } finally {
      _isConnecting = false;
      _notify();
    }
  }

  void _notify() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _messageSubscription?.cancel();
    repository.dispose();
    super.dispose();
  }
}

Map<String, dynamic> _decodeQrPayload(String payload, String expectedType) {
  if (payload.length > 8192) {
    throw const FormatException('This QR payload is too large.');
  }
  final decoded = jsonDecode(payload);
  if (decoded is! Map<String, dynamic> ||
      decoded['app'] != 'inai' ||
      decoded['type'] != expectedType ||
      decoded['version'] != 2) {
    throw FormatException('This is not a supported INAI $expectedType QR.');
  }
  return decoded;
}

Object parsePeerQrPayload(String payload, {DateTime? now}) {
  if (payload.length > 8192) {
    throw const FormatException('This QR payload is too large.');
  }
  final decoded = jsonDecode(payload);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('This is not a supported INAI QR.');
  }
  return switch (decoded['type']) {
    'peer-invite' => PeerInvite.fromQrPayload(payload, now: now),
    'peer-response' => PeerResponse.fromQrPayload(payload, now: now),
    _ => throw const FormatException('This is not a supported INAI QR.'),
  };
}

final _projectIdPattern = RegExp(r'^[a-z][a-z0-9-]{4,28}[a-z0-9]$');
final _databaseIdPattern = RegExp(r'^\(default\)$|^[a-zA-Z0-9_-]{1,63}$');
final _userIdPattern = RegExp(r'^[A-Za-z0-9_-]{40,50}$');
final _invitationIdPattern = RegExp(r'^[a-f0-9]{32}$');
final _invitationSecretPattern = RegExp(r'^[a-f0-9]{64}$');
