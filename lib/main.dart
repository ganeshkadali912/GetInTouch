import 'dart:convert'; // For jsonDecode
import 'dart:typed_data'; // For Uint8List
import 'package:flutter/material.dart';
import 'package:getintouch/home.dart';
import 'package:getintouch/profile_details.dart';
import 'package:getintouch/splash.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'login.dart';
import 'register.dart';
import 'call_screen.dart';

import 'package:getintouch/helper_function.dart'; // Import your helper function for FCM token saving

// --- NEW IMPORTS FOR FIREBASE & HTTP ---
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart'
    as http; // <--- NEW IMPORT for downloading images
// --- Adjust this path if your helper_functions.dart is in a different folder ---
// --- END NEW IMPORTS ---

// --- NEW IMPORT FOR CALL SCREEN ---
// Make sure this path is correct!
// --- END NEW IMPORT ---

// Initialize FlutterLocalNotificationsPlugin globally
final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

// --- Global Navigator Key for navigation from outside BuildContext ---
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

// --- REQUIRED TOP-LEVEL FUNCTION FOR BACKGROUND MESSAGES ---
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Ensure Firebase and Supabase are initialized for background processing
  await Firebase.initializeApp();
  await Supabase.initialize(
    url:
        'https://vbtagqbnfcepsjmonrcr.supabase.co', // Use your actual Supabase URL
    anonKey:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZidGFncWJuZmNlcHNqbW9ucmNyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDc5Mzk5ODksImV4cCI6MjA2MzUxNTk4OX0.5aO6IyFC3V2cePwYF_x-6wKd4tRnD2ovhV96hDbgUW0',
  );

  print('Handling a background message: ${message.messageId}');

  // --- Initialize flutter_local_notifications if not already initialized ---
  // This is crucial for background messages to show local notifications
  const AndroidInitializationSettings initializationSettingsAndroid =
      AndroidInitializationSettings('@mipmap/ic_launcher'); // Your app's icon
  const DarwinInitializationSettings initializationSettingsDarwin =
      DarwinInitializationSettings();
  final InitializationSettings initializationSettings = InitializationSettings(
    android: initializationSettingsAndroid,
    iOS: initializationSettingsDarwin,
  );
  await flutterLocalNotificationsPlugin.initialize(
    initializationSettings,
    onDidReceiveNotificationResponse: (
      NotificationResponse notificationResponse,
    ) async {
      final String? payload = notificationResponse.payload;
      if (payload != null && payload.isNotEmpty) {
        final Map<String, dynamic> data = jsonDecode(payload);
        print(
          'Notification tapped in background/terminated state with payload: $data',
        );

        // --- Handle navigation for WebRTC calls from background notification tap ---
        if (data['type'] == 'webrtc_offer') {
          final String chatId = data['chat_id'];
          final String callerId = data['sender_id'];
          final String offerSdp = data['content'];
          final String otherUserName =
              data['other_user_name'] ??
              'Unknown Caller'; // Assuming you send this in FCM data
          final String? otherUserProfileUrl =
              data['sender_profile_url']; // Assuming you send this in FCM data

          // This logic will run when the app is launched/resumed from notification tap
          // You might want to ensure the user is authenticated before pushing this route
          // or handle authentication within the CallScreen itself if not
          navigatorKey.currentState?.pushNamed(
            '/call',
            arguments: {
              'chatId': chatId,
              'otherUserName': otherUserName,
              'otherUserProfileUrl': otherUserProfileUrl,
              'otherUserId':
                  callerId, // Caller becomes otherUserId for receiver
              'isGroupChat': false, // Assuming 1-to-1 call for now
              'callType':
                  CallType
                      .video, // Assuming video call for offer, adjust if needed
              'isIncomingCall': true,
              'offerSdp': offerSdp,
            },
          );
        } else {
          // --- Existing chat notification handling ---
          // Example: If you have a global NavigatorKey, you can use it here
          // navigatorKey.currentState?.pushNamed('/chat', arguments: data['chat_id']);
          // Or, if using a go_router/provider for navigation, trigger a change
        }
        // --- End WebRTC call navigation ---
      }
    },
  );
  // --- END Initialization ---

  // Extract data from the FCM message
  final String? senderProfileUrl = message.data['sender_profile_url'];
  final String title = message.notification?.title ?? 'New Message';
  final String body = message.notification?.body ?? 'You have a new message.';
  final String channelId =
      'chat_channel_id'; // Must match channel created below
  final String channelName = 'Chat Notifications';
  final String channelDescription = 'Notifications for new chat messages.';

  Uint8List? largeIconBytes;
  if (senderProfileUrl != null && senderProfileUrl.isNotEmpty) {
    try {
      print(
        'Attempting to download profile image for background notification from: $senderProfileUrl',
      );
      final http.Response response = await http.get(
        Uri.parse(senderProfileUrl),
      );
      if (response.statusCode == 200) {
        largeIconBytes = response.bodyBytes;
        print(
          'Profile image downloaded successfully for background notification.',
        );
      } else {
        print(
          'Failed to download profile image for background notification. Status: ${response.statusCode}',
        );
      }
    } catch (e) {
      print('Error downloading profile image for background notification: $e');
    }
  }

  // Define Android notification details with largeIcon
  final AndroidNotificationDetails
  androidPlatformChannelSpecifics = AndroidNotificationDetails(
    channelId,
    channelName,
    channelDescription: channelDescription,
    importance: Importance.max,
    priority: Priority.high,
    largeIcon:
        largeIconBytes != null ? ByteArrayAndroidBitmap(largeIconBytes) : null,
    playSound: true, // Ensure sound plays
    // For incoming call notifications, you might want a specific sound or full screen intent
    // fullScreenIntent: message.data['type'] == 'webrtc_offer' ? true : false,
    // sound: RawResourceAndroidNotificationSound('ringtone'), // if you have a custom sound
  );

  // Define iOS notification details
  const DarwinNotificationDetails darwinPlatformChannelSpecifics =
      DarwinNotificationDetails(
        // For incoming calls, you might want to specify a sound
        // presentSound: true,
        // sound: 'ringtone.aiff', // if you have a custom sound
      );

  final NotificationDetails platformChannelSpecifics = NotificationDetails(
    android: androidPlatformChannelSpecifics,
    iOS: darwinPlatformChannelSpecifics,
  );

  await flutterLocalNotificationsPlugin.show(
    message.hashCode, // Unique ID for each notification
    title,
    body,
    platformChannelSpecifics,
    payload: jsonEncode(message.data), // Pass the full data payload
  );
}
// --- END REQUIRED TOP-LEVEL FUNCTION ---

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // --- INITIALIZE FIREBASE FIRST ---
  try {
    await Firebase.initializeApp();
    print('Firebase initialized successfully');
  } catch (e) {
    print('Firebase initialization failed: $e');
  }
  // --- END FIREBASE INITIALIZATION ---

  // --- INITIALIZE LOCAL NOTIFICATIONS ---
  // This is for foreground message handling and notification tap handling
  const AndroidInitializationSettings initializationSettingsAndroid =
      AndroidInitializationSettings('@mipmap/ic_launcher');
  const DarwinInitializationSettings initializationSettingsDarwin =
      DarwinInitializationSettings();
  final InitializationSettings initializationSettings = InitializationSettings(
    android: initializationSettingsAndroid,
    iOS: initializationSettingsDarwin,
  );
  await flutterLocalNotificationsPlugin.initialize(
    initializationSettings,
    onDidReceiveNotificationResponse: (
      NotificationResponse notificationResponse,
    ) async {
      // Handle notification taps here, e.g., navigate to a specific chat
      print('Notification tapped: ${notificationResponse.payload}');
      if (notificationResponse.payload != null &&
          notificationResponse.payload!.isNotEmpty) {
        final Map<String, dynamic> data = jsonDecode(
          notificationResponse.payload!,
        );
        // --- Handle navigation for WebRTC calls from foreground notification tap ---
        if (data['type'] == 'webrtc_offer') {
          final String chatId = data['chat_id'];
          final String callerId = data['sender_id'];
          final String offerSdp = data['content'];
          final String otherUserName =
              data['other_user_name'] ??
              'Unknown Caller'; // Assuming you send this in FCM data
          final String? otherUserProfileUrl =
              data['sender_profile_url']; // Assuming you send this in FCM data

          // This logic runs when the app is in foreground/background and user taps a call notification
          navigatorKey.currentState?.pushNamed(
            '/call',
            arguments: {
              'chatId': chatId,
              'otherUserName': otherUserName,
              'otherUserProfileUrl': otherUserProfileUrl,
              'otherUserId':
                  callerId, // Caller becomes otherUserId for receiver
              'isGroupChat': false, // Assuming 1-to-1 call for now
              'callType':
                  CallType
                      .video, // Assuming video call for offer, adjust if needed
              'isIncomingCall': true,
              'offerSdp': offerSdp,
            },
          );
        } else {
          // --- Existing chat notification handling ---
          // Example: If you have a global NavigatorKey, you can use it here
          // navigatorKey.currentState?.pushNamed('/chat', arguments: data['chat_id']);
          // Or, if using a go_router/provider for navigation, trigger a change
        }
        // --- End WebRTC call navigation ---
      }
    },
  );
  // --- END LOCAL NOTIFICATIONS INITIALIZATION ---

  try {
    await Supabase.initialize(
      url: 'https://vbtagqbnfcepsjmonrcr.supabase.co',
      anonKey:
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZidGFncWJuZmNlcHNqbW9ucmNyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDc5Mzk5ODksImV4cCI6MjA2MzUxNTk4OX0.5aO6IyFC3V2cePwYF_x-6wKd4tRnD2ovhV96hDbgUW0',
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: true),
    );
    print('Supabase initialized successfully');
  } catch (e) {
    print('Supabase initialization failed: $e');
  }

  // --- FCM PERMISSION REQUEST AND TOKEN HANDLING ---
  NotificationSettings settings = await FirebaseMessaging.instance
      .requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

  print('User granted permission: ${settings.authorizationStatus}');

  // Save FCM token if user is already logged in
  if (Supabase.instance.client.auth.currentUser != null) {
    await saveFcmTokenToSupabase();
  }

  // Listen for token refresh
  FirebaseMessaging.instance.onTokenRefresh
      .listen((fcmToken) {
        print('FCM Token Refreshed: $fcmToken');
        saveFcmTokenToSupabase();
      })
      .onError((error) {
        print('Error refreshing FCM token: $error');
      });

  // Set the background message handler
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  // --- FOREGROUND MESSAGE HANDLING (show with local notifications, including profile pic) ---
  FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
    print('Got a message whilst in the foreground!');
    print('Message data: ${message.data}');

    // --- NEW: Handle WebRTC offer for incoming calls in foreground ---
    if (message.data['type'] == 'webrtc_offer') {
      final String chatId = message.data['chat_id'];
      final String callerId = message.data['sender_id'];
      final String offerSdp = message.data['content'];
      final String otherUserName =
          message.data['other_user_name'] ??
          'Unknown Caller'; // Assuming you send this in FCM data
      final String? otherUserProfileUrl =
          message
              .data['sender_profile_url']; // Assuming you send this in FCM data

      // Navigate directly to the CallScreen for an incoming call
      // Ensure the CallScreen is robust enough to handle the initial offer
      navigatorKey.currentState?.pushNamed(
        '/call',
        arguments: {
          'chatId': chatId,
          'otherUserName': otherUserName,
          'otherUserProfileUrl': otherUserProfileUrl,
          'otherUserId': callerId, // Caller becomes otherUserId for receiver
          'isGroupChat': false, // Assuming 1-to-1 call for now
          'callType':
              CallType.video, // Assuming video call for offer, adjust if needed
          'isIncomingCall': true,
          'offerSdp': offerSdp,
        },
      );
      print('Navigating to CallScreen for incoming WebRTC offer...');
      // No need to show a local notification if we are navigating directly
      return; // Exit here to prevent showing a generic notification for the call
    }
    // --- END NEW: Handle WebRTC offer ---

    RemoteNotification? notification = message.notification;
    // Android/Apple details are not directly used from RemoteNotification for `flutter_local_notifications`
    // Instead, we use the `data` payload and create our own details.

    // If there's a notification payload or data payload, show a local notification
    if (notification != null || message.data.isNotEmpty) {
      final String? senderProfileUrl = message.data['sender_profile_url'];
      final String title = notification?.title ?? 'New Message';
      final String body = notification?.body ?? 'You have a new message.';
      final String channelId = 'chat_channel_id';
      final String channelName = 'Chat Notifications';
      final String channelDescription = 'Notifications from chat messages';

      Uint8List? largeIconBytes;
      if (senderProfileUrl != null && senderProfileUrl.isNotEmpty) {
        try {
          print(
            'Attempting to download profile image for foreground notification from: $senderProfileUrl',
          );
          final http.Response response = await http.get(
            Uri.parse(senderProfileUrl),
          );
          if (response.statusCode == 200) {
            largeIconBytes = response.bodyBytes;
            print(
              'Profile image downloaded successfully for foreground notification.',
            );
          } else {
            print(
              'Failed to download profile image for foreground notification. Status: ${response.statusCode}',
            );
          }
        } catch (e) {
          print(
            'Error downloading profile image for foreground notification: $e',
          );
        }
      }

      final AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
            channelId,
            channelName,
            channelDescription: channelDescription,
            importance: Importance.max,
            priority: Priority.high,
            playSound: true,
            largeIcon:
                largeIconBytes != null
                    ? ByteArrayAndroidBitmap(largeIconBytes)
                    : null,
          );

      // For iOS, without a Service Extension, we rely on the app icon and basic sound.
      // You can control sound from your FCM payload or here.
      const DarwinNotificationDetails darwinPlatformChannelSpecifics =
          DarwinNotificationDetails(
            // sound: 'default', // Or specific sound name if you have one
          );

      final NotificationDetails platformChannelSpecifics = NotificationDetails(
        android: androidPlatformChannelSpecifics,
        iOS: darwinPlatformChannelSpecifics,
      );

      await flutterLocalNotificationsPlugin.show(
        notification.hashCode, // Unique ID for the notification
        title,
        body,
        platformChannelSpecifics,
        payload: jsonEncode(message.data), // Pass the full data payload
      );
    }
  });
  // --- END FOREGROUND MESSAGE HANDLING ---

  runApp(const MyApp());
}

class AppColors {
  static const Color primary = Color(0xFF5F1952); // Deep plum
  static const Color secondary = Color(0xFFB45AA7); // Orchid purple
  static const Color accent = Color(0xFF9279B1); // Muted lavender
  static const Color background = Color(0xFFEFE8E9); // Soft light pink
  static const Color surface = Color(0xFFE9CDE1); // Blush
  static const Color error = Color(0xFFEF476F); // Bright red
  static const Color textPrimary = Color(0xFF2D1226); // Dark wine
  static const Color textSecondary = Color(0xFF9279B1); // Lavender
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GetInTouch',
      theme: ThemeData(
        scaffoldBackgroundColor: AppColors.background,
        primaryColor: AppColors.primary,
        colorScheme: ColorScheme.light(
          primary: AppColors.primary,
          secondary: AppColors.secondary,
          surface: AppColors.surface,
          error: AppColors.error,
          onPrimary: Colors.white,
          onSecondary: Colors.white,
          onSurface: AppColors.textPrimary,
          onError: Colors.white,
        ),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(color: AppColors.textPrimary),
          bodyMedium: TextStyle(color: AppColors.textSecondary),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: AppColors.surface,
          border: OutlineInputBorder(),
        ),
      ),
      debugShowCheckedModeBanner: false,
      initialRoute: '/splash',
      // Assign the global navigatorKey here
      navigatorKey: navigatorKey,
      onGenerateRoute: (settings) {
        switch (settings.name) {
          case '/splash':
            return MaterialPageRoute(builder: (_) => const SplashScreen());
          case '/login':
            return MaterialPageRoute(builder: (_) => const LoginPage());
          case '/register':
            return MaterialPageRoute(builder: (_) => const RegisterPage());
          case '/home':
            return MaterialPageRoute(builder: (_) => const HomePage());
          case '/profileDetails':
            final userId = settings.arguments as String;
            return MaterialPageRoute(
              builder: (_) => ProfileDetailsPage(userId: userId),
            );
          // --- NEW: Route for CallScreen ---
          case '/call':
            final args = settings.arguments as Map<String, dynamic>;
            // Ensure all required arguments are passed correctly based on CallScreen constructor
            return MaterialPageRoute(
              builder:
                  (_) => CallScreen(
                    chatId: args['chatId'] as String,
                    otherUserName: args['otherUserName'] as String,
                    otherUserProfileUrl: args['otherUserProfileUrl'] as String?,
                    otherUserId: args['otherUserId'] as String,
                    isGroupChat: args['isGroupChat'] as bool,
                    callType: args['callType'] as CallType,
                    isIncomingCall: args['isIncomingCall'] as bool,
                    offerSdp: args['offerSdp'] as String?,
                  ),
            );
          // --- END NEW ---
          default:
            return MaterialPageRoute(builder: (_) => const LoginPage());
        }
      },
    );
  }
}
