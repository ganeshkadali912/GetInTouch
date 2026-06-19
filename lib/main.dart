import 'dart:convert'; // For jsonDecode
import 'dart:typed_data'; // For Uint8List
import 'package:flutter/material.dart';
import 'package:getintouch/home.dart';
import 'package:getintouch/profile_details.dart';
import 'package:getintouch/splash.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'login.dart';
import 'register.dart';

import 'package:getintouch/helper_function.dart'; // Helper function for FCM token saving

// NEW IMPORTS FOR FIREBASE & HTTP
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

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
      final String? payload = notificationResponse.payload;
      if (payload != null && payload.isNotEmpty) {
        final Map<String, dynamic> data = jsonDecode(payload);
        print(
          'Notification tapped in background/terminated state with payload: $data',
        );
        // Handle navigation for chat notifications here if needed.
      }
    },
  );

  // Extract data from the FCM message
  final String? senderProfileUrl = message.data['sender_profile_url'];
  final String title = message.notification?.title ?? 'New Message';
  final String body = message.notification?.body ?? 'You have a new message.';
  final String channelId = 'chat_channel_id';
  final String channelName = 'Chat Notifications';
  final String channelDescription = 'Notifications for new chat messages.';

  Uint8List? largeIconBytes;
  if (senderProfileUrl != null && senderProfileUrl.isNotEmpty) {
    try {
      final http.Response response = await http.get(
        Uri.parse(senderProfileUrl),
      );
      if (response.statusCode == 200) {
        largeIconBytes = response.bodyBytes;
      }
    } catch (e) {
      print('Error downloading profile image for background notification: $e');
    }
  }

  final AndroidNotificationDetails androidPlatformChannelSpecifics =
      AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.max,
        priority: Priority.high,
        largeIcon:
            largeIconBytes != null
                ? ByteArrayAndroidBitmap(largeIconBytes)
                : null,
        playSound: true,
      );

  const DarwinNotificationDetails darwinPlatformChannelSpecifics =
      DarwinNotificationDetails();

  final NotificationDetails platformChannelSpecifics = NotificationDetails(
    android: androidPlatformChannelSpecifics,
    iOS: darwinPlatformChannelSpecifics,
  );

  await flutterLocalNotificationsPlugin.show(
    message.hashCode,
    title,
    body,
    platformChannelSpecifics,
    payload: jsonEncode(message.data),
  );
}
// --- END REQUIRED TOP-LEVEL FUNCTION ---

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // INITIALIZE FIREBASE
  try {
    await Firebase.initializeApp();
    print('Firebase initialized successfully');
  } catch (e) {
    print('Firebase initialization failed: $e');
  }

  // INITIALIZE LOCAL NOTIFICATIONS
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
      print('Notification tapped: ${notificationResponse.payload}');
      if (notificationResponse.payload != null &&
          notificationResponse.payload!.isNotEmpty) {
        final Map<String, dynamic> data = jsonDecode(
          notificationResponse.payload!,
        );
        // Handle chat notification navigation here if needed.
      }
    },
  );
  // END LOCAL NOTIFICATIONS INITIALIZATION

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

  // FCM PERMISSION REQUEST AND TOKEN HANDLING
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
        saveFcmTokenToSupabase();
      })
      .onError((error) {
        print('Error refreshing FCM token: $error');
      });

  // Set the background message handler
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  // FOREGROUND MESSAGE HANDLING (show local notifications)
  FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
    print('FCM message received: ${message.data}');
    if (message.notification != null || message.data.isNotEmpty) {
      final String? senderProfileUrl = message.data['sender_profile_url'];
      final String title = message.notification?.title ?? 'New Message';
      final String body =
          message.notification?.body ?? 'You have a new message.';
      final String channelId = 'chat_channel_id';
      final String channelName = 'Chat Notifications';
      final String channelDescription = 'Notifications from chat messages.';

      Uint8List? largeIconBytes;
      if (senderProfileUrl != null && senderProfileUrl.isNotEmpty) {
        try {
          final http.Response response = await http.get(
            Uri.parse(senderProfileUrl),
          );
          if (response.statusCode == 200) {
            largeIconBytes = response.bodyBytes;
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

      const DarwinNotificationDetails darwinPlatformChannelSpecifics =
          DarwinNotificationDetails();

      final NotificationDetails platformChannelSpecifics = NotificationDetails(
        android: androidPlatformChannelSpecifics,
        iOS: darwinPlatformChannelSpecifics,
      );

      await flutterLocalNotificationsPlugin.show(
        message.hashCode,
        title,
        body,
        platformChannelSpecifics,
        payload: jsonEncode(message.data),
      );
    }
  });
  // END FOREGROUND MESSAGE HANDLING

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
          // Removed: '/call' route and CallScreen
          default:
            return MaterialPageRoute(builder: (_) => const LoginPage());
        }
      },
    );
  }
}
