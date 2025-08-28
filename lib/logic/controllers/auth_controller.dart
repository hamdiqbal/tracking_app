import 'package:get/get.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AuthController extends GetxController {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  Stream<User?> get authStateChanges => _auth.authStateChanges();

  Future<UserCredential> signIn(String email, String password) async {
    final cred = await _auth.signInWithEmailAndPassword(email: email, password: password);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('hasLoggedIn', true);
    } catch (_) {}
    return cred;
  }

  Future<UserCredential> signUp(String email, String password) async {
    final user = _auth.currentUser;
    if (user != null && user.isAnonymous) {
      // Link anonymous account to email to preserve data
      final credential = EmailAuthProvider.credential(email: email, password: password);
      final cred = await user.linkWithCredential(credential);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('hasLoggedIn', true);
      } catch (_) {}
      return cred;
    }
    final cred = await _auth.createUserWithEmailAndPassword(email: email, password: password);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('hasLoggedIn', true);
    } catch (_) {}
    return cred;
  }

  Future<void> signOut() async {
    await _auth.signOut();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('hasLoggedIn', false);
    } catch (_) {}
  }
}
