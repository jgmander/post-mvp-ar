import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';

class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  static const int maxGuestFreePosts = 3;
  static const String _recentGuestPostsKey = 'recent_anon_post_ids';
  static const String _guestCountKey = 'guest_posts_dropped_count';

  final FirebaseAuth _auth = FirebaseAuth.instance;

  User? get currentUser => _auth.currentUser;

  Stream<User?> get authStateChanges => _auth.authStateChanges();

  int _guestPostsDropped = 0;
  int get guestPostsDropped => _guestPostsDropped;
  int get remainingGuestPosts => max(0, maxGuestFreePosts - _guestPostsDropped);
  bool get hasReachedGuestLimit => _guestPostsDropped >= maxGuestFreePosts;

  // Backwards-compatible accessor: only true once the 3-post guest trial is reached.
  bool get hasDroppedFreePost => hasReachedGuestLimit;
  set hasDroppedFreePost(bool value) {
    if (value) {
      _guestPostsDropped += 1;
    } else {
      _guestPostsDropped = 0;
    }
  }

  // Collision Resolution Cache
  OAuthCredential? _pendingGoogleCredential;
  String? lastCollisionEmail;
  String? lastCollidedProvider;
  bool _isGoogleSignInInitialized = false;

  static String resolveFriendlyDisplayName({
    User? user,
    Map<String, dynamic>? userDoc,
  }) {
    final docName = (userDoc?['displayName'] as String?)?.trim() ?? '';
    if (docName.isNotEmpty && !docName.contains('privaterelay.appleid.com')) {
      return docName;
    }
    final authName = user?.displayName?.trim() ?? '';
    if (authName.isNotEmpty && !authName.contains('privaterelay.appleid.com')) {
      return authName;
    }
    final email = (userDoc?['email'] as String?)?.trim() ?? user?.email?.trim() ?? '';
    if (email.isNotEmpty && !email.endsWith('privaterelay.appleid.com')) {
      final localPart = email.split('@').first.replaceAll(RegExp(r'[._-]+'), ' ').trim();
      if (localPart.isNotEmpty) {
        return localPart
            .split(' ')
            .where((w) => w.isNotEmpty)
            .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
      }
    }
    return 'Post Creator';
  }

  Future<void> signInAnonymously() async {
    await _hydrateGuestSessionState();
    if (_auth.currentUser == null) {
      try {
        await _auth.signInAnonymously();
      } catch (e) {
        print('Failed to sign in anonymously: $e');
      }
    }
  }

  Future<void> _hydrateGuestSessionState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _guestPostsDropped = prefs.getInt(_guestCountKey) ?? 0;
    } catch (_) {}
  }

  Future<void> recordGuestPostCreated(String postId) async {
    _guestPostsDropped += 1;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_guestCountKey, _guestPostsDropped);
      if (postId.isNotEmpty) {
        final existing = prefs.getStringList(_recentGuestPostsKey) ?? <String>[];
        if (!existing.contains(postId)) {
          existing.add(postId);
          await prefs.setStringList(_recentGuestPostsKey, existing);
        }
      }
    } catch (_) {}
  }

  /// Claims any posts dropped during the guest session into the newly signed-in account.
  Future<int> claimRecentGuestPosts({
    String? priorAnonUid,
    String? explicitPostId,
  }) async {
    int claimed = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = <String>{
        ...(prefs.getStringList(_recentGuestPostsKey) ?? const <String>[]),
        if (explicitPostId != null && explicitPostId.isNotEmpty) explicitPostId,
      };
      for (final postId in ids) {
        final res = await ApiService().updatePost(
          postId,
          isPermanent: true,
          claimFromUid: priorAnonUid,
        );
        if (res != null) {
          claimed += 1;
        }
      }
      await prefs.remove(_recentGuestPostsKey);
      await prefs.setInt(_guestCountKey, 0);
      _guestPostsDropped = 0;
    } catch (_) {}
    return claimed;
  }

  Future<bool> updateCreatorDisplayName(String newName) async {
    final trimmed = newName.trim();
    final user = _auth.currentUser;
    if (trimmed.isEmpty || user == null || user.isAnonymous) return false;
    try {
      await user.updateDisplayName(trimmed);
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set(
        {'uid': user.uid, 'displayName': trimmed},
        SetOptions(merge: true),
      );
      return true;
    } catch (e) {
      print('Failed to update display name: $e');
      return false;
    }
  }

  /// Upserts `users/{uid}` without ever overwriting an existing `role` (e.g. `admin`)
  /// or a custom user-edited `displayName`.
  Future<void> _syncUserDocPreservingRole({
    required User user,
    String? email,
    String? fullName,
  }) async {
    final docRef = FirebaseFirestore.instance.collection('users').doc(user.uid);
    Map<String, dynamic>? existing;
    try {
      final snap = await docRef.get();
      if (snap.exists) {
        existing = snap.data();
      }
    } catch (_) {}

    final payload = <String, dynamic>{
      'uid': user.uid,
      if (existing == null || existing['role'] == null) 'role': 'user',
      if (existing == null || existing['tier'] == null) 'tier': 'free',
      if (existing == null || existing['createdAt'] == null)
        'createdAt': FieldValue.serverTimestamp(),
    };

    final resolvedEmail = (email != null && email.isNotEmpty) ? email : user.email;
    if (resolvedEmail != null && resolvedEmail.isNotEmpty) {
      payload['email'] = resolvedEmail;
    }

    final existingName = (existing?['displayName'] as String?)?.trim() ?? '';
    final candidateName = (fullName != null && fullName.trim().isNotEmpty)
        ? fullName.trim()
        : (user.displayName?.trim() ?? '');
    if (existingName.isEmpty &&
        candidateName.isNotEmpty &&
        !candidateName.contains('privaterelay.appleid.com')) {
      payload['displayName'] = candidateName;
    }

    await docRef.set(payload, SetOptions(merge: true));
  }

  Future<void> linkWithGoogle() async {
    final GoogleSignIn googleSignIn = GoogleSignIn.instance;
    if (!_isGoogleSignInInitialized) {
      await googleSignIn.initialize();
      _isGoogleSignInInitialized = true;
    }

    final GoogleSignInAccount googleUser = await googleSignIn.authenticate();
    final GoogleSignInAuthentication googleAuth = googleUser.authentication;
    final OAuthCredential credential = GoogleAuthProvider.credential(
      accessToken: null,
      idToken: googleAuth.idToken,
    );

    if (_auth.currentUser != null) {
      try {
        await _auth.currentUser!.linkWithCredential(credential);
      } on FirebaseAuthException catch (e) {
        if (e.code == 'credential-already-in-use') {
          await _auth.signInWithCredential(credential);
        } else if (e.code == 'provider-already-linked') {
          // Already linked
        } else if (e.code == 'account-exists-with-different-credential' ||
            e.code == 'email-already-in-use') {
          _pendingGoogleCredential = credential;
          lastCollisionEmail = googleUser.email;
          lastCollidedProvider = 'google.com';
          rethrow;
        } else {
          rethrow;
        }
      }

      if (_auth.currentUser != null) {
        final gName = googleUser.displayName?.trim();
        if (gName != null &&
            gName.isNotEmpty &&
            (_auth.currentUser!.displayName ?? '').trim().isEmpty) {
          try {
            await _auth.currentUser!.updateDisplayName(gName);
          } catch (_) {}
        }
        await _syncUserDocPreservingRole(
          user: _auth.currentUser!,
          email: googleUser.email,
          fullName: gName,
        );
      }
    }
  }

  String _generateNonce([int length = 32]) {
    const charset = '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(length, (_) => charset[random.nextInt(charset.length)]).join();
  }

  String _sha256ofString(String input) {
    final bytes = utf8.encode(input);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  String _decodeEmailFromJwt(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return '';
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final data = json.decode(decoded);
      return data['email'] ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> signInWithApple() async {
    final rawNonce = _generateNonce();
    final hashedNonce = _sha256ofString(rawNonce);

    final appleIdCredential = await SignInWithApple.getAppleIDCredential(
      scopes: [
        AppleIDAuthorizationScopes.email,
        AppleIDAuthorizationScopes.fullName,
      ],
      nonce: hashedNonce,
    );

    final appleFullName = [
      appleIdCredential.givenName,
      appleIdCredential.familyName,
    ].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).join(' ');

    final OAuthCredential credential = OAuthProvider('apple.com').credential(
      idToken: appleIdCredential.identityToken,
      rawNonce: rawNonce,
      accessToken: appleIdCredential.authorizationCode,
    );

    if (_auth.currentUser != null) {
      try {
        await _auth.currentUser!.linkWithCredential(credential);
        if (_pendingGoogleCredential != null) {
          try {
            await _auth.currentUser!.linkWithCredential(_pendingGoogleCredential!);
          } catch (_) {
          } finally {
            _pendingGoogleCredential = null;
          }
        }
      } on FirebaseAuthException catch (e) {
        if (e.code == 'credential-already-in-use') {
          await _auth.signInWithCredential(credential);
          if (_pendingGoogleCredential != null) {
            try {
              await _auth.currentUser!.linkWithCredential(_pendingGoogleCredential!);
            } catch (_) {
            } finally {
              _pendingGoogleCredential = null;
            }
          }
        } else if (e.code == 'provider-already-linked') {
          // Already linked
        } else if (e.code == 'account-exists-with-different-credential' ||
            e.code == 'email-already-in-use') {
          String collisionEmail = appleIdCredential.email ?? '';
          if (collisionEmail.isEmpty && appleIdCredential.identityToken != null) {
            collisionEmail = _decodeEmailFromJwt(appleIdCredential.identityToken!);
          }
          lastCollisionEmail = collisionEmail;
          lastCollidedProvider = 'apple.com';
          rethrow;
        } else {
          rethrow;
        }
      }

      if (_auth.currentUser != null) {
        if (appleFullName.isNotEmpty) {
          try {
            await _auth.currentUser!.updateDisplayName(appleFullName);
          } catch (_) {}
        }
        await _syncUserDocPreservingRole(
          user: _auth.currentUser!,
          email: appleIdCredential.email,
          fullName: appleFullName,
        );
      }
    }
  }

  Future<void> signInWithEmailPassword(String email, String password) async {
    final credential = EmailAuthProvider.credential(email: email, password: password);
    try {
      if (_auth.currentUser != null && _auth.currentUser!.isAnonymous) {
        await _auth.currentUser!.linkWithCredential(credential);
      } else {
        await _auth.signInWithEmailAndPassword(email: email, password: password);
      }
    } on FirebaseAuthException catch (e) {
      if (e.code == 'credential-already-in-use' || e.code == 'email-already-in-use') {
        await _auth.signInWithEmailAndPassword(email: email, password: password);
      } else {
        rethrow;
      }
    }
    if (_auth.currentUser != null) {
      await _syncUserDocPreservingRole(user: _auth.currentUser!, email: email);
    }
  }

  /// Safely verifies fresh sign-in recency BEFORE deleting posts so a stale
  /// Firebase Auth session (`requires-recent-login`) never wipes user posts prematurely.
  Future<void> deleteAccount() async {
    final user = _auth.currentUser;
    if (user == null) return;
    final uid = user.uid;

    final lastSignIn = user.metadata.lastSignInTime;
    if (!user.isAnonymous &&
        lastSignIn != null &&
        DateTime.now().difference(lastSignIn) > const Duration(minutes: 5)) {
      throw FirebaseAuthException(
        code: 'requires-recent-login',
        message: 'For security, please sign out and sign back in right before deleting your account.',
      );
    }

    // 1. Delete posts owned by caller via Admin SDK backend
    final bulkDeleted = await ApiService().deleteMyPosts();
    if (!bulkDeleted) {
      final posts = await FirebaseFirestore.instance
          .collection('posts')
          .where('owner_id', isEqualTo: uid)
          .get();
      for (final doc in posts.docs) {
        await ApiService().deletePost(doc.id);
      }
    }

    // 2. Delete user profile document
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).delete();
    } catch (_) {}

    // 3. Clear local session preferences
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    _guestPostsDropped = 0;

    // 4. Delete Firebase Auth account
    await user.delete();

    _pendingGoogleCredential = null;
    await signInAnonymously();
  }

  Future<void> signOut() async {
    await _auth.signOut();
    _pendingGoogleCredential = null;
    await signInAnonymously();
  }

  Future<List<String>> getProvidersForEmail(String email) async {
    if (lastCollidedProvider == 'apple.com') return ['google.com'];
    if (lastCollidedProvider == 'google.com') return ['apple.com'];
    return ['google.com', 'apple.com'];
  }
}
