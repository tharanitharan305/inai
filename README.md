# INAI Flutter BYOC messaging proof of concept

INAI is a bring-your-own-cloud chat proof of concept. Each person owns a
Firebase project and Firestore database. A writes encrypted messages to A's
project and reads B's public ciphertext; B does the reverse. There is no
INAI-owned backend or central chat database, and Firebase Authentication is
not used for chat.

## What is implemented

- Google OAuth through Firebridge to provision and manage the signed-in
  person's own Firebase project.
- Firebase Web app configuration and Firestore setup through Firebridge.
- Rules for public reads of `public_chats/{conversationId}/messages/{messageId}`
  only. Public client create/update/delete is denied; all other documents
  remain denied.
- Mutual QR exchange containing public project configuration, a short-lived
  invitation, identity public key, and signed pre-key bundle. QR payloads do
  not contain private keys, OAuth tokens, or service-account credentials.
- Local X3DH and Double Ratchet sessions, encrypted private key/session state,
  local decryption, and message history.
- Firebridge OAuth/IAM writes to the signed-in user's own Firestore project.
  The peer reads through an unauthenticated Firestore client stream evaluated
  by that project's Security Rules.

Each message is one Firestore document. Its visible metadata is
`messageId`, `conversationId`, sender/recipient public-key fingerprints,
sequence number, protocol version, and send time. `ciphertext` contains the
Signal-derived protocol message (including its authenticated-encryption
material). Plaintext, email addresses, and usernames are not written to
Firestore.

## Security and protocol limitations

The app uses [`double_ratchet`](https://pub.dev/packages/double_ratchet) 0.2.1,
which implements the published Signal X3DH and Double Ratchet specifications.
It uses Ed25519 identity signatures, X25519 key agreement, HKDF-SHA256, and
AES-256-CBC with HMAC-SHA256 authentication. Its wire format is package-
specific and is not compatible with Signal clients. The package publisher is
unverified and the implementation has **not had an independent security
audit**. It also does not implement PQXDH, header encryption, or multi-device
session management. Treat this as a proof of concept, not production-grade
cryptography.

Private keys and ratchet records are stored through `flutter_secure_storage`.
Mobile OS keystores provide stronger protection than browser storage; the web
build does not provide equivalent hardware-backed key isolation. Losing the
device or its local secure storage can make existing conversations
undecryptable.

Public-read rules intentionally expose ciphertext, message sizes, timing,
conversation IDs, and key fingerprints to anyone who obtains the QR/project
configuration. Public reads can incur Firestore costs; rules do not provide
rate limiting or abuse protection. The project owner can still modify or
delete data in their own project. A QR scan pins the presented public key but
does not prove that the displayed username belongs to a real-world person;
compare identity fingerprints out of band when that distinction matters.

The application has unit tests for QR validation, encrypted peer exchange,
secure session persistence, and rule contents. These tests are not evidence
that Firestore rules, unauthenticated cross-project reads, IAM writes, or
end-to-end behavior have been verified against two live projects. A live
two-project test is still required before relying on this design.

## Firestore access model

The deployed rules allow unauthenticated `get` and `list` only under
`public_chats/{chatId}/messages/{messageId}`. They explicitly deny public
create, update, and delete operations and deny access to all other documents.
Unknown existing rules are never replaced. Deployment may update the default
deny-all rules or an exact known legacy INAI ruleset; otherwise setup stops
and asks the owner to review or merge rules manually.

INAI's Firebridge writer uses the owner's Google OAuth/IAM authorization.
Google documents that IAM-authenticated Firestore REST/server requests are
not evaluated by Firestore Security Rules, so this credential is used only
for writes into the signed-in user's own project. Peer reads use a Firebase
client SDK without Firebase Auth and are evaluated by Security Rules. See
[Firestore Security Rules and authentication](https://firebase.google.com/docs/firestore/security/rules-conditions#authentication)
and [Firestore IAM](https://cloud.google.com/firestore/docs/security/iam).

## Configure and run

Create a Google OAuth 2.0 Web client and add the origin where the app runs to
its authorized JavaScript origins. The client authorizes Firebridge to manage
the user's own project; it is not a Firebase chat identity. For local web
testing, add `http://localhost:3000`.

```powershell
Copy-Item .env.example .env
# Replace the placeholder in .env, then provide the client ID at runtime:
flutter pub get
flutter run -d chrome --dart-define=INAI_WEB_CLIENT_ID=your-client-id.apps.googleusercontent.com
```

Flutter does not automatically load `.env`; `--dart-define` is the mechanism
this app uses. OAuth client IDs and Firebase API keys are public configuration,
not secrets. Never put private keys, service-account credentials, OAuth client
secrets, or refresh tokens in `.env` or Flutter code.

For Android, configure an Android OAuth client for the app's package name and
signing certificate SHA-1 in Google Cloud Console. Firebridge's setup guide
covers the required Google Cloud authorization:

https://github.com/tharanitharan305/firebridge/blob/main/USAGE.md

## Try mutual QR chat

Use two Google accounts and two different Firebase projects:

1. Sign in to INAI on both devices. Google sign-in authorizes each person to
   manage their own cloud project.
2. On each device, open **Overview → Set up this project** the first time.
   INAI attaches Firebase if needed, prepares Firestore, and installs the
   guarded rules. On later sign-ins, INAI checks the existing project's
   Firebase and Firestore readiness and reuses it; repeat setup only if it was
   not completed or the project is not ready. A project with unknown custom
   rules is left unchanged.
3. On A, open **Messages → My QR** and show the invitation.
4. On B, choose **Add person → Scan QR** (or **Paste invite**) to load A's
   invitation. Review the public project and identity fingerprint, then show
   B's response QR.
5. On A, choose **Add person → Scan QR** or **Paste invite** to confirm B's
   matching response. A sends an encrypted handshake message to A's Firestore.
6. B receives and decrypts that handshake from A's public-read message
   collection. Both users can then chat; each outgoing message is written to
   the sender's own Firestore.

Web-camera scanning requires a secure browser origin; `localhost` is supported.
On iOS and Android, the app requests camera access to scan QR codes.

## Checks

```powershell
flutter analyze
flutter test
flutter build web --dart-define=INAI_WEB_CLIENT_ID=your-client-id.apps.googleusercontent.com
```

Provisioning projects and using Firestore may be subject to Google Cloud
quotas, project permissions, and billing requirements.
