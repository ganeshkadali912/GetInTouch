// lib/utils/helper_functions.dart (or wherever you prefer)

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart'; // Add this for MediaStreamTrack

// Assuming you have a global Supabase client instance
// If not, you might need to pass it as an argument to the function
final supabase = Supabase.instance.client;

/// Saves the device's FCM token to the Supabase database for the current user.
Future<void> saveFcmTokenToSupabase() async {
  final User? currentUser = supabase.auth.currentUser;

  // Only proceed if a user is currently logged in
  if (currentUser == null) {
    print('No user logged in, cannot save FCM token.');
    return;
  }

  // Get the FCM token for the device
  String? fcmToken = await FirebaseMessaging.instance.getToken();

  if (fcmToken == null) {
    print('Failed to get FCM token.');
    return;
  }

  try {
    // Upsert the token into your 'user_fcm_tokens' table.
    // 'onConflict: "user_id, fcm_token"' ensures that if a record
    // with this exact user_id AND fcm_token already exists, it will
    // not create a duplicate row.
    await supabase.from('user_fcm_tokens').upsert({
      'user_id': currentUser.id,
      'fcm_token': fcmToken,
    }, onConflict: 'user_id, fcm_token');
    print('FCM token saved/updated successfully for user ${currentUser.id}');
  } catch (e) {
    print('Error saving FCM token: $e');
  }
}

// Added Helper class with switchCamera, if you don't have it elsewhere
class Helper {
  static Future<void> switchCamera(MediaStreamTrack videoTrack) async {
    await videoTrack.switchCamera();
  }
}
