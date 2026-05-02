import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

class AuthService {
  Future<void> ensureSignedIn() async {
    try {
      if (Firebase.apps.isEmpty) return;
      final auth = FirebaseAuth.instance;
      if (auth.currentUser != null) return;
      await auth.signInAnonymously();
    } catch (_) {
      // Keep app working in offline/no-firebase mode.
    }
  }

  Future<bool> isAdmin() async {
    try {
      if (Firebase.apps.isEmpty) return false;
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return false;
      final token = await user.getIdTokenResult(true);
      final claim = token.claims?['admin'];
      return claim == true;
    } catch (_) {
      return false;
    }
  }
}
