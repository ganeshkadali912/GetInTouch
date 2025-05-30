// lib/vibe_creation_page.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:getintouch/main.dart'; // To access AppColors
import 'dart:math'; // Import the dart:math library for Random

class VibeCreationPage extends StatefulWidget {
  final String userId;
  // Add initialVibe to the constructor to receive current vibe data
  final Map<String, dynamic>? initialVibe;

  const VibeCreationPage({
    super.key,
    required this.userId,
    this.initialVibe, // Make it optional
  });

  @override
  State<VibeCreationPage> createState() => _VibeCreationPageState();
}

class _VibeCreationPageState extends State<VibeCreationPage> {
  final supabase = Supabase.instance.client;
  final TextEditingController _vibeController = TextEditingController();
  final FocusNode _vibeFocusNode = FocusNode();
  bool _isLoading = false;
  Map<String, dynamic>? _currentUser; // To store current user data for display

  final List<String> _vibeHints = [
    'Weekend plans?',
    'What\'s on your mind?',
    'Feeling good, feeling great!',
    'Current mood...',
    'Share your thoughts!',
    'What\'s your vibe today?',
    'Tell us something fun!',
    'Life updates?',
    'Any exciting news?',
    'Just chilling...',
    'Vibe check!',
    'What are you listening to?',
    'Watching anything good?',
    'Cooking something delicious?',
    'Exploring new places?',
  ];

  late String _currentHintText;

  @override
  void initState() {
    super.initState();
    _fetchCurrentUser();

    // If an initial vibe is provided, populate the TextField with its content
    if (widget.initialVibe != null && widget.initialVibe!['content'] != null) {
      _vibeController.text = widget.initialVibe!['content'] as String;
    }

    _currentHintText = _vibeHints[Random().nextInt(_vibeHints.length)];

    Future.delayed(const Duration(milliseconds: 100), () {
      if (_vibeFocusNode.canRequestFocus) {
        _vibeFocusNode.requestFocus();
      }
    });
  }

  Future<void> _fetchCurrentUser() async {
    try {
      final userRes =
          await supabase
              .from('users')
              .select('display_name, profile_url')
              .eq('id', widget.userId)
              .single();
      setState(() {
        _currentUser = userRes;
      });
    } catch (e) {
      debugPrint("Error fetching current user for VibeCreationPage: $e");
    }
  }

  Future<void> _shareVibe() async {
    if (_vibeController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Vibe cannot be empty!',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    _vibeFocusNode.unfocus();

    setState(() {
      _isLoading = true;
    });

    try {
      // Always delete existing vibe first to ensure only one active vibe per user
      await supabase.from('vibes').delete().eq('user_id', widget.userId);

      final DateTime now = DateTime.now().toUtc();
      final DateTime expiresAt = now.add(const Duration(hours: 24));

      await supabase.from('vibes').insert({
        'user_id': widget.userId,
        'content': _vibeController.text.trim(),
        'expires_at': expiresAt.toIso8601String(),
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Vibe shared successfully!',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.primary,
        ),
      );
      Navigator.pop(context, true); // Signal HomePage to refresh
    } catch (e, stackTrace) {
      debugPrint('Error sharing vibe: $e');
      debugPrint('Stack trace: $stackTrace');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to share vibe: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  // New function to delete the current vibe
  Future<void> _deleteVibe() async {
    // Show a confirmation dialog before deleting
    final bool? confirmDelete = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: AppColors.surface, // Apply app theme color
          title: const Text(
            'Delete Vibe?',
            style: TextStyle(color: AppColors.textPrimary),
          ),
          content: const Text(
            'Are you sure you want to delete your current vibe? This action cannot be undone.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false), // User cancels
              child: const Text(
                'Cancel',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true), // User confirms
              child: const Text(
                'Delete',
                style: TextStyle(color: AppColors.error),
              ),
            ),
          ],
        );
      },
    );

    if (confirmDelete != true) {
      return; // If user cancelled, do nothing
    }

    setState(() {
      _isLoading = true;
    });

    try {
      await supabase
          .from('vibes')
          .delete()
          .eq('user_id', widget.userId); // Delete vibe for the current user

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Vibe deleted successfully!',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.primary,
        ),
      );
      Navigator.pop(
        context,
        true,
      ); // Pop with true to refresh HomePage and show prompt
    } catch (e, stackTrace) {
      debugPrint('Error deleting vibe: $e');
      debugPrint('Stack trace: $stackTrace');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to delete vibe: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _vibeController.dispose();
    _vibeFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String userDisplayName =
        _currentUser?['display_name'] as String? ?? '';
    final String userProfileUrl = _currentUser?['profile_url'] as String? ?? '';
    final bool hasInitialVibe =
        widget.initialVibe != null; // Check if there's an existing vibe

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          Column(
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 40.0, left: 16.0),
                  child: IconButton(
                    icon: const Icon(
                      Icons.close,
                      color: AppColors.textPrimary,
                      size: 30,
                    ),
                    onPressed: () {
                      Navigator.pop(
                        context,
                        false,
                      ); // Pop with false if not deleting/sharing
                    },
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      width: MediaQuery.of(context).size.width * 0.7,
                      child: TextField(
                        controller: _vibeController,
                        focusNode: _vibeFocusNode,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 18,
                        ),
                        decoration: InputDecoration(
                          hintText: _currentHintText,
                          hintStyle: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textAlign: TextAlign.center,
                        cursorColor: AppColors.secondary,
                      ),
                    ),
                    const SizedBox(height: 20),
                    CircleAvatar(
                      radius: 40,
                      backgroundColor: AppColors.accent,
                      backgroundImage:
                          userProfileUrl.isNotEmpty
                              ? NetworkImage(userProfileUrl)
                              : null,
                      child:
                          userProfileUrl.isEmpty
                              ? Text(
                                userDisplayName.isNotEmpty
                                    ? userDisplayName[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                  fontSize: 30,
                                  color: AppColors.textPrimary,
                                ),
                              )
                              : null,
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
              // Bottom section (Delete Vibe button or Followers you follow back, and Share button)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 16.0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Conditional "Delete Vibe" button
                    if (hasInitialVibe) // Only show if there's an existing vibe
                      TextButton(
                        onPressed: _isLoading ? null : _deleteVibe,
                        style: TextButton.styleFrom(
                          foregroundColor:
                              AppColors.error, // Red color for delete
                        ),
                        child: const Text(
                          'Delete Vibe',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      )
                    else
                      const Text(
                        'Followers you follow back', // Only show if no initial vibe
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 16,
                        ),
                      ),
                    ElevatedButton(
                      onPressed: _isLoading ? null : _shareVibe,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 25,
                          vertical: 10,
                        ),
                      ),
                      child:
                          _isLoading
                              ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2,
                                ),
                              )
                              : const Text(
                                'Share',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: MediaQuery.of(context).viewInsets.bottom),
            ],
          ),
        ],
      ),
    );
  }
}
