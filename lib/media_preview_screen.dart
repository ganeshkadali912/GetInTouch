// lib/media_preview_screen.dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

class MediaPreviewScreen extends StatefulWidget {
  final String filePath;
  final String mediaType; // 'image' or 'video'

  const MediaPreviewScreen({
    super.key,
    required this.filePath,
    required this.mediaType,
  });

  @override
  State<MediaPreviewScreen> createState() => _MediaPreviewScreenState();
}

class _MediaPreviewScreenState extends State<MediaPreviewScreen> {
  VideoPlayerController? _videoPlayerController;

  @override
  void initState() {
    super.initState();
    if (widget.mediaType == 'video') {
      _videoPlayerController = VideoPlayerController.file(File(widget.filePath))
        ..initialize().then((_) {
          setState(() {});
          _videoPlayerController?.play();
        });
    }
  }

  @override
  void dispose() {
    _videoPlayerController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('Preview', style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () {
              Navigator.pop(context, false); // Indicate cancellation
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          Center(
            child: widget.mediaType == 'image'
                ? Image.file(File(widget.filePath))
                : _videoPlayerController != null &&
                        _videoPlayerController!.value.isInitialized
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AspectRatio(
                            aspectRatio: _videoPlayerController!.value.aspectRatio,
                            child: VideoPlayer(_videoPlayerController!),
                          ),
                          VideoProgressIndicator(_videoPlayerController!,
                              allowScrubbing: true, colors: const VideoProgressColors(
                                  playedColor: Colors.blue,
                                  bufferedColor: Colors.lightBlueAccent,
                                  backgroundColor: Colors.grey,
                                )),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                icon: Icon(
                                  _videoPlayerController!.value.isPlaying ? Icons.pause : Icons.play_arrow,
                                  color: Colors.white,
                                ),
                                onPressed: () {
                                  setState(() {
                                    _videoPlayerController!.value.isPlaying
                                        ? _videoPlayerController!.pause()
                                        : _videoPlayerController!.play();
                                  });
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.replay_10, color: Colors.white),
                                onPressed: () {
                                  _videoPlayerController!.seekTo(
                                      _videoPlayerController!.value.position -
                                          const Duration(seconds: 10));
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.forward_10, color: Colors.white),
                                onPressed: () {
                                  _videoPlayerController!.seekTo(
                                      _videoPlayerController!.value.position +
                                          const Duration(seconds: 10));
                                },
                              ),
                            ],
                          )
                        ],
                      )
                    : const CircularProgressIndicator(color: Colors.white),
          ),
          Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: FloatingActionButton(
                onPressed: () {
                  Navigator.pop(context, true); // Indicate sending
                },
                backgroundColor: Colors.blue, // Use your AppColors.primary if imported
                child: const Icon(Icons.send, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
