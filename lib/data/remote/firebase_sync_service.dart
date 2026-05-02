import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../models/command_model.dart';
import '../../models/interaction_model.dart';

class FirebaseSyncService {
  bool _enabled = false;
  FirebaseFirestore? _firestore;
  FirebaseAuth? _auth;

  Future<void> configure({
    required bool enabled,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  }) async {
    _enabled = enabled;
    _firestore = firestore;
    _auth = auth;
  }

  bool get isEnabled => _enabled && _firestore != null && _auth != null;

  Future<void> syncInteraction(InteractionModel interaction) async {
    if (!isEnabled) return;
    final uid = _auth!.currentUser?.uid ?? 'anonymous';
    await _firestore!
        .collection('users')
        .doc(uid)
        .collection('interactions')
        .doc(interaction.id)
        .set(interaction.toJson(), SetOptions(merge: true));
  }

  Future<void> syncCommand(CommandModel command) async {
    if (!isEnabled) return;
    await _firestore!
        .collection('commands')
        .doc(command.id)
        .set(command.toJson(), SetOptions(merge: true));
  }
}
