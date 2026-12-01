import 'dart:convert';
import 'dart:typed_data';

import 'package:double_ratchet/double_ratchet.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const inaiPeerChatProtocol = 'inai-peer-chat-v1';
const _signedPreKeyRotation = Duration(days: 7);
const _preKeyRetention = Duration(days: 30);

abstract interface class PeerKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecurePeerKeyValueStore implements PeerKeyValueStore {
  FlutterSecurePeerKeyValueStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class PeerChatCrypto {
  PeerChatCrypto(this._storage, this._namespace);

  final PeerKeyValueStore _storage;
  final String _namespace;

  late IdentityKeyPair _identity;
  late _SecureIdentityStore _identities;
  late _SecurePreKeyStore _preKeys;
  late _SecureSessionStore _sessions;
  late SessionCipher _cipher;
  bool _initialized = false;

  String get userId {
    _requireInitialized();
    return base64Url.encode(_identity.publicKey.ed25519).replaceAll('=', '');
  }

  Future<void> initialize() async {
    if (_initialized) return;
    final seedKey = '$_namespace.identity-seed';
    final storedSeed = await _storage.read(seedKey);
    if (storedSeed == null) {
      _identity = await IdentityKeyPair.generate();
      await _storage.write(seedKey, base64Url.encode(_identity.seed));
    } else {
      _identity = await IdentityKeyPair.fromSeed(base64Url.decode(storedSeed));
    }

    _identities = _SecureIdentityStore(_storage, _namespace, _identity);
    _preKeys = _SecurePreKeyStore(_storage, _namespace);
    await _preKeys.restore();
    _sessions = _SecureSessionStore(_storage, _namespace);
    _cipher = SessionCipher(
      identities: _identities,
      preKeys: _preKeys,
      sessions: _sessions,
      application: inaiPeerChatProtocol,
      limits: const RatchetLimits(maxSkip: 100, maxSkippedKeys: 200),
    );
    _initialized = true;
  }

  Future<String> createPreKeyBundle({DateTime? now}) async {
    _requireInitialized();
    final currentTime = (now ?? DateTime.now()).toUtc();
    await _preKeys.removeExpired(currentTime);

    final currentSigned = _preKeys.memory.signed.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    var signed = currentSigned.isEmpty ? null : currentSigned.first;
    if (signed == null ||
        currentTime.difference(signed.createdAt.toUtc()) >
            _signedPreKeyRotation) {
      signed = await SignedPreKey.generate(
        _identity,
        _preKeys.nextId,
        application: inaiPeerChatProtocol,
        now: currentTime,
      );
      _preKeys.addSigned(signed);
    }

    final oneTime = await OneTimePreKey.generate(_preKeys.nextId);
    _preKeys.addOneTime([oneTime], createdAt: currentTime);
    await _preKeys.persist();

    return base64Url.encode(
      PreKeyBundle.of(_identity.publicKey, signed, oneTime).encode(),
    );
  }

  Future<void> startSession(String address, String encodedBundle) async {
    _requireInitialized();
    final bundle = PreKeyBundle.decode(base64Url.decode(encodedBundle));
    if (!await bundle.verify(inaiPeerChatProtocol)) {
      throw const FormatException('The peer pre-key signature is invalid.');
    }
    final bundleUserId = base64Url
        .encode(bundle.identityKey.ed25519)
        .replaceAll('=', '');
    if (!address.startsWith('$bundleUserId:')) {
      throw const FormatException(
        'The peer identity does not match this invitation.',
      );
    }
    await _cipher.processBundle(address, bundle);
  }

  Future<Uint8List> encrypt(String address, List<int> plaintext) {
    _requireInitialized();
    return _cipher.encrypt(address, plaintext);
  }

  Future<Uint8List> decrypt(
    String address,
    List<int> ciphertext, {
    Future<void> Function(Uint8List plaintext)? onPlaintext,
  }) {
    _requireInitialized();
    return _cipher.decrypt(address, ciphertext, onPlaintext: onPlaintext);
  }

  Future<String?> readLocal(String key) {
    _requireInitialized();
    return _storage.read('$_namespace.local.$key');
  }

  Future<void> writeLocal(String key, String value) {
    _requireInitialized();
    return _storage.write('$_namespace.local.$key', value);
  }

  Future<void> resetConversation(String chatId, String address) async {
    _requireInitialized();
    await _sessions.deleteSession(address);
    for (final key in [
      'history.$chatId',
      'sentSequence.$chatId',
      'receivedSequence.$chatId',
    ]) {
      await _storage.delete('$_namespace.local.$key');
    }
  }

  void _requireInitialized() {
    if (!_initialized) {
      throw StateError('Peer chat cryptography has not been initialized.');
    }
  }
}

class _SecureIdentityStore implements IdentityStore {
  _SecureIdentityStore(this._storage, this._namespace, this._identity);

  final PeerKeyValueStore _storage;
  final String _namespace;
  final IdentityKeyPair _identity;

  String _addressKey(String address) =>
      '$_namespace.trusted.${base64Url.encode(utf8.encode(address))}';

  @override
  Future<IdentityKeyPair> identityKeyPair() async => _identity;

  @override
  Future<bool> isTrusted(String address, IdentityKey key) async {
    final expectedUserId = address.split(':').first;
    final keyUserId = base64Url.encode(key.ed25519).replaceAll('=', '');
    if (expectedUserId != keyUserId) return false;
    final trusted = await _storage.read(_addressKey(address));
    return trusted == null || trusted == keyUserId;
  }

  @override
  Future<void> saveIdentity(String address, IdentityKey key) => _storage.write(
    _addressKey(address),
    base64Url.encode(key.ed25519).replaceAll('=', ''),
  );
}

class _SecurePreKeyStore implements PreKeyStore {
  _SecurePreKeyStore(this._storage, this._namespace);

  final PeerKeyValueStore _storage;
  final String _namespace;
  final MemoryPreKeyStore memory = MemoryPreKeyStore();
  final Map<int, DateTime> _oneTimeCreatedAt = {};

  String get _storageKey => '$_namespace.prekeys';

  int get nextId {
    final ids = <int>[...memory.signed.keys, ...memory.oneTime.keys];
    return ids.isEmpty ? 1 : ids.reduce((a, b) => a > b ? a : b) + 1;
  }

  Future<void> restore() async {
    final encoded = await _storage.read(_storageKey);
    if (encoded == null) return;
    final state = jsonDecode(encoded);
    if (state is! Map<String, dynamic>) {
      throw const FormatException('Stored peer pre-key state is invalid.');
    }
    final signed = state['signed'];
    if (signed is Map<String, dynamic>) {
      for (final value in signed.values) {
        if (value is! String) {
          throw const FormatException('Stored signed pre-key is invalid.');
        }
        final key = await SignedPreKey.decode(base64Url.decode(value));
        memory.addSigned(key);
      }
    }
    final oneTime = state['oneTime'];
    if (oneTime is Map<String, dynamic>) {
      for (final entry in oneTime.entries) {
        if (entry.value is! String) {
          throw const FormatException('Stored one-time pre-key is invalid.');
        }
        final key = await OneTimePreKey.decode(
          base64Url.decode(entry.value as String),
        );
        memory.addOneTime([key]);
        final createdAt =
            (state['oneTimeCreatedAt'] as Map<String, dynamic>?)?[entry.key];
        if (createdAt is int) {
          _oneTimeCreatedAt[key.id] = DateTime.fromMillisecondsSinceEpoch(
            createdAt,
            isUtc: true,
          );
        }
      }
    }
    final usedBaseKeys = state['usedBaseKeys'];
    if (usedBaseKeys is Map<String, dynamic>) {
      for (final entry in usedBaseKeys.entries) {
        final id = int.tryParse(entry.key);
        final encodedKeys = entry.value;
        if (id == null || encodedKeys is! List<dynamic>) continue;
        memory.usedBaseKeys[id] = encodedKeys
            .whereType<String>()
            .map((key) => DhPublicKey.decode(base64Url.decode(key)))
            .toSet();
      }
    }
  }

  void addSigned(SignedPreKey key) => memory.addSigned(key);

  void addOneTime(Iterable<OneTimePreKey> keys, {required DateTime createdAt}) {
    memory.addOneTime(keys);
    for (final key in keys) {
      _oneTimeCreatedAt[key.id] = createdAt;
    }
  }

  Future<void> removeExpired(DateTime now) async {
    final retainAfter = now.subtract(_preKeyRetention);
    final latestSigned = memory.signed.values
        .map((key) => key.createdAt)
        .fold<DateTime?>(null, (latest, at) {
          if (latest == null || at.isAfter(latest)) return at;
          return latest;
        });
    final expiredSignedIds = memory.signed.entries
        .where(
          (entry) =>
              entry.value.createdAt.isBefore(retainAfter) &&
              entry.value.createdAt != latestSigned,
        )
        .map((entry) => entry.key)
        .toList();
    for (final id in expiredSignedIds) {
      memory.signed.remove(id);
      memory.usedBaseKeys.remove(id);
    }
    final expiredOneTimeIds = _oneTimeCreatedAt.entries
        .where((entry) => entry.value.isBefore(retainAfter))
        .map((entry) => entry.key)
        .toList();
    for (final id in expiredOneTimeIds) {
      memory.oneTime.remove(id);
      _oneTimeCreatedAt.remove(id);
    }
    if (expiredOneTimeIds.isNotEmpty || expiredSignedIds.isNotEmpty) {
      await persist();
    }
  }

  Future<void> persist() async {
    await _storage.write(
      _storageKey,
      jsonEncode({
        'signed': {
          for (final entry in memory.signed.entries)
            '${entry.key}': base64Url.encode(entry.value.encode()),
        },
        'oneTime': {
          for (final entry in memory.oneTime.entries)
            '${entry.key}': base64Url.encode(entry.value.encode()),
        },
        'oneTimeCreatedAt': {
          for (final entry in _oneTimeCreatedAt.entries)
            '${entry.key}': entry.value.millisecondsSinceEpoch,
        },
        'usedBaseKeys': {
          for (final entry in memory.usedBaseKeys.entries)
            '${entry.key}': [
              for (final key in entry.value) base64Url.encode(key.encode()),
            ],
        },
      }),
    );
  }

  @override
  Future<bool> isBaseKeyUsed(int signedPreKeyId, DhPublicKey baseKey) =>
      memory.isBaseKeyUsed(signedPreKeyId, baseKey);

  @override
  Future<SignedPreKey?> loadSignedPreKey(int id) => memory.loadSignedPreKey(id);

  @override
  Future<OneTimePreKey?> loadOneTimePreKey(int id) =>
      memory.loadOneTimePreKey(id);

  @override
  Future<void> markBaseKeyUsed(int signedPreKeyId, DhPublicKey baseKey) async {
    await memory.markBaseKeyUsed(signedPreKeyId, baseKey);
    await persist();
  }

  @override
  Future<void> removeOneTimePreKey(int id) async {
    await memory.removeOneTimePreKey(id);
    _oneTimeCreatedAt.remove(id);
    await persist();
  }
}

class _SecureSessionStore implements SessionStore {
  _SecureSessionStore(this._storage, this._namespace);

  final PeerKeyValueStore _storage;
  final String _namespace;

  String _key(String address) =>
      '$_namespace.session.${base64Url.encode(utf8.encode(address))}';

  @override
  Future<void> deleteSession(String address) => _storage.delete(_key(address));

  @override
  Future<Uint8List?> loadSession(String address) async {
    final record = await _storage.read(_key(address));
    return record == null ? null : Uint8List.fromList(base64Url.decode(record));
  }

  @override
  Future<void> storeSession(String address, Uint8List record) =>
      _storage.write(_key(address), base64Url.encode(record));
}
