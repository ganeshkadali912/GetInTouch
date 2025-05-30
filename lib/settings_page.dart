// lib/settings_page.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:getintouch/main.dart'; // Import main.dart to access AppColors
import 'package:getintouch/home.dart'; // Import home.dart if needed for _defaultProfileImageAsset or other shared constants

class SettingsPage extends StatefulWidget {
  final Map<String, dynamic>? currentUser;

  const SettingsPage({super.key, required this.currentUser});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final TextEditingController _passwordController = TextEditingController();
  bool _isLoading = false;
  String _errorMessage = '';

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _deleteAccount() async {
    setState(() {
      _isLoading = true;
      _errorMessage = '';
    });

    final String? email = widget.currentUser?['email'] as String?;
    final String password = _passwordController.text.trim();
    final String? userId =
        supabase.auth.currentUser?.id; // Access supabase client

    if (email == null || userId == null || password.isEmpty) {
      setState(() {
        _errorMessage = 'User data missing or password not entered.';
        _isLoading = false;
      });
      debugPrint('Delete Account Error: Missing email, user ID, or password.');
      return;
    }

    // Show confirmation dialog before proceeding with password check
    final bool? confirmDelete = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Confirm Account Deletion'),
          content: const Text(
            'Are you absolutely sure you want to delete your account? This action cannot be undone.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmDelete != true) {
      setState(() {
        _isLoading = false;
      });
      debugPrint('Delete Account Cancelled by user.');
      return; // User cancelled deletion
    }

    try {
      // Step 1: Re-authenticate the user
      debugPrint('Attempting to re-authenticate user: $email');
      final AuthResponse response = await supabase.auth.signInWithPassword(
        email: email,
        password: password,
      );

      if (response.user == null) {
        setState(() {
          _errorMessage = 'Incorrect password. Please try again.';
          _isLoading = false;
        });
        debugPrint(
          'AuthException during account deletion: Incorrect password.',
        );
        return;
      }
      debugPrint('User re-authenticated successfully.');

      // Step 2: Delete user-related data from all tables
      // Order of deletion matters due to foreign key constraints
      // Delete from tables that reference other tables first

      // Delete messages sent by the user
      await supabase.from('messages').delete().eq('sender_id', userId);
      debugPrint('Deleted messages for user: $userId');

      // Delete chat participants entries for the user
      await supabase.from('chat_participants').delete().eq('user_id', userId);
      debugPrint('Deleted chat participants for user: $userId');

      // Delete vibes created by the user
      await supabase.from('vibes').delete().eq('user_id', userId);
      debugPrint('Deleted vibes for user: $userId');

      // Delete follows where the user is a follower or followed
      await supabase
          .from('follows')
          .delete()
          .or('follower_user_id.eq.$userId,followed_user_id.eq.$userId');
      debugPrint('Deleted follows for user: $userId');

      // Delete streaks involving the user
      await supabase
          .from('streaks')
          .delete()
          .or('user1_id.eq.$userId,user2_id.eq.$userId');
      debugPrint('Deleted streaks for user: $userId');

      // Delete the user's entry from the 'users' table
      await supabase.from('users').delete().eq('id', userId);
      debugPrint('Deleted user from public.users: $userId');

      // Step 3: Delete the user from Supabase Auth
      // This will also invalidate their session
      // Use the Supabase Admin API to delete the user
      await supabase.auth.admin.deleteUser(userId);
      debugPrint('Deleted user from Supabase Auth: $userId');

      // Step 4: Sign out and navigate to the login/auth page
      await supabase.auth.signOut();
      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (context) => const MyApp()),
          (Route<dynamic> route) => false,
        );
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Account successfully deleted.')),
        );
      }
    } on AuthException catch (e) {
      setState(() {
        _errorMessage = 'Authentication error: ${e.message}';
      });
      debugPrint('AuthException during account deletion: ${e.message}');
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to delete account: $e';
      });
      debugPrint('Error during account deletion: $e');
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.currentUser;
    final displayName = user?['display_name'] as String? ?? 'N/A';
    final getintouchId = user?['getintouch_id'] as String? ?? 'N/A';
    final email = user?['email'] as String? ?? 'N/A';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings', style: TextStyle(color: Colors.white)),
        backgroundColor: AppColors.primary,
        iconTheme: const IconThemeData(
          color: Colors.white,
        ), // Back button color
      ),
      backgroundColor: AppColors.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'User Information',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            _buildInfoRow('Display Name:', displayName),
            _buildInfoRow('GetInTouch ID:', getintouchId),
            _buildInfoRow('Email:', email),
            const SizedBox(height: 32),
            const Text(
              'Danger Zone',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.redAccent,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'To delete your account, please enter your password below.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Password',
                labelStyle: const TextStyle(color: AppColors.textSecondary),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AppColors.accent),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AppColors.surface),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AppColors.secondary),
                ),
                fillColor: AppColors.surface,
                filled: true,
              ),
              style: const TextStyle(color: AppColors.textPrimary),
            ),
            if (_errorMessage.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Text(
                  _errorMessage,
                  style: const TextStyle(color: Colors.red, fontSize: 14),
                ),
              ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _deleteAccount,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red, // Red button for delete
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child:
                    _isLoading
                        ? const CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        )
                        : const Text(
                          'Delete Account',
                          style: TextStyle(fontSize: 18),
                        ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
                fontSize: 16,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 16,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
