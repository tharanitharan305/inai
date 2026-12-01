const inaiChatFirestoreRules = r'''
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /public_chats/{chatId}/messages/{messageId} {
      allow get, list: if true;
      allow create, update, delete: if false;
    }

    match /{document=**} {
      allow read, write: if false;
    }
  }
}
''';

const inaiLegacyChatFirestoreRules = r'''
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    function signedIn() {
      return request.auth != null;
    }

    function ownerProfilePath() {
      return /databases/$(database)/documents/_inai_profiles/owner;
    }

    function isOwner() {
      return signedIn()
        && exists(ownerProfilePath())
        && get(ownerProfilePath()).data.uid == request.auth.uid;
    }

    function acceptedPeer(peerUid) {
      return signedIn()
        && request.auth.uid == peerUid
        && get(
          /databases/$(database)/documents/_inai_connection_requests/$(peerUid)
        ).data.status == 'accepted';
    }

    function activeInvite(inviteNonce) {
      return signedIn()
        && inviteNonce == get(ownerProfilePath()).data.inviteNonce
        && request.time < get(ownerProfilePath()).data.inviteExpiresAt;
    }

    match /_inai_profiles/owner {
      allow get: if signedIn();
      allow list, create, delete: if false;
      allow update: if isOwner()
        && request.resource.data.uid == resource.data.uid
        && request.resource.data.projectId == resource.data.projectId
        && request.resource.data.inviteNonce is string
        && request.resource.data.inviteExpiresAt is timestamp
        && request.resource.data.updatedAt is timestamp
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'inviteNonce',
          'inviteExpiresAt',
          'updatedAt'
        ]);
    }

    match /_inai_connection_requests/{peerUid} {
      allow get: if isOwner() || (signedIn() && request.auth.uid == peerUid);
      allow list: if isOwner();
      allow create: if signedIn()
        && request.auth.uid == peerUid
        && request.resource.data.peerUid == peerUid
        && request.resource.data.peerEmail is string
        && request.resource.data.peerEmail.size() <= 254
        && request.resource.data.peerName is string
        && request.resource.data.peerName.size() > 0
        && request.resource.data.peerName.size() <= 120
        && request.resource.data.status == 'pending'
        && activeInvite(request.resource.data.inviteNonce)
        && request.resource.data.createdAt is timestamp
        && request.resource.data.updatedAt is timestamp
        && request.resource.data.keys().hasOnly([
          'peerUid',
          'peerEmail',
          'peerName',
          'inviteNonce',
          'status',
          'createdAt',
          'updatedAt'
        ]);
      allow update: if (
        isOwner()
        && resource.data.status == 'pending'
        && request.resource.data.peerUid == resource.data.peerUid
        && request.resource.data.inviteNonce == resource.data.inviteNonce
        && request.resource.data.status in ['accepted', 'declined']
        && request.resource.data.updatedAt is timestamp
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status',
          'updatedAt'
        ])
      ) || (
        signedIn()
        && request.auth.uid == peerUid
        && resource.data.status == 'declined'
        && request.resource.data.status == 'pending'
        && request.resource.data.peerUid == resource.data.peerUid
        && request.resource.data.peerEmail == resource.data.peerEmail
        && request.resource.data.peerName == resource.data.peerName
        && activeInvite(request.resource.data.inviteNonce)
        && request.resource.data.createdAt == resource.data.createdAt
        && request.resource.data.updatedAt is timestamp
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'inviteNonce',
          'status',
          'updatedAt'
        ])
      );
      allow delete: if false;
    }

    match /_inai_chats/{peerUid}/messages/{messageId} {
      function canChat() {
        return isOwner() || acceptedPeer(peerUid);
      }

      allow get, list: if canChat();
      allow create: if canChat()
        && request.resource.data.senderUid == request.auth.uid
        && request.resource.data.senderEmail is string
        && request.resource.data.senderEmail.size() <= 254
        && request.resource.data.text is string
        && request.resource.data.text.size() > 0
        && request.resource.data.text.size() <= 2000
        && request.resource.data.createdAt is timestamp
        && request.resource.data.keys().hasOnly([
          'senderUid',
          'senderEmail',
          'text',
          'createdAt'
        ]);
      allow update, delete: if false;
    }

    match /{document=**} {
      allow read, write: if false;
    }
  }
}
''';
