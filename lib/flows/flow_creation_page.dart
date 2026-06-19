import 'dart:io';
import 'package:flutter/material.dart';
import 'package:getintouch/main.dart'; // For AppColors
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

class FlowCreationPage extends StatefulWidget {
  const FlowCreationPage({super.key});

  @override
  State<FlowCreationPage> createState() => _FlowCreationPageState();
}

class _FlowCreationPageState extends State<FlowCreationPage> {
  final TextEditingController _captionController = TextEditingController();
  File? _selectedVideo;
  VideoPlayerController? _videoPlayerController;
  bool _isUploading = false;
  String? _videoUrl;

  Future<void> _pickVideo() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickVideo(source: ImageSource.gallery);

    if (pickedFile != null) {
      _selectedVideo = File(pickedFile.path);
      // Setup preview
      _videoPlayerController?.dispose();
      _videoPlayerController = VideoPlayerController.file(_selectedVideo!)
        ..initialize().then((_) {
          setState(() {});
        });
      setState(() {});
    }
  }

  Future<void> _createFlow() async {
    setState(() {
      _isUploading = true;
    });

    try {
      if (_selectedVideo == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please select a video first.')),
        );
        setState(() {
          _isUploading = false;
        });
        return;
      }

      final userId = Supabase.instance.client.auth.currentUser!.id;
      final filePath = 'flows/$userId/${DateTime.now().toIso8601String()}.mp4';

      final bytes = await _selectedVideo!.readAsBytes();
      await Supabase.instance.client.storage
          .from('flows')
          .uploadBinary(
            filePath,
            bytes,
            fileOptions: FileOptions(contentType: 'video/mp4'),
          );

      final videoUrl = Supabase.instance.client.storage
          .from('flows')
          .getPublicUrl(filePath);

      await Supabase.instance.client.from('flows').insert({
        'user_id': userId,
        'video_url': videoUrl,
        'caption': _captionController.text,
        'is_public': true,
      });

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error creating flow: $e')));
    } finally {
      setState(() {
        _isUploading = false;
      });
    }
  }

  @override
  void dispose() {
    _captionController.dispose();
    _videoPlayerController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        title: const Text('Create Flow', style: TextStyle(color: Colors.white)),
        centerTitle: true,
        elevation: 0,
      ),
      backgroundColor: AppColors.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Video Upload Section with 9:16 frame
            GestureDetector(
              onTap: _isUploading ? null : _pickVideo,
              child: Container(
                width: 270,
                height: 480,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color:
                        _selectedVideo == null
                            ? AppColors.accent
                            : AppColors.secondary,
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.04),
                      blurRadius: 8,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child:
                    _isUploading
                        ? const Center(
                          child: CircularProgressIndicator(
                            color: AppColors.secondary,
                          ),
                        )
                        : _selectedVideo == null
                        ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.cloud_upload,
                              size: 60,
                              color: AppColors.accent,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Tap to select a video',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 18,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        )
                        : Stack(
                          alignment: Alignment.center,
                          children: [
                            if (_videoPlayerController != null &&
                                _videoPlayerController!.value.isInitialized)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: AspectRatio(
                                  aspectRatio: 9 / 16,
                                  child: VideoPlayer(_videoPlayerController!),
                                ),
                              ),
                            if (_videoPlayerController != null &&
                                _videoPlayerController!.value.isInitialized)
                              Positioned(
                                top: 12,
                                right: 12,
                                child: IconButton(
                                  icon: Icon(
                                    _videoPlayerController!.value.isPlaying
                                        ? Icons.pause_circle_filled
                                        : Icons.play_circle_fill,
                                    color: Colors.white,
                                    size: 36,
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      if (_videoPlayerController!
                                          .value
                                          .isPlaying) {
                                        _videoPlayerController!.pause();
                                      } else {
                                        _videoPlayerController!.play();
                                      }
                                    });
                                  },
                                ),
                              ),
                          ],
                        ),
              ),
            ),
            const SizedBox(height: 24),

            // Caption Text Field
            TextFormField(
              controller: _captionController,
              style: const TextStyle(color: AppColors.textPrimary),
              maxLines: 3,
              decoration: InputDecoration(
                hintText: 'Write a caption...',
                hintStyle: const TextStyle(color: AppColors.textSecondary),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                fillColor: AppColors.surface,
                contentPadding: const EdgeInsets.all(18),
              ),
            ),
            const SizedBox(height: 32),

            // Create Flow Button
            ElevatedButton.icon(
              onPressed:
                  _isUploading || _selectedVideo == null ? null : _createFlow,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.secondary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                textStyle: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                elevation: 2,
              ),
              icon: const Icon(Icons.send),
              label:
                  _isUploading
                      ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                      : const Text('Create Flow'),
            ),
          ],
        ),
      ),
    );
  }
}
