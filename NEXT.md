# INAI mutual-QR BYOC messaging

## Current implementation

INAI now uses each participant's existing Firebase project and Firestore
database:

- The owner signs into Google through Firebridge and uses their OAuth/IAM
  authorization to prepare Firebase/Firestore and write only to their own
  project.
- Firebase Authentication is not used for chat or for public reads.
- Peers exchange invitation and response QR codes. The QR payloads contain
  public Firebase configuration, public identity keys, and a short-lived
  signed pre-key bundle; they do not contain private keys or OAuth credentials.
- Chat uses the `double_ratchet` Dart package's Signal X3DH and Double Ratchet
  implementation. Private identity seeds, one-time pre-keys, ratchet session
  records, and local history are stored with `flutter_secure_storage`.
- Firestore rules allow unauthenticated reads only under
  `public_chats/{chatId}/messages/{messageId}`. Public client writes and all
  other reads/writes are denied. Firebridge writes messages to the signed-in
  user's own project through IAM.
- Known previous INAI rules may be upgraded only on an exact normalized source
  match. Unknown custom rules are never overwritten.

The protocol protects message bodies, not metadata. Public readers can see
conversation IDs, sender/recipient public-key fingerprints, send times, and
ciphertext sizes. Public-read cost/abuse controls and project-owner data
deletion are not solved by end-to-end encryption.

## Validation status

Automated tests cover:

- mutual QR encoding and expiration checks;
- X3DH/Double Ratchet encrypted exchange, tamper rejection, and session
  persistence across restart;
- project setup without Firebase Authentication calls;
- public-read-only rule source and exact legacy-rule migration safeguards.

These are local tests, not live Firebase verification. The following still
requires two authorized real projects and two active app sessions:

1. A writes ciphertext only to A's Firestore.
2. B reads A's collection without Firebase Authentication and decrypts
   locally.
3. B writes ciphertext only to B's Firestore.
4. A reads B's collection and decrypts locally.
5. An unrelated client can read only ciphertext and cannot create, update, or
   delete documents or access private collections.
6. Firebase app configuration and unauthenticated Firestore streams work on
   the intended Android, iOS, and web targets.

No live two-project test has been performed. Do not treat the mock-based
repository tests as proof of Firestore rules enforcement, cross-project
authorization, or successful end-to-end messaging.

## Cryptographic limitations

`double_ratchet` 0.2.1 is MIT licensed and implements published X3DH and Double
Ratchet specifications, but its publisher is unverified and the package has
not had an independent audit. It has a package-specific wire format and is
not interoperable with Signal. It uses Ed25519 identities mapped to X25519,
AES-256-CBC with HMAC-SHA256, and HKDF-SHA256; it does not include PQXDH, header
encryption, or Sesame multi-device sessions. This should not be treated as
production-ready cryptography without independent review and live testing.

Web key storage cannot offer the same hardware-backed assurances as native OS
keystores. A lost device/local storage can make messages undecryptable. A QR
exchange pins a public key but cannot independently prove a username's
real-world identity; compare fingerprints out of band when needed.

## Historical Firebase Authentication investigation

Earlier work implemented Firebridge's `identityPlatform:initializeAuth` and
Anonymous Auth setup. Google's API documentation says first-time Auth
initialization is available only to billing-enabled projects. A user-shared
live Spark response was `BILLING_NOT_ENABLED`. This is why the current chat
architecture removes Firebase Auth rather than relying on that initializer.
The Firebridge Auth APIs remain available for other future features but are
not called by chat or project preparation.

The historical investigation and troubleshooting notes are retained in
[QR_TROUBLESHOOTING.md](./QR_TROUBLESHOOTING.md) only where still relevant to
project setup; current usage and security notes are in
[README.md](./README.md).
