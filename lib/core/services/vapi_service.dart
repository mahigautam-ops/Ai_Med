import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_functions/cloud_functions.dart';

class VapiService {
  static FirebaseFunctions? _functions;

  static FirebaseFunctions get _getFunctions {
    _functions ??= FirebaseFunctions.instance;
    return _functions!;
  }

  /// Calls the startVapiCall Cloud Function to initiate a Vapi call to the patient.
  /// Returns the Vapi call ID on success.
  static Future<String> startCall({
    required String patientPhone,
    required String patientName,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw Exception("Unauthenticated: Must be logged in.");
    }

    final callable = _getFunctions.httpsCallable('startVapiCall');
    final result = await callable.call<Map<String, dynamic>>({
      'patientPhone': patientPhone,
      'patientName': patientName,
    });

    final data = result.data;
    if (data['callId'] == null) {
      throw Exception("Cloud function returned no call ID.");
    }

    return data['callId'] as String;
  }

  /// Returns the webhook URL for Vapi server-side events.
  /// Deploy this as an HTTP Cloud Function and configure in Vapi dashboard.
  static String get webhookUrl {
    final projectId = Firebase.app().options.projectId;
    return 'https://us-central1-$projectId.cloudfunctions.net/vapiWebhook';
  }
}
