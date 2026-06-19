// lib/screens/create_moment_screen.dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:getintouch/main.dart'; // For AppColors
import 'package:uuid/uuid.dart'; // For unique filenames
import 'package:video_player/video_player.dart';

final supabase = Supabase.instance.client;
const uuid = Uuid();

class CreateMomentScreen extends StatefulWidget {
  const CreateMomentScreen({super.key});

  @override
  State<CreateMomentScreen> createState() => _CreateMomentScreenState();
}

class _CreateMomentScreenState extends State<CreateMomentScreen> {
  XFile? _mediaFile;
  final TextEditingController _captionController = TextEditingController();
  bool _isPublic = true;
  bool _isLoading = false;
  String? _currentUserId;

  @override
  void initState() {
    super.initState();
    _currentUserId = supabase.auth.currentUser?.id;
    if (_currentUserId == null) {
      // User not logged in, handle this case (e.g., pop screen, show error)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You must be logged in to create a moment.')),
        );
        Navigator.of(context).pop();
      });
    }
  }

  Future<void> _pickMedia() async {
    final ImagePicker picker = ImagePicker();
    final XFile? file = await picker.pickMedia(); // Allows picking image or video

    setState(() {
      _mediaFile = file;
    });
  }

  Future<void> _createMoment() async {
    if (_currentUserId == null || _mediaFile == null || _isLoading) return;

    setState(() {
      _isLoading = true;
    });

    try {
      final String fileExtension = _mediaFile!.path.split('.').last;
      final String fileName = '${uuid.v4()}.$fileExtension';
      final String storagePath = 'moments/$_currentUserId/$fileName'; // Path in Supabase Storage

      // 1. Upload media to Supabase Storage
      final response = await supabase.storage.from('moments').upload(
            storagePath,
            File(_mediaFile!.path),
            fileOptions: const FileOptions(cacheControl: '3600', upsert: false),
          );

      final String publicUrl = supabase.storage.from('moments').getPublicUrl(storagePath);

      // 2. Insert moment data into 'moments' table
      // Moments expire after 24 hours by default
      final DateTime now = DateTime.now().toUtc();
      final DateTime expiresAt = now.add(const Duration(hours: 24));

      await supabase.from('moments').insert({
        'user_id': _currentUserId,
        'caption': _captionController.text.trim(),
        'media_url': publicUrl,
        'is_public': _isPublic,
        'created_at': now.toIso8601String(),
        'expires_at': expiresAt.toIso8601String(),
        // 'filter': null, // You can add logic for 'filter' if needed
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Moment created successfully!')),
        );
        Navigator.of(context).pop(true); // Pop with true to indicate success
      }
    } on StorageException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error uploading media: ${e.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error creating moment: $e')),
        );
      }
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text(
          "Create Moment",
          style: TextStyle(color: Colors.white),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_mediaFile == null)
              Container(
                height: 200,
                color: AppColors.surface,
                child: Center(
                  child: IconButton(
                    icon: const Icon(Icons.add_a_photo, size: 50, color: AppColors.accent),
                    onPressed: _pickMedia,
                  ),
                ),
              )
            else if (_mediaFile!.path.endsWith('.mp4') || _mediaFile!.path.endsWith('.mov'))
              AspectRatio(
                aspectRatio: 16 / 9,
                child: FutureBuilder(
                  future: _initializeVideoPlayer(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.done) {
                      return VideoPlayer(snapshot.data as VideoPlayerController);
                    } else {
                      return const Center(child: CircularProgressIndicator());
                    }
                  },
                ),
              )
            else
              Image.file(
                File(_mediaFile!.path),
                height: 200,
                fit: BoxFit.cover,
              ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _pickMedia,
              icon: const Icon(Icons.collections_bookmark, color: Colors.white),
              label: const Text('Change Media', style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _captionController,
              decoration: InputDecoration(
                labelText: 'Caption (optional)',
                labelStyle: const TextStyle(color: AppColors.textSecondary),
                hintStyle: const TextStyle(color: AppColors.textSecondary),
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10.0),
                  borderSide: BorderSide.none,
                ),
              ),
              style: const TextStyle(color: AppColors.textPrimary),
              maxLines: 3,
              minLines: 1,
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Public Moment',
                  style: TextStyle(color: AppColors.textPrimary, fontSize: 16),
                ),
                Switch(
                  value: _isPublic,
                  onChanged: (value) {
                    setState(() {
                      _isPublic = value;
                    });
                  },
                  activeColor: AppColors.secondary,
                  inactiveThumbColor: AppColors.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 24),
            _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppColors.secondary))
                : ElevatedButton(
                    onPressed: _mediaFile != null ? _createMoment : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.secondary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Post Moment',
                      style: TextStyle(fontSize: 18, color: Colors.white),
                    ),
                  ),
          ],
        ),
      ),
    );
  }

  // Helper to initialize video player for preview
  Future<VideoPlayerController> _initializeVideoPlayer() async {
    final controller = VideoPlayerController.file(File(_mediaFile!.path));
    await controller.initialize();
    controller.setLooping(true); // Loop for preview
    controller.play();
    return controller;
  }
}