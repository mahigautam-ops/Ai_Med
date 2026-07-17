import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/vapi_service.dart';

enum VapiCallState { idle, initiating, active, ended, error }

class VapiCallProvider extends ChangeNotifier {
  VapiCallState _state = VapiCallState.idle;
  String? _callId;
  String? _patientPhone;
  String? _patientName;
  String? _errorMessage;
  DateTime? _startedAt;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _callSubscription;

  VapiCallState get state => _state;
  String? get callId => _callId;
  String? get patientPhone => _patientPhone;
  String? get patientName => _patientName;
  String? get errorMessage => _errorMessage;
  bool get isCalling =>
      _state == VapiCallState.initiating || _state == VapiCallState.active;
  Duration get callDuration {
    if (_startedAt == null) return Duration.zero;
    return DateTime.now().difference(_startedAt!);
  }

  /// Initiate a Vapi call to a patient.
  Future<void> startCall({
    required String patientPhone,
    required String patientName,
  }) async {
    if (isCalling) return;

    _state = VapiCallState.initiating;
    _patientPhone = patientPhone;
    _patientName = patientName;
    _errorMessage = null;
    _startedAt = null;
    notifyListeners();

    try {
      final callId = await VapiService.startCall(
        patientPhone: patientPhone,
        patientName: patientName,
      );

      _callId = callId;
      _state = VapiCallState.active;
      _startedAt = DateTime.now();
      notifyListeners();

      // Listen for Firestore timeline event updates from the webhook
      _listenForCallUpdates(callId);
    } catch (e) {
      _state = VapiCallState.error;
      _errorMessage = _parseError(e);
      notifyListeners();
    }
  }

  /// End the current call (stops listening, resets state).
  void endCall() {
    _callSubscription?.cancel();
    _callSubscription = null;
    _state = VapiCallState.ended;
    _startedAt = null;
    notifyListeners();
  }

  /// Reset to idle state (called after leaving the call screen).
  void reset() {
    _callSubscription?.cancel();
    _callSubscription = null;
    _state = VapiCallState.idle;
    _callId = null;
    _patientPhone = null;
    _patientName = null;
    _errorMessage = null;
    _startedAt = null;
    notifyListeners();
  }

  /// Listen to the Firestore timeline event for this Vapi call.
  /// The webhook updates this document with status, transcript, summary.
  void _listenForCallUpdates(String callId) async {
    final doctorPhone = await _getDoctorPhone();
    if (doctorPhone == null || _patientPhone == null) return;

    final timelineRef = FirebaseFirestore.instance
        .collection('users')
        .doc(doctorPhone)
        .collection('patients')
        .doc(_patientPhone!)
        .collection('timeline')
        .where('vapiCallId', isEqualTo: callId)
        .limit(1);

    _callSubscription = timelineRef.snapshots().listen((snapshot) {
      if (snapshot.docs.isEmpty) return;

      final data = snapshot.docs.first.data();
      final status = data['status'] as String?;

      if (status == 'ended') {
        _state = VapiCallState.ended;
        _callSubscription?.cancel();
        _callSubscription = null;
        notifyListeners();
      }
    });
  }

  Future<String?> _getDoctorPhone() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && user.phoneNumber != null && user.phoneNumber!.isNotEmpty) {
      return user.phoneNumber!;
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('loggedInPhone');
  }

  String _parseError(dynamic e) {
    final msg = e.toString();
    if (msg.contains('UNAUTHENTICATED')) return 'Authentication expired. Please login again.';
    if (msg.contains('VAPI_API_KEY')) return 'VAPI_API_KEY not configured in Cloud Function secrets.';
    if (msg.contains('VAPI_PHONE_NUMBER_ID')) return 'VAPI_PHONE_NUMBER_ID not configured. Add it in Firebase secrets.';
    if (msg.contains('Vapi API error')) return msg.replaceAll('Exception: ', '');
    if (msg.length > 120) return '${msg.substring(0, 120)}...';
    return msg;
  }

  @override
  void dispose() {
    _callSubscription?.cancel();
    super.dispose();
  }
}
