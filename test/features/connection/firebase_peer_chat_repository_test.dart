import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inai/features/connection/inai_chat_rules.dart';
import 'package:inai/features/connection/peer_chat.dart';
import 'package:inai/features/connection/peer_chat_crypto.dart';

void main() {
  test('prepares an invite without Firebase Authentication', () async {
    final requests = <http.BaseRequest>[];
    final storeByProject = <String, _MemoryStore>{};
    String? deployedProjectId;
    String? deployedRules;
    List<String>? replaceableRules;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.host == 'firebase.googleapis.com' &&
          request.method == 'GET' &&
          request.url.path.endsWith('/webApps')) {
        return http.Response(
          jsonEncode({
            'apps': [
              {'appId': '1:123:web:inai', 'displayName': 'INAI Web'},
            ],
          }),
          200,
        );
      }
      if (request.url.host == 'firebase.googleapis.com' &&
          request.method == 'GET' &&
          request.url.path.endsWith('/config')) {
        return http.Response(
          '{"apiKey":"AIzaSyPublicFirebaseKey123","messagingSenderId":"123"}',
          200,
        );
      }
      throw StateError(
        'Unexpected HTTP request: ${request.method} ${request.url}',
      );
    });
    final repository = FirebasePeerChatRepository(
      client: client,
      getCloudAccessToken: () async => 'cloud-access-token',
      firestoreRulesDeployer:
          (projectId, {required source, required replaceableSources}) async {
            deployedProjectId = projectId;
            deployedRules = source;
            replaceableRules = replaceableSources;
          },
      cryptoFactory: (projectId) => PeerChatCrypto(
        storeByProject.putIfAbsent(projectId, _MemoryStore.new),
        'test.$projectId',
      ),
    );

    final owner = await repository.prepareOwner(
      projectId: 'owner-inai-base',
      displayName: 'Owner',
    );
    final payload = owner.invite.toQrPayload();
    final decoded = PeerInvite.fromQrPayload(payload);

    expect(decoded.endpoint.userId, owner.crypto.userId);
    expect(decoded.endpoint.projectId, 'owner-inai-base');
    expect(decoded.endpoint.username, 'Owner');
    expect(decoded.endpoint.preKeyBundle, isNotEmpty);
    expect(payload, isNot(contains('identity-seed')));
    expect(deployedProjectId, 'owner-inai-base');
    expect(deployedRules, inaiChatFirestoreRules);
    expect(replaceableRules, [inaiLegacyChatFirestoreRules]);
    expect(requests, hasLength(2));
    expect(
      requests.any(
        (request) => request.url.host == 'identitytoolkit.googleapis.com',
      ),
      isFalse,
    );
    expect(
      requests.any((request) => request.url.host == 'firestore.googleapis.com'),
      isFalse,
    );

    repository.dispose();
  });

  test('creates a mutual response QR tied to the scanned invitation', () async {
    final storeByProject = <String, _MemoryStore>{};
    final repository = FirebasePeerChatRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/webApps')) {
          return http.Response(
            '{"apps":[{"appId":"1:123:web:inai","displayName":"INAI Web"}]}',
            200,
          );
        }
        if (request.url.path.endsWith('/config')) {
          return http.Response(
            '{"apiKey":"AIzaSyPublicFirebaseKey123","messagingSenderId":"123"}',
            200,
          );
        }
        throw StateError('Unexpected HTTP request ${request.url}');
      }),
      getCloudAccessToken: () async => 'cloud-access-token',
      firestoreRulesDeployer:
          (_, {required source, required replaceableSources}) async {},
      cryptoFactory: (projectId) => PeerChatCrypto(
        storeByProject.putIfAbsent(projectId, _MemoryStore.new),
        'test.$projectId',
      ),
    );

    final ownerA = await repository.prepareOwner(
      projectId: 'alice-inai-base',
      displayName: 'Alice',
    );
    final ownerB = await repository.prepareOwner(
      projectId: 'bobby-inai-base',
      displayName: 'Bobby',
    );
    final scannedInvite = PeerInvite.fromQrPayload(
      ownerA.invite.toQrPayload(),
    );

    final attempt = await repository.respondToInvite(
      owner: ownerB,
      invite: scannedInvite,
    );
    final parsedResponse = PeerResponse.fromQrPayload(
      attempt.response.toQrPayload(),
    );

    expect(parsedResponse.invitationId, scannedInvite.invitationId);
    expect(parsedResponse.invitationSecret, scannedInvite.invitationSecret);
    expect(parsedResponse.endpoint.userId, ownerB.crypto.userId);
    expect(attempt.connection.chatId, scannedInvite.invitationId);
    expect(attempt.connection.isEstablished, isFalse);
    expect(ownerB.connections, hasLength(1));

    repository.dispose();
  });

  test('rules expose only encrypted message reads and deny public writes', () {
    expect(
      inaiChatFirestoreRules,
      contains('match /public_chats/{chatId}/messages/{messageId}'),
    );
    expect(inaiChatFirestoreRules, contains('allow get, list: if true;'));
    expect(
      inaiChatFirestoreRules,
      contains('allow create, update, delete: if false;'),
    );
    expect(
      inaiChatFirestoreRules,
      contains('match /{document=**} {\n      allow read, write: if false;'),
    );
  });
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
