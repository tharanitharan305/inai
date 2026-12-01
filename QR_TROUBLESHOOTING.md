# Troubleshooting INAI QR messaging

## What project setup does

When the owner prepares a project, INAI uses Firebridge and the owner's
Google OAuth/IAM authorization to:

1. Find or register an INAI Firebase Web app and retrieve its public app
   configuration.
2. Attach Firebase and prepare the default Firestore database if needed.
3. Install rules that allow public reads only for encrypted message documents.
4. Create a local identity and show a time-limited invitation QR.

Firebase Authentication is not initialized or enabled for this chat flow.
Google sign-in is still required to manage the owner's own Cloud project and
write to their own Firestore.

## Common failures

### Google Cloud project permission denied

The Google account must have the Firebase/Cloud permissions needed to inspect
the project, register a Firebase Web app, prepare Firestore, deploy Firestore
rules, and write its own Firestore documents. INAI does not use a service
account or an INAI backend. Do not share OAuth access tokens or put them in
`.env`.

If setup reports `FB_API_ERROR_401` or "invalid authentication credentials",
the saved Google access token was rejected. Choose **Sign out and reconnect**,
then complete Google sign-in again to obtain a fresh token. This does not
delete the Firebase project or its data.

### Firebase/Firestore API is unavailable

Confirm Firebase is attached to the selected Google Cloud project and Firestore
has completed provisioning. Project setup errors are surfaced in the app;
retry only after resolving the reported API, permission, quota, or billing
issue.

### Firestore rules conflict

INAI can deploy its rules when no rules release exists, when the database uses
the default deny-all rules, or when the active source exactly matches the
known previous INAI rules. Unknown custom rules are never replaced. Keep those
rules unchanged and either review/merge the INAI rules yourself or use a
Firestore database dedicated to INAI.

### Peer cannot read the encrypted message stream

The receiving app reads with a Firebase client SDK without Firebase
Authentication. Check that the peer project uses the INAI rules and that the
QR's Firebase app ID, API key, project ID, and database ID match that project.
If the API key has restrictions, allow the Firebase/Firestore client use from
the required app origins/platforms. Do not add a public write rule as a
workaround.

An unauthenticated Firestore read is subject to Security Rules. In contrast,
the sender's Firebridge OAuth/IAM write is evaluated through Google Cloud IAM,
not the Firestore rules. Only use that OAuth token against the signed-in user's
own project. See the Firebase documentation on
[Firestore Security Rules](https://firebase.google.com/docs/firestore/security/rules-conditions#authentication)
and Google Cloud's [Firestore IAM](https://cloud.google.com/firestore/docs/security/iam).

### QR invitation or response is rejected

Invitations expire after 30 minutes. Ask the inviter to show a new QR. The
response must contain the same invitation ID and secret, and the sender's
pre-key signature must validate. Scan the matching response QR on the device
that created the invitation.

### Connection remains pending after both QR codes were exchanged

The inviter should scan the matching response QR, not another invitation QR.
If the connection still stays pending, open its status and choose **Retry sync**
once. If it continues to fail, choose **Reset pending attempt** on both
devices. This clears only that pending conversation's local handshake session
and message history; it does not delete Firestore data or other conversations.
Then the inviter creates a new invite QR, the other person scans it and shows
a new response QR, and the inviter scans that response.

If the sync error contains
`FirebaseCoreHostApi.initializeCore`, the browser build did not register or
initialize Firebase Core correctly. Stop the running Flutter process, run
`flutter clean` and `flutter pub get` from the INAI project, then start the app
again. Rebuild the other browser instance too if it is running an older app
build. The Firebase web plugins must be included in the generated web plugin
registrant. Reopen the existing connection and choose **Retry sync** first;
the handshake documents may already be in Firestore. Do not clear browser
storage or remove the app's secure storage.

### Message is not decrypted

Make sure both users have completed the mutual QR exchange and are using
compatible INAI protocol versions. Do not clear the app's secure storage: it
contains the identity seed, pre-keys, and ratchet state needed to decrypt
existing conversations. The current proof of concept does not provide key
backup or multi-device synchronization.

## Security notes

Anyone who obtains an invitation/project configuration can read public
ciphertext and metadata from the message collection. The message body is
encrypted locally, but sender/recipient public-key fingerprints, conversation
ID, timestamp, and ciphertext size are visible. Public read can incur Firestore
costs; there is no server-side rate limiter or abuse service.

The selected `double_ratchet` package is a Signal-specification implementation
but is not independently audited and has a package-specific wire format. Do
not use this proof of concept for sensitive or production communications.
Compare identity fingerprints out of band when you need to verify a person's
identity.

When reporting a problem, share the error and failing endpoint if needed, but
remove Google ID tokens, access tokens, private keys, and other credentials
from screenshots or logs.
