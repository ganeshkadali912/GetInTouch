import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    // Ensure navigation after build completes
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkSession();
    });
  }

  void _checkSession() async {
    try {
      final session = Supabase.instance.client.auth.currentSession;
      print('SplashScreen: currentSession = $session');

      if (session != null) {
        print('User session found, navigating to /home');
        if (mounted) {
          Navigator.pushReplacementNamed(context, '/home');
        }
      } else {
        print('No session found, navigating to /login');
        if (mounted) {
          Navigator.pushReplacementNamed(context, '/login');
        }
      }
    } catch (e) {
      print('Error during session check in SplashScreen: $e');
      // Fallback navigation in case of error
      if (mounted) {
        Navigator.pushReplacementNamed(context, '/login');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFEFE8E9), // same as AppColors.background
      body: const Center(
        child: CircularProgressIndicator(
          color: Color(0xFF5F1952), // AppColors.primary
          strokeWidth: 4,
        ),
      ),
    );
  }
}
