import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:getintouch/main.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MomentViewer extends StatefulWidget {
  final List<dynamic> moments;
  final int initialIndex;

  const MomentViewer({
    super.key,
    required this.moments,
    required this.initialIndex,
  });

  @override
  State<MomentViewer> createState() => _MomentViewerState();
}

class _MomentViewerState extends State<MomentViewer> {
  late int _currentIndex;
  VideoPlayerController? _videoController;
  final String? _currentUserId = Supabase.instance.client.auth.currentUser?.id;
  List<dynamic> _viewers = [];
  final bool _showViewers = false;
  bool _loadingViewers = false;
  final TextEditingController _messageController = TextEditingController();
  bool _sendingMessage = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _markMomentAsViewed(widget.moments[_currentIndex]['id'].toString());
    _initMedia();
  }

  void _initMedia() {
    _videoController?.dispose();
    final moment = widget.moments[_currentIndex];
    final mediaUrl = moment['media_url'] ?? '';
    if (mediaUrl.endsWith('.mp4') || mediaUrl.endsWith('.mov')) {
      _videoController = VideoPlayerController.networkUrl(Uri.parse(mediaUrl))
        ..initialize().then((_) {
          setState(() {});
          _videoController?.play();
        });
    } else {
      _videoController = null;
    }
  }

  void _nextMoment() {
    if (_currentIndex < widget.moments.length - 1) {
      setState(() {
        _currentIndex++;
        _markMomentAsViewed(widget.moments[_currentIndex]['id'].toString());
        _initMedia();
      });
    } else {
      Navigator.pop(context);
    }
  }

  void _prevMoment() {
    if (_currentIndex > 0) {
      setState(() {
        _currentIndex--;
        _markMomentAsViewed(widget.moments[_currentIndex]['id'].toString());
        _initMedia();
      });
    }
  }

  Future<void> _markMomentAsViewed(String momentId) async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;

    final existing =
        await Supabase.instance.client
            .from('moment_views')
            .select('id')
            .eq('moment_id', momentId)
            .eq('user_id', userId)
            .maybeSingle();

    if (existing == null) {
      await Supabase.instance.client.from('moment_views').insert({
        'moment_id': momentId,
        'user_id': userId,
        'viewed_at': DateTime.now().toIso8601String(),
      });
    }
  }

  Future<void> _fetchViewers() async {
    setState(() {
      _loadingViewers = true;
    });
    final moment = widget.moments[_currentIndex];
    final momentId = moment['id'];
    try {
      final response = await Supabase.instance.client
          .from('moment_views')
          .select('user_id, users(display_name, profile_url)')
          .eq('moment_id', momentId);
      setState(() {
        _viewers = response as List<dynamic>;
        _loadingViewers = false;
      });
    } catch (e) {
      setState(() {
        _loadingViewers = false;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to load viewers')));
    }
  }

  void _showViewersModal() async {
    await _fetchViewers();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) {
        final moment = widget.moments[_currentIndex];
        return SizedBox(
          height: 400,
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                "Viewers",
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child:
                    _loadingViewers
                        ? const Center(child: CircularProgressIndicator())
                        : _viewers.isEmpty
                        ? const Center(child: Text("No viewers yet"))
                        : ListView.builder(
                          itemCount: _viewers.length,
                          itemBuilder: (context, idx) {
                            final viewer = _viewers[idx];
                            final user = viewer['users'] ?? {};
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundImage:
                                    (user['profile_url'] ?? '').isNotEmpty
                                        ? NetworkImage(user['profile_url'])
                                        : const AssetImage(
                                              'assets/default_profile_pic.png',
                                            )
                                            as ImageProvider,
                              ),
                              title: Text(user['display_name'] ?? 'Unknown'),
                            );
                          },
                        ),
              ),
              const Divider(),
              TextButton.icon(
                onPressed: () async {
                  final moment = widget.moments[_currentIndex];
                  final momentId = moment['id'];
                  // Delete moment
                  await Supabase.instance.client
                      .from('moments')
                      .delete()
                      .eq('id', momentId);
                  Navigator.pop(context); // Close modal
                  Navigator.pop(context, true); // Close viewer
                },
                icon: const Icon(Icons.delete, color: Colors.red),
                label: const Text(
                  "Delete Moment",
                  style: TextStyle(color: Colors.red),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  Future<String?> _getOrCreateChat(String otherUserId) async {
    final supabase = Supabase.instance.client;
    // Try to find existing direct chat
    final chats = await supabase
        .from('chats')
        .select('id, is_group, chat_participants(user_id)')
        .eq('is_group', false);

    for (final chat in chats) {
      final participants =
          (chat['chat_participants'] as List)
              .map((p) => p['user_id'] as String)
              .toList();
      if (participants.length == 2 &&
          participants.contains(_currentUserId) &&
          participants.contains(otherUserId)) {
        return chat['id'] as String;
      }
    }

    // If not found, create new chat and participants
    final chatInsert =
        await supabase
            .from('chats')
            .insert({'is_group': false})
            .select()
            .single();
    final chatId = chatInsert['id'] as String;
    await supabase.from('chat_participants').insert([
      {'chat_id': chatId, 'user_id': _currentUserId},
      {'chat_id': chatId, 'user_id': otherUserId},
    ]);
    return chatId;
  }

  @override
  void dispose() {
    _videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final moment = widget.moments[_currentIndex];
    final user = moment['users'] as Map<String, dynamic>?;
    final String userId = user?['id'] ?? moment['user_id'];
    final String userName = user?['display_name'] ?? 'Unknown';
    final String userProfileUrl = user?['profile_url'] ?? '';
    final String caption = moment['caption'] ?? '';
    final String mediaUrl = moment['media_url'] ?? '';
    final DateTime createdAt = DateTime.parse(moment['created_at']);
    final String timeAgo = _formatTimeAgo(createdAt);

    final bool isMyMoment = userId == _currentUserId;

    return GestureDetector(
      onTapUp: (details) {
        final width = MediaQuery.of(context).size.width;
        if (details.localPosition.dx < width / 3) {
          _prevMoment();
        } else {
          _nextMoment();
        }
      },
      onVerticalDragEnd: (details) {
        if (isMyMoment &&
            details.primaryVelocity != null &&
            details.primaryVelocity! < 0) {
          // Slide up to show viewers
          _showViewersModal();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Center(
              child:
                  mediaUrl.endsWith('.mp4') || mediaUrl.endsWith('.mov')
                      ? (_videoController != null &&
                              _videoController!.value.isInitialized
                          ? AspectRatio(
                            aspectRatio: _videoController!.value.aspectRatio,
                            child: VideoPlayer(_videoController!),
                          )
                          : const CircularProgressIndicator(
                            color: AppColors.secondary,
                          ))
                      : Image.network(
                        mediaUrl,
                        fit: BoxFit.contain,
                        width: double.infinity,
                        height: double.infinity,
                        loadingBuilder: (context, child, loadingProgress) {
                          if (loadingProgress == null) return child;
                          return Center(
                            child: CircularProgressIndicator(
                              value:
                                  loadingProgress.expectedTotalBytes != null
                                      ? loadingProgress.cumulativeBytesLoaded /
                                          loadingProgress.expectedTotalBytes!
                                      : null,
                              color: AppColors.secondary,
                            ),
                          );
                        },
                        errorBuilder:
                            (context, error, stackTrace) => const Icon(
                              Icons.broken_image,
                              color: Colors.white,
                              size: 80,
                            ),
                      ),
            ),
            // Top bar
            Positioned(
              top: 40,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundImage:
                        userProfileUrl.isNotEmpty
                            ? NetworkImage(userProfileUrl)
                            : const AssetImage('assets/default_profile_pic.png')
                                as ImageProvider,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      userName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Text(
                    timeAgo,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            // Bottom section
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child:
                  isMyMoment
                      ? FutureBuilder(
                        future: Supabase.instance.client
                            .from('moment_views')
                            .select('id')
                            .eq('moment_id', moment['id']),
                        builder: (context, snapshot) {
                          int views = 0;
                          if (snapshot.hasData && snapshot.data is List) {
                            views = (snapshot.data as List).length;
                          }
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 18,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Colors.black.withOpacity(0.7),
                                  Colors.transparent,
                                ],
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.remove_red_eye,
                                  color: Colors.white70,
                                  size: 20,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  "$views views",
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                const Text(
                                  "(Swipe up for viewers)",
                                  style: TextStyle(
                                    color: Colors.white54,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      )
                      : Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 18,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.black.withOpacity(0.7),
                              Colors.transparent,
                            ],
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (caption.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8.0),
                                child: Text(
                                  caption,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            // Message bar for sending message to moment owner
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _messageController,
                                    style: const TextStyle(color: Colors.white),
                                    decoration: const InputDecoration(
                                      hintText: "Send a message...",
                                      hintStyle: TextStyle(
                                        color: Colors.white70,
                                      ),
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon:
                                      _sendingMessage
                                          ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                          : const Icon(
                                            Icons.send,
                                            color: Colors.white,
                                          ),
                                  onPressed:
                                      _sendingMessage
                                          ? null
                                          : () async {
                                            final text =
                                                _messageController.text.trim();
                                            if (text.isEmpty) return;
                                            setState(
                                              () => _sendingMessage = true,
                                            );
                                            final moment =
                                                widget.moments[_currentIndex];
                                            final user =
                                                moment['users']
                                                    as Map<String, dynamic>?;
                                            final String otherUserId =
                                                user?['id'] ??
                                                moment['user_id'];
                                            final chatId =
                                                await _getOrCreateChat(
                                                  otherUserId,
                                                );
                                            if (chatId != null) {
                                              await Supabase.instance.client
                                                  .from('messages')
                                                  .insert({
                                                    'chat_id': chatId,
                                                    'sender_id': _currentUserId,
                                                    'content':
                                                        'Reply to your moment ("$caption"): $text',
                                                    'type': 'text',
                                                    'timestamp':
                                                        DateTime.now()
                                                            .toIso8601String(),
                                                    'seen_by': [_currentUserId],
                                                  });
                                              _messageController.clear();
                                              setState(
                                                () => _sendingMessage = false,
                                              );
                                              if (mounted) {
                                                ScaffoldMessenger.of(
                                                  context,
                                                ).showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Reply sent!',
                                                    ),
                                                  ),
                                                );
                                              }
                                            } else {
                                              setState(
                                                () => _sendingMessage = false,
                                              );
                                              ScaffoldMessenger.of(
                                                context,
                                              ).showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Failed to send message.',
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTimeAgo(DateTime dateTime) {
    final now = DateTime.now();
    final diff = now.difference(dateTime);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
