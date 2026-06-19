import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // For Clipboard
import 'package:flutter/scheduler.dart';
import 'package:getintouch/create_group_page.dart';
import 'package:getintouch/user_profile.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:just_audio/just_audio.dart';
import 'main.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;

const String _defaultProfileImageAsset = 'assets/default_profile_pic.png';

class ChatPage extends StatefulWidget {
  final String chatId;
  final String otherUserName;
  final String? otherUserProfileUrl;
  final bool isGroupChat;

  const ChatPage({
    super.key,
    required this.chatId,
    required this.otherUserName,
    this.otherUserProfileUrl,
    this.isGroupChat = false,
  });

  @override
  _ChatPageState createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage>
    with AutomaticKeepAliveClientMixin {
  final supabase = Supabase.instance.client;
  final TextEditingController _messageController = TextEditingController();
  List<Map<String, dynamic>> _messages = [];
  late final Stream<List<Map<String, dynamic>>> _messagesStream;
  String? _currentUserId;
  Map<String, Map<String, dynamic>> _groupParticipants = {};

  final ImagePicker _picker = ImagePicker();
  final AudioRecorder _audioRecorder = AudioRecorder();
  String? _audioPath;
  bool _isRecording = false;

  bool _showEmojiPicker = false;
  final FocusNode _messageFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  bool _isInitialLoadComplete = false;
  bool _isLoadingMessages = true;

  String? _otherUserStatus;
  Timer? _typingTimer;
  bool _isTypingLocally = false;

  XFile? _selectedMediaFile;
  String? _selectedMediaType;

  Map<String, dynamic>? _replyingToMessage;

  StreamSubscription<List<Map<String, dynamic>>>? _messagesSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _otherUserStatusSubscription;

  bool _isUploadingMedia = false;

  // For audio playback
  AudioPlayer? _audioPlayer;
  final bool _isPlayingAudio = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _currentUserId = supabase.auth.currentUser?.id;

    // Load cached messages first for instant UI
    _loadCachedMessages();

    // If user is not logged in, show message and return
    if (_currentUserId == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You must be logged in to view chats.')),
        );
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) Navigator.pop(context);
        });
      });
      return;
    }

    if (widget.isGroupChat) {
      _fetchGroupParticipants();
    }

    _messagesStream = supabase
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('chat_id', widget.chatId)
        .order('timestamp', ascending: true)
        .map((maps) => maps.map((map) => map).toList());

    _messagesSubscription = _messagesStream.listen(
      (data) {
        if (!mounted) return;
        data.sort(
          (a, b) =>
              (a['timestamp'] as String).compareTo(b['timestamp'] as String),
        );

        final bool wasAtBottom =
            _scrollController.hasClients &&
            _scrollController.position.pixels >=
                _scrollController.position.maxScrollExtent - 100;

        setState(() {
          _messages = data;
          _isLoadingMessages = false;
        });
        _cacheMessages(); // Cache messages after fetching

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_scrollController.hasClients &&
              (!_isInitialLoadComplete || wasAtBottom)) {
            _scrollController.jumpTo(
              _scrollController.position.maxScrollExtent,
            );
            _isInitialLoadComplete = true;
          }
        });

        _markMessagesAsSeen();

        for (final message in data) {
          final type = message['type'] as String? ?? 'text';
          final mediaUrl = message['media_url'] as String?;
          if (type != 'text' && mediaUrl != null && mediaUrl.isNotEmpty) {
            final fileName = mediaUrl.split('/').last;
            _saveMediaToLocal(mediaUrl, fileName);
          }
        }
      },
      onError: (error) {
        debugPrint("Error fetching messages stream: $error");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Failed to load messages in real-time.'),
            ),
          );
          setState(() {
            _isLoadingMessages = false;
          });
        }
      },
    );

    _messageFocusNode.addListener(() {
      if (!mounted) return;
      if (_messageFocusNode.hasFocus && _showEmojiPicker) {
        setState(() {
          _showEmojiPicker = false;
        });
      }
    });

    _messageController.addListener(() {
      _handleTypingStatus();
      if (mounted) setState(() {});
    });

    if (!widget.isGroupChat) {
      _listenToOtherUserStatus();
    } else {
      _otherUserStatus = null;
    }
  }

  @override
  void dispose() {
    _messagesSubscription?.cancel();
    _otherUserStatusSubscription?.cancel();
    _messageController.dispose();
    _audioRecorder.dispose();
    _messageFocusNode.dispose();
    _scrollController.dispose();
    _typingTimer?.cancel();
    _audioPlayer?.dispose();
    if (_currentUserId != null) {
      _setTypingStatus(false);
    }
    super.dispose();
  }

  Future<void> _fetchGroupParticipants() async {
    try {
      final response = await supabase
          .from('chat_participants')
          .select('user_id, users(id, display_name, profile_url)')
          .eq('chat_id', widget.chatId);

      final List<dynamic> participantsData = response as List<dynamic>? ?? [];
      final Map<String, Map<String, dynamic>> tempParticipants = {};

      for (var participant in participantsData) {
        final userId = participant['user_id'] as String;
        final userDetails = participant['users'] as Map<String, dynamic>?;
        if (userDetails != null) {
          tempParticipants[userId] = {
            'id': userDetails['id'],
            'display_name': userDetails['display_name'],
            'profile_url': userDetails['profile_url'],
          };
        }
      }
      if (mounted) {
        setState(() {
          _groupParticipants = tempParticipants;
          debugPrint('Fetched group participants: $_groupParticipants');
        });
      }
    } catch (e, st) {
      debugPrint('Error fetching group participants: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to load group participants.')),
        );
      }
    }
  }

  void _handleTypingStatus() {
    final bool isCurrentlyTyping = _messageController.text.isNotEmpty;
    if (_isTypingLocally != isCurrentlyTyping) {
      _isTypingLocally = isCurrentlyTyping;
      _setTypingStatus(isCurrentlyTyping);
    }

    _typingTimer?.cancel();
    if (isCurrentlyTyping) {
      _typingTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && _isTypingLocally) {
          _isTypingLocally = false;
          _setTypingStatus(false);
        }
      });
    }
  }

  Future<void> _setTypingStatus(bool isTyping) async {
    if (_currentUserId == null) return;
    try {
      await supabase
          .from('users')
          .update({
            'is_typing': isTyping,
            'last_active_at': DateTime.now().toIso8601String(),
          })
          .eq('id', _currentUserId!);
    } catch (e, st) {
      debugPrint('Error updating typing status: $e\n$st');
    }
  }

  void _listenToOtherUserStatus() {
    _otherUserStatusSubscription = supabase
        .from('users')
        .stream(primaryKey: ['id'])
        .order('id', ascending: true)
        .listen((data) {
          if (!mounted) return;
          final otherUserProfile = data.firstWhere(
            (profile) =>
                (profile['display_name'] as String?) == widget.otherUserName ||
                (profile['id'] as String?) != _currentUserId,
            orElse: () => {},
          );

          if (otherUserProfile.isNotEmpty) {
            final bool isTyping =
                otherUserProfile['is_typing'] as bool? ?? false;
            final String? lastActive =
                otherUserProfile['last_active_at'] as String?;
            String statusText = '';
            if (isTyping) {
              statusText = 'typing...';
            } else if (lastActive != null) {
              final lastActiveTime = DateTime.parse(lastActive);
              final now = DateTime.now();
              final difference = now.difference(lastActiveTime);
              if (difference.inMinutes < 1) {
                statusText = 'online';
              } else if (difference.inHours < 24 &&
                  now.day == lastActiveTime.day) {
                statusText =
                    'last seen today at ${DateFormat('jm').format(lastActiveTime)}';
              } else if (difference.inHours < 48 &&
                  now.day - lastActiveTime.day == 1) {
                statusText =
                    'last seen yesterday at ${DateFormat('jm').format(lastActiveTime)}';
              } else {
                statusText =
                    'last seen ${DateFormat('d MMM at jm').format(lastActiveTime)}';
              }
            }
            setState(() {
              _otherUserStatus = statusText;
            });
          }
        });
  }

  Future<void> _deleteMessage(String messageId) async {
    try {
      await supabase.from('messages').delete().eq('id', messageId);
      setState(() {
        _messages.removeWhere((msg) => msg['id'] == messageId);
      });
      _cacheMessages(); // update cache
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Message deleted.')));
    } catch (e, st) {
      debugPrint('Error deleting message: $e\n$st');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to delete message.')),
      );
    }
  }

  Future<void> _sendMessage({String type = 'text', String? mediaUrl}) async {
    final text = _messageController.text.trim();
    if ((text.isEmpty && mediaUrl == null && type == 'text') ||
        _currentUserId == null) {
      return;
    }
    _isTypingLocally = false;
    _setTypingStatus(false);

    _messageController.clear();
    if (mounted) {
      setState(() {
        _showEmojiPicker = false;
        _selectedMediaFile = null;
        _selectedMediaType = null;
      });
    }
    _messageFocusNode.unfocus();

    String? replyToMessageId;
    if (_replyingToMessage != null) {
      replyToMessageId = _replyingToMessage!['id'] as String;
      if (mounted) {
        setState(() {
          _replyingToMessage = null;
        });
      }
    }

    try {
      final Map<String, dynamic> messageData = {
        'chat_id': widget.chatId,
        'sender_id': _currentUserId,
        'type': type,
        'timestamp': DateTime.now().toIso8601String(),
        'reply_to': replyToMessageId,
        'seen_by': [_currentUserId],
      };

      if (type == 'text') {
        messageData['content'] = text;
      } else if (['image', 'video', 'audio', 'document'].contains(type)) {
        messageData['media_url'] = mediaUrl;
        messageData['content'] = text;
      }

      await supabase.from('messages').insert(messageData);
      _cacheMessages(); // <-- Add this line
    } catch (e, st) {
      debugPrint('Error sending message: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to send message.')),
        );
      }
    }
  }

  Future<void> _uploadAndSendMessage(XFile file, String type) async {
    if (_currentUserId == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('User not logged in to upload media.')),
        );
      }
      return;
    }
    setState(() {
      _isUploadingMedia = true;
    });
    try {
      final fileBytes = await file.readAsBytes();
      final fileExtension = file.path.split('.').last;
      final fileName = '${const Uuid().v4()}.$fileExtension';
      final storagePath = 'chatmedia/${widget.chatId}/$fileName';

      String contentType = '$type/$fileExtension';
      if (type == 'document') {
        if (fileExtension == 'pdf') {
          contentType = 'application/pdf';
        } else if (fileExtension == 'doc' || fileExtension == 'docx') {
          contentType = 'application/msword';
        } else if (fileExtension == 'xls' || fileExtension == 'xlsx') {
          contentType = 'application/vnd.ms-excel';
        } else if (fileExtension == 'txt') {
          contentType = 'text/plain';
        } else {
          contentType = 'application/octet-stream';
        }
      }

      await supabase.storage
          .from('chatmedia')
          .uploadBinary(
            storagePath,
            fileBytes,
            fileOptions: FileOptions(contentType: contentType, upsert: false),
          );

      final String publicUrl = supabase.storage
          .from('chatmedia')
          .getPublicUrl(storagePath);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Uploaded $type to Supabase Storage.')),
        );
      }
      await _sendMessage(type: type, mediaUrl: publicUrl);
      await _saveMediaToLocal(publicUrl, fileName);
    } catch (e, st) {
      debugPrint('Error uploading or sending media: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to send $type.')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isUploadingMedia = false;
        });
      }
    }
  }

  Future<void> _pickMediaFromCamera() async {
    var cameraStatus = await Permission.camera.request();
    var photosStatus = await Permission.photos.request();

    if (cameraStatus.isGranted && photosStatus.isGranted) {
      final XFile? media = await showModalBottomSheet<XFile?>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (BuildContext bc) {
          return Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.image, color: AppColors.primary),
                  title: const Text(
                    'Take Photo',
                    style: TextStyle(color: AppColors.textPrimary),
                  ),
                  onTap: () async {
                    Navigator.pop(
                      bc,
                      await _picker.pickImage(source: ImageSource.camera),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.videocam, color: AppColors.primary),
                  title: const Text(
                    'Record Video',
                    style: TextStyle(color: AppColors.primary),
                  ),
                  onTap: () async {
                    Navigator.pop(
                      bc,
                      await _picker.pickVideo(source: ImageSource.camera),
                    );
                  },
                ),
              ],
            ),
          );
        },
      );
      if (media != null) {
        String mediaType;
        if (media.path.endsWith('.mp4') || media.path.endsWith('.mov')) {
          mediaType = 'video';
        } else {
          mediaType = 'image';
        }
        if (mounted) {
          setState(() {
            _selectedMediaFile = media;
            _selectedMediaType = mediaType;
          });
        }
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Camera and photo library permissions are required.'),
          ),
        );
      }
    }
  }

  void _pickMediaFromGallery() async {
    var photosStatus = await Permission.photos.request();

    if (photosStatus.isGranted) {
      final XFile? media = await showModalBottomSheet<XFile?>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (BuildContext bc) {
          return Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.image, color: AppColors.primary),
                  title: const Text(
                    'Pick Image',
                    style: TextStyle(color: AppColors.textPrimary),
                  ),
                  onTap: () async {
                    Navigator.pop(
                      bc,
                      await _picker.pickImage(source: ImageSource.gallery),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.video_library,
                    color: AppColors.primary,
                  ),
                  title: const Text(
                    'Pick Video',
                    style: TextStyle(color: AppColors.textPrimary),
                  ),
                  onTap: () async {
                    Navigator.pop(
                      bc,
                      await _picker.pickVideo(source: ImageSource.gallery),
                    );
                  },
                ),
              ],
            ),
          );
        },
      );
      if (media != null) {
        String mediaType;
        if (media.path.endsWith('.mp4') || media.path.endsWith('.mov')) {
          mediaType = 'video';
        } else {
          mediaType = 'image';
        }
        if (mounted) {
          setState(() {
            _selectedMediaFile = media;
            _selectedMediaType = mediaType;
          });
        }
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Photo library permission is required to pick media.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _pickAudioFile() async {
    var audioMediaStatus = await Permission.mediaLibrary.request();

    if (audioMediaStatus.isGranted) {
      try {
        FilePickerResult? result = await FilePicker.platform.pickFiles(
          type: FileType.audio,
          allowMultiple: false,
        );
        if (result != null && result.files.single.path != null) {
          final XFile audioFile = XFile(result.files.single.path!);
          await _uploadAndSendMessage(audioFile, 'audio');
        } else {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Audio picking cancelled.')),
            );
          }
        }
      } catch (e, st) {
        debugPrint('Error picking audio file: $e\n$st');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to pick audio file.')),
          );
        }
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Permission to access media files is required to pick audio.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _pickDocumentFile() async {
    try {
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );
      if (result != null && result.files.single.path != null) {
        final XFile documentFile = XFile(result.files.single.path!);
        await _uploadAndSendMessage(documentFile, 'document');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document picking cancelled.')),
        );
      }
    } catch (e, st) {
      debugPrint('Error picking document file: $e\n$st');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to pick document file.')),
      );
    }
  }

  Future<void> _startRecording() async {
    var micStatus = await Permission.microphone.request();
    var storageStatus = await Permission.storage.request();

    if (micStatus.isGranted) {
      try {
        if (await _audioRecorder.hasPermission()) {
          final directory = await getApplicationDocumentsDirectory();
          _audioPath = '${directory.path}/${const Uuid().v4()}.m4a';
          await _audioRecorder.start(
            const RecordConfig(encoder: AudioEncoder.aacLc),
            path: _audioPath!,
          );
          if (mounted) {
            setState(() {
              _isRecording = true;
            });
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Recording audio... Release to send.'),
              ),
            );
          }
        } else {
          if (mounted) {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Failed to start recording: Permission check failed.',
                ),
              ),
            );
          }
        }
      } catch (e, st) {
        debugPrint('Error starting record: $e\n$st');
        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to start recording.')),
          );
        }
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Microphone permission is required to record audio.'),
          ),
        );
      }
    }
  }

  Future<void> _stopRecording() async {
    try {
      final path = await _audioRecorder.stop();
      if (mounted) {
        setState(() {
          _isRecording = false;
        });
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
      }
      if (path != null) {
        final File audioFile = File(path);
        final XFile xFile = XFile(audioFile.path);
        await _uploadAndSendMessage(xFile, 'audio');
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Recording cancelled or failed.')),
          );
        }
      }
    } catch (e, st) {
      debugPrint('Error stopping record: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to stop recording.')),
        );
      }
    }
  }

  void _toggleEmojiPicker() {
    if (mounted) {
      setState(() {
        _showEmojiPicker = !_showEmojiPicker;
        if (_showEmojiPicker) {
          _messageFocusNode.unfocus();
        } else {
          _messageFocusNode.requestFocus();
        }
      });
    }
  }

  // UPDATED: Fix onEmojiSelected to append a single emoji.
  void _onEmojiSelected(Category category, Emoji emoji) {
    final currentText = _messageController.text;
    final newText = '$currentText${emoji.emoji}';
    _messageController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newText.length),
    );
  }

  void _onBackspacePressed() {
    _messageController
      ..text = _messageController.text.characters.skipLast(1).toString()
      ..selection = TextSelection.fromPosition(
        TextPosition(offset: _messageController.text.length),
      );
  }

  String _formatDateHeader(DateTime date) {
    final now = toIndianTime(DateTime.now().toUtc());
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final messageDate = DateTime(date.year, date.month, date.day);
    if (messageDate == today) {
      return 'Today';
    } else if (messageDate == yesterday) {
      return 'Yesterday';
    } else if (date.year == now.year) {
      return DateFormat('d MMMM').format(date);
    } else {
      return DateFormat('d MMMMyyyy').format(date);
    }
  }

  Future<void> _markMessagesAsSeen() async {
    if (_currentUserId == null) return;
    final List<String> messageIdsToMark = [];
    for (var message in _messages) {
      final String senderId = message['sender_id'] as String;
      final List<String> seenBy =
          (message['seen_by'] as List?)?.cast<String>() ?? [];
      if (senderId != _currentUserId && !seenBy.contains(_currentUserId)) {
        messageIdsToMark.add(message['id'] as String);
      }
    }
    if (messageIdsToMark.isNotEmpty) {
      try {
        await supabase
            .from('messages')
            .update({
              'seen_by': [_currentUserId],
            })
            .inFilter('id', messageIdsToMark)
            .contains('seen_by', []);
      } catch (e, st) {
        debugPrint('Error marking messages as seen: $e\n$st');
      }
    }
  }

  Future<void> _markMessageAsSeen(String messageId) async {
    final currentUserId = supabase.auth.currentUser?.id;
    if (currentUserId == null) return;
    try {
      final message = _messages.firstWhere(
        (msg) => msg['id'] == messageId,
        orElse: () => {},
      );
      if (message.isNotEmpty) {
        final List<String> currentSeenBy =
            (message['seen_by'] as List?)?.cast<String>() ?? [];
        if (!currentSeenBy.contains(currentUserId)) {
          final List<String> updatedSeenBy = List<String>.from(currentSeenBy)
            ..add(currentUserId);
          await supabase
              .from('messages')
              .update({'seen_by': updatedSeenBy})
              .eq('id', messageId);
        }
      }
    } catch (e, st) {
      debugPrint('Error marking single message $messageId as seen: $e\n$st');
    }
  }

  Future<String?> _getOtherUserId() async {
    // For group chat, you may want to return null or handle differently
    if (widget.isGroupChat) return null;
    // Get the other user's id from chat_participants (excluding current user)
    final participants = await supabase
        .from('chat_participants')
        .select('user_id')
        .eq('chat_id', widget.chatId)
        .neq('user_id', _currentUserId!);
    if (participants.isEmpty) return null;
    return participants[0]['user_id'] as String?;
  }

  // UPDATED: First get other user’s id then query their phone number.
  Future<String?> _getOtherUserPhoneNumber() async {
    if (widget.isGroupChat) return null;
    // Get the other user's id from chat_participants
    final participants = await supabase
        .from('chat_participants')
        .select('user_id')
        .eq('chat_id', widget.chatId)
        .neq('user_id', _currentUserId!);
    if (participants.isEmpty) return null;
    final otherUserId = participants[0]['user_id'];
    // Now get the phone from users table
    final userRes =
        await supabase
            .from('users')
            .select('phone')
            .eq('id', otherUserId)
            .maybeSingle();
    return userRes?['phone'] as String?;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_currentUserId == null) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.secondary),
        ),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        leadingWidth: 100,
        leading: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () {
                Navigator.pop(context);
              },
            ),
            GestureDetector(
              onTap: () async {
                if (widget.isGroupChat) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder:
                          (context) =>
                              CreateGroupPage(existingChatId: widget.chatId),
                    ),
                  );
                } else {
                  final otherUserId = await _getOtherUserId();
                  if (otherUserId != null) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder:
                            (context) => UserProfilePage(userId: otherUserId),
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not find user profile.'),
                      ),
                    );
                  }
                }
              },
              child: CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.surface,
                backgroundImage:
                    widget.otherUserProfileUrl != null &&
                            widget.otherUserProfileUrl!.isNotEmpty
                        ? CachedNetworkImageProvider(
                          widget.otherUserProfileUrl!,
                        )
                        : const AssetImage(_defaultProfileImageAsset)
                            as ImageProvider,
              ),
            ),
          ],
        ),
        title: GestureDetector(
          onTap: () async {
            if (widget.isGroupChat) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder:
                      (context) =>
                          CreateGroupPage(existingChatId: widget.chatId),
                ),
              );
            } else {
              final otherUserId = await _getOtherUserId();
              if (otherUserId != null) {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => UserProfilePage(userId: otherUserId),
                  ),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Could not find user profile.')),
                );
              }
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.otherUserName,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              if (_otherUserStatus != null && !widget.isGroupChat)
                Text(
                  _otherUserStatus!,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
            ],
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.phone, color: Colors.white),
            onPressed: () async {
              final String? phoneNumber = await _getOtherUserPhoneNumber();
              if (phoneNumber == null || phoneNumber.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Phone number not available.')),
                );
                return;
              }
              final Uri telUri = Uri(scheme: 'tel', path: phoneNumber);
              if (await canLaunchUrl(telUri)) {
                await launchUrl(telUri);
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Cannot launch phone dialer.')),
                );
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child:
                (_isLoadingMessages && _messages.isEmpty)
                    ? const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.secondary,
                      ),
                    )
                    : _messages.isEmpty
                    ? const Center(
                      child: Text(
                        'Say hi!',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    )
                    : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 12,
                      ),
                      itemCount: _messages.length,
                      itemBuilder: (context, index) {
                        final message = _messages[index];
                        final isSender = message['sender_id'] == _currentUserId;
                        final messageTime = DateTime.parse(message['timestamp']).toUtc();
                        final DateTime istTime = toIndianTime(messageTime);
                        final String formattedTime = DateFormat('jm').format(istTime);
                        bool showDateHeader = false;
                        if (index == 0) {
                          showDateHeader = true;
                        } else {
                          final prevMessageTime = DateTime.parse(
                            _messages[index - 1]['timestamp'],
                          );
                          if (messageTime.day != prevMessageTime.day) {
                            showDateHeader = true;
                          }
                        }
                        String? senderDisplayName;
                        String? senderProfileUrl;
                        if (widget.isGroupChat && !isSender) {
                          final senderInfo =
                              _groupParticipants[message['sender_id']];
                          senderDisplayName = senderInfo?['display_name'];
                          senderProfileUrl = senderInfo?['profile_url'];
                        }
                        String? repliedToContent;
                        final String? replyToMessageId =
                            message['reply_to'] as String?;
                        if (replyToMessageId != null) {
                          final repliedMessage = _messages.firstWhere(
                            (msg) => msg['id'] == replyToMessageId,
                            orElse: () => {},
                          );
                          if (repliedMessage.isNotEmpty) {
                            final String repliedType =
                                repliedMessage['type'] as String? ?? 'text';
                            final String repliedMessageText =
                                repliedMessage['content'] as String? ?? '';
                            final String? repliedMediaUrl =
                                repliedMessage['media_url'] as String?;
                            if (repliedType == 'text') {
                              repliedToContent = repliedMessageText;
                            } else if (repliedType == 'image') {
                              repliedToContent =
                                  'Image${repliedMessageText.isNotEmpty ? ': $repliedMessageText' : ''}';
                            } else if (repliedType == 'video') {
                              repliedToContent =
                                  'Video${repliedMessageText.isNotEmpty ? ': $repliedMessageText' : ''}';
                            } else if (repliedType == 'audio') {
                              repliedToContent =
                                  'Audio${repliedMessageText.isNotEmpty ? ': $repliedMessageText' : ''}';
                            } else if (repliedType == 'document') {
                              repliedToContent =
                                  'Document${repliedMessageText.isNotEmpty
                                      ? ': $repliedMessageText'
                                      : repliedMediaUrl != null
                                      ? ': ${Uri.decodeComponent(repliedMediaUrl.split('/').last)}'
                                      : ''}';
                            }
                          }
                        }
                        return Column(
                          crossAxisAlignment:
                              isSender
                                  ? CrossAxisAlignment.end
                                  : CrossAxisAlignment.start,
                          children: [
                            if (showDateHeader)
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8.0,
                                  ),
                                  child: Chip(
                                    label: Text(
                                      _formatDateHeader(messageTime),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                    ),
                                    backgroundColor: AppColors.accent,
                                  ),
                                ),
                              ),
                            if (widget.isGroupChat && !isSender)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 8.0,
                                  top: 4.0,
                                  bottom: 2.0,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircleAvatar(
                                      radius: 12,
                                      backgroundColor: AppColors.surface,
                                      backgroundImage:
                                          senderProfileUrl != null &&
                                                  senderProfileUrl.isNotEmpty
                                              ? CachedNetworkImageProvider(
                                                senderProfileUrl,
                                              )
                                              : const AssetImage(
                                                    _defaultProfileImageAsset,
                                                  )
                                                  as ImageProvider,
                                      child:
                                          (senderProfileUrl == null ||
                                                      senderProfileUrl
                                                          .isEmpty) &&
                                                  (senderDisplayName != null &&
                                                      senderDisplayName
                                                          .isNotEmpty)
                                              ? Text(
                                                senderDisplayName[0]
                                                    .toUpperCase(),
                                                style: const TextStyle(
                                                  color: AppColors.textPrimary,
                                                  fontSize: 10,
                                                ),
                                              )
                                              : null,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      senderDisplayName ?? 'Unknown',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            Align(
                              alignment:
                                  isSender
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                              child: MessageBubble(
                                message: message,
                                isCurrentUser: isSender,
                                timestamp: formattedTime,
                                seenBy:
                                    (message['seen_by'] as List?)
                                        ?.cast<String>() ??
                                    [],
                                currentUserId: _currentUserId!,
                                onMediaTap: (url, type) {
                                  // Implement media tap if required.
                                },
                                onDocumentTap: (url, fileName) {
                                  // Implement document tap if required.
                                },
                                onLongPress: (messageId) {
                                  _showMessageOptions(
                                    context,
                                    messageId,
                                    isSender,
                                  );
                                },
                                onTap: (tappedMessage) {
                                  setState(() {
                                    _replyingToMessage = tappedMessage;
                                    _messageFocusNode.requestFocus();
                                  });
                                },
                                repliedToContent: repliedToContent,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
          ),
          if (_selectedMediaFile != null)
            Container(
              margin: const EdgeInsets.symmetric(
                horizontal: 8.0,
                vertical: 4.0,
              ),
              padding: const EdgeInsets.all(8.0),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12.0),
                border: Border.all(color: AppColors.primary, width: 1.0),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _selectedMediaType == 'image'
                            ? 'Image Preview'
                            : 'Video Preview',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.close,
                          color: AppColors.textSecondary,
                        ),
                        onPressed: () {
                          setState(() {
                            _selectedMediaFile = null;
                            _selectedMediaType = null;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8.0),
                  _selectedMediaType == 'image'
                      ? Image.file(
                        File(_selectedMediaFile!.path),
                        height: 100,
                        width: 100,
                        fit: BoxFit.cover,
                      )
                      : Container(
                        height: 100,
                        width: 100,
                        color: Colors.black,
                        child: const Center(
                          child: Icon(
                            Icons.videocam,
                            color: Colors.white,
                            size: 40,
                          ),
                        ),
                      ),
                  const SizedBox(height: 8.0),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      ElevatedButton(
                        onPressed: () async {
                          if (_selectedMediaFile != null &&
                              _selectedMediaType != null) {
                            await _uploadAndSendMessage(
                              _selectedMediaFile!,
                              _selectedMediaType!,
                            );
                            setState(() {
                              _selectedMediaFile = null;
                              _selectedMediaType = null;
                            });
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text(
                          'Send Media',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (_replyingToMessage != null) _buildReplyInputPreview(),
          _buildMessageInput(),
          Offstage(
            offstage: !_showEmojiPicker,
            child: SizedBox(
              height: 250,
              child: EmojiPicker(
                onEmojiSelected: (category, emoji) {
                  _onEmojiSelected(category!, emoji);
                },
                onBackspacePressed: _onBackspacePressed,
                config: const Config(
                  emojiTextStyle: TextStyle(
                    fontSize: 20,
                    color: Colors.black26,
                  ),
                  checkPlatformCompatibility: true,
                ),
              ),
            ),
          ),
          if (_isUploadingMedia)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8.0),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _buildReplyInputPreview() {
    if (_replyingToMessage == null) return const SizedBox.shrink();
    final repliedToSenderId = _replyingToMessage!['sender_id'] as String;
    final repliedToContent = _replyingToMessage!['content'] as String;
    final bool isRepliedToMe = repliedToSenderId == _currentUserId;
    String repliedToName = isRepliedToMe ? 'You' : widget.otherUserName;
    if (widget.isGroupChat && !isRepliedToMe) {
      final senderInfo = _groupParticipants[repliedToSenderId];
      repliedToName = senderInfo?['display_name'] ?? 'Unknown User';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      margin: const EdgeInsets.only(bottom: 8, left: 8, right: 8),
      decoration: BoxDecoration(
        color: AppColors.surface.withOpacity(0.7),
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: AppColors.primary, width: 4)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Replying to $repliedToName',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                    fontSize: 13,
                  ),
                ),
                Text(
                  repliedToContent,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(
              Icons.close,
              size: 20,
              color: AppColors.textSecondary,
            ),
            onPressed: () {
              setState(() {
                _replyingToMessage = null;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMessageInput() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 8.0),
      color: AppColors.primary,
      child: SafeArea(
        child: Row(
          children: [
            IconButton(
              icon: Icon(
                _showEmojiPicker ? Icons.keyboard : Icons.emoji_emotions,
                color: Colors.white,
              ),
              onPressed: _toggleEmojiPicker,
            ),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(25.0),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _messageController,
                        focusNode: _messageFocusNode,
                        decoration: InputDecoration(
                          hintText: 'Type a message...',
                          hintStyle: TextStyle(
                            color: AppColors.textSecondary.withOpacity(0.7),
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16.0,
                            vertical: 10.0,
                          ),
                        ),
                        style: const TextStyle(color: AppColors.textPrimary),
                        maxLines: 5,
                        minLines: 1,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.attach_file,
                        color: AppColors.accent,
                      ),
                      onPressed: () {
                        _showAttachmentOptions(context);
                      },
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.camera_alt,
                        color: AppColors.accent,
                      ),
                      onPressed: _pickMediaFromCamera,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8.0),
            _messageController.text.isNotEmpty || _selectedMediaFile != null
                ? CircleAvatar(
                  backgroundColor: AppColors.secondary,
                  child: IconButton(
                    icon: const Icon(
                      Icons.send,
                      color: Colors.white,
                      semanticLabel: 'Send message',
                    ),
                    onPressed: () {
                      if (_selectedMediaFile != null) {
                        _uploadAndSendMessage(
                          _selectedMediaFile!,
                          _selectedMediaType!,
                        );
                      } else {
                        _sendMessage();
                      }
                    },
                  ),
                )
                : GestureDetector(
                  onLongPressStart: (_) => _startRecording(),
                  onLongPressEnd: (_) => _stopRecording(),
                  child: CircleAvatar(
                    backgroundColor:
                        _isRecording ? Colors.red : AppColors.secondary,
                    child: Icon(
                      _isRecording ? Icons.mic_off : Icons.mic,
                      color: Colors.white,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  void _showAttachmentOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext bc) {
        return Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildAttachmentIcon(
                    Icons.description,
                    'Document',
                    AppColors.accent,
                    () {
                      Navigator.pop(context);
                      _pickDocumentFile();
                    },
                  ),
                  _buildAttachmentIcon(
                    Icons.camera_alt,
                    'Camera',
                    Colors.pink,
                    () {
                      Navigator.pop(context);
                      _pickMediaFromCamera();
                    },
                  ),
                  _buildAttachmentIcon(
                    Icons.image,
                    'Gallery',
                    Colors.purple,
                    () {
                      Navigator.pop(context);
                      _pickMediaFromGallery();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildAttachmentIcon(
                    Icons.headphones,
                    'Audio',
                    Colors.orange,
                    () {
                      Navigator.pop(context);
                      _pickAudioFile();
                    },
                  ),
                  // Removed "Location" and "Contact" icons.
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAttachmentIcon(
    IconData icon,
    String text,
    Color color,
    VoidCallback onTap,
  ) {
    return Column(
      children: [
        GestureDetector(
          onTap: onTap,
          child: CircleAvatar(
            radius: 30,
            backgroundColor: color,
            child: Icon(icon, color: Colors.white, size: 24),
          ),
        ),
        const SizedBox(height: 8),
        Text(text, style: const TextStyle(color: AppColors.textPrimary)),
      ],
    );
  }

  void _showMessageOptions(
    BuildContext context,
    String messageId,
    bool isCurrentUser,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext bc) {
        return Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isCurrentUser)
                ListTile(
                  leading: const Icon(Icons.delete, color: AppColors.error),
                  title: const Text(
                    'Delete Message',
                    style: TextStyle(color: AppColors.error),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _deleteMessage(messageId);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.reply, color: AppColors.textPrimary),
                title: const Text(
                  'Reply',
                  style: TextStyle(color: AppColors.textPrimary),
                ),
                onTap: () {
                  Navigator.pop(context);
                  final messageToReply = _messages.firstWhere(
                    (msg) => msg['id'] == messageId,
                    orElse: () => {},
                  );
                  if (messageToReply.isNotEmpty) {
                    setState(() {
                      _replyingToMessage = messageToReply;
                      _messageFocusNode.requestFocus();
                    });
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy, color: AppColors.textPrimary),
                title: const Text(
                  'Copy Text',
                  style: TextStyle(color: AppColors.textPrimary),
                ),
                onTap: () {
                  Navigator.pop(context);
                  final message = _messages.firstWhere(
                    (msg) => msg['id'] == messageId,
                    orElse: () => {},
                  );
                  if (message.isNotEmpty && message['content'] != null) {
                    Clipboard.setData(ClipboardData(text: message['content']));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Message copied!')),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Nothing to copy.')),
                    );
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  // NEW: Cache messages locally
  Future<void> _cacheMessages() async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setString('chat_${widget.chatId}', jsonEncode(_messages));
  }

  // NEW: Load cached messages if available
  Future<void> _loadCachedMessages() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('chat_${widget.chatId}');
    if (cached != null) {
      setState(() {
        _messages =
            (jsonDecode(cached) as List<dynamic>).cast<Map<String, dynamic>>();
        _isLoadingMessages = false;
      });
    }
  }

  Future<String> _saveMediaToLocal(String url, String fileName) async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/$fileName');
    if (!await file.exists()) {
      final response = await http.get(Uri.parse(url));
      await file.writeAsBytes(response.bodyBytes);
    }
    return file.path;
  }

  // Add this helper function
  DateTime toIndianTime(DateTime utcTime) {
    return utcTime.add(const Duration(hours: 5, minutes: 30));
  }
}

class MessageBubble extends StatefulWidget {
  final Map<String, dynamic> message;
  final bool isCurrentUser;
  final String timestamp;
  final List<String> seenBy;
  final String currentUserId;
  final Function(String url, String type) onMediaTap;
  final Function(String url, String fileName) onDocumentTap;
  final Function(String messageId) onLongPress;
  final Function(Map<String, dynamic> message) onTap;
  final String? repliedToContent;

  const MessageBubble({
    super.key,
    required this.message,
    required this.isCurrentUser,
    required this.timestamp,
    required this.seenBy,
    required this.currentUserId,
    required this.onMediaTap,
    required this.onDocumentTap,
    required this.onLongPress,
    required this.onTap,
    this.repliedToContent,
  });

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  VideoPlayerController? _videoController;
  Future<void>? _initializeVideoPlayerFuture;
  AudioPlayer? _audioPlayer;
  bool _isPlayingAudio = false;

  @override
  void initState() {
    super.initState();
    _initMediaPlayers();
  }

  void _initMediaPlayers() {
    final String type = widget.message['type'] as String? ?? 'text';
    final String? mediaUrl = widget.message['media_url'] as String?;
    if (type == 'video' && mediaUrl != null && mediaUrl.isNotEmpty) {
      _videoController = VideoPlayerController.network(mediaUrl);
      _initializeVideoPlayerFuture = _videoController?.initialize().catchError((
        e,
        st,
      ) {
        debugPrint('Error initializing video player: $e\n$st');
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Failed to load video: $e')));
          }
        });
        return Future.error(e);
      });
    } else if (type == 'audio' && mediaUrl != null && mediaUrl.isNotEmpty) {
      _audioPlayer = AudioPlayer();
      _audioPlayer?.setUrl(mediaUrl).catchError((e) {
        debugPrint('Error setting audio URL: $e');
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Failed to load audio: $e')));
          }
        });
        return Future.error(e);
      });
      _audioPlayer?.playerStateStream.listen(
        (state) {
          if (!mounted) return;
          final playing = state.playing;
          if (playing != _isPlayingAudio) {
            setState(() {
              _isPlayingAudio = playing;
            });
          }
          if (state.processingState == ProcessingState.completed) {
            setState(() {
              _isPlayingAudio = false;
            });
            _audioPlayer?.seek(Duration.zero);
          }
        },
        onError: (e) {
          debugPrint('Audio player error: $e');
          SchedulerBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Audio playback error: $e')),
              );
            }
          });
        },
      );
    }
  }

  @override
  void dispose() {
    _videoController?.dispose();
    _audioPlayer?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String type = widget.message['type'] as String? ?? 'text';
    final String content = widget.message['content'] as String? ?? '';
    final String? mediaUrl = widget.message['media_url'] as String?;
    final String? replyToMessageId = widget.message['reply_to'] as String?;

    IconData? readReceiptIcon;
    Color readReceiptColor = AppColors.textSecondary.withOpacity(0.7);

    if (widget.isCurrentUser) {
      bool isSeenByRecipient = false;
      if (widget.seenBy.isNotEmpty) {
        for (String seenId in widget.seenBy) {
          if (seenId != widget.currentUserId) {
            isSeenByRecipient = true;
            break;
          }
        }
      }

      if (isSeenByRecipient) {
        readReceiptIcon = Icons.done_all;
        readReceiptColor = Colors.blue;
      } else if (widget.seenBy.isNotEmpty) {
        readReceiptIcon = Icons.done_all;
      } else {
        readReceiptIcon = Icons.done;
      }
    }

    return GestureDetector(
      onLongPress: () => widget.onLongPress(widget.message['id'] as String),
      onTap: () => widget.onTap(widget.message),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        alignment:
            widget.isCurrentUser ? Alignment.centerRight : Alignment.centerLeft,
        child: Column(
          crossAxisAlignment:
              widget.isCurrentUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color:
                    widget.isCurrentUser ? AppColors.accent : AppColors.surface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(12),
                  topRight: const Radius.circular(12),
                  bottomLeft:
                      widget.isCurrentUser
                          ? const Radius.circular(12)
                          : const Radius.circular(4),
                  bottomRight:
                      widget.isCurrentUser
                          ? const Radius.circular(4)
                          : const Radius.circular(12),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (replyToMessageId != null &&
                      widget.repliedToContent != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 4.0),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8.0,
                        vertical: 4.0,
                      ),
                      decoration: BoxDecoration(
                        color:
                            widget.isCurrentUser
                                ? AppColors.background.withOpacity(0.7)
                                : AppColors.primary.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8.0),
                      ),
                      child: Text(
                        'Replied to: ${widget.repliedToContent}',
                        style: TextStyle(
                          color:
                              widget.isCurrentUser
                                  ? Colors.white70
                                  : AppColors.textSecondary,
                          fontSize: 10,
                          fontStyle: FontStyle.italic,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  _buildMessageContent(type, content, mediaUrl),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4.0, right: 8.0, left: 8.0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    widget.timestamp,
                    style: TextStyle(
                      color: AppColors.textSecondary.withOpacity(0.7),
                      fontSize: 10,
                    ),
                  ),
                  if (widget.isCurrentUser && readReceiptIcon != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 4.0),
                      child: Icon(
                        readReceiptIcon,
                        size: 14,
                        color: readReceiptColor,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageContent(String type, String content, String? mediaUrl) {
    Widget messageContentWidget;
    switch (type) {
      case 'text':
        messageContentWidget = Text(
          content,
          style: TextStyle(
            color: widget.isCurrentUser ? Colors.white : AppColors.textPrimary,
            fontSize: 16,
          ),
        );
        break;
      case 'image':
        messageContentWidget = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (mediaUrl != null && mediaUrl.isNotEmpty)
              GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FullScreenImageViewer(imageUrl: mediaUrl),
                    ),
                  );
                },
                child: Hero(
                  tag: mediaUrl,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: CachedNetworkImage(
                      imageUrl: mediaUrl,
                      height: 200,
                      width: 200,
                      fit: BoxFit.cover,
                      placeholder:
                          (context, url) => const Center(
                            child: CircularProgressIndicator(
                              color: AppColors.secondary,
                            ),
                          ),
                      errorWidget:
                          (context, url, error) => const Icon(
                            Icons.broken_image,
                            color: AppColors.error,
                            size: 50,
                          ),
                    ),
                  ),
                ),
              ),
            if (content.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(
                  top: mediaUrl != null && mediaUrl.isNotEmpty ? 8.0 : 0.0,
                ),
                child: Text(
                  content,
                  style: TextStyle(
                    color:
                        widget.isCurrentUser
                            ? Colors.white
                            : AppColors.textPrimary,
                    fontSize: 16,
                  ),
                ),
              ),
          ],
        );
        break;
      case 'audio':
        messageContentWidget = SizedBox(
          width: 200,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onTap: () async {
                      if (_audioPlayer == null) {
                        debugPrint(
                          'Audio player not initialized or media URL is missing.',
                        );
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Audio not loaded or playable.'),
                            ),
                          );
                        }
                        return;
                      }
                      try {
                        if (_audioPlayer!.playerState.processingState ==
                            ProcessingState.completed) {
                          await _audioPlayer!.seek(Duration.zero);
                        }
                        if (_audioPlayer!.playerState.playing) {
                          await _audioPlayer!.pause();
                        } else {
                          await _audioPlayer!.play();
                        }
                      } catch (e, st) {
                        debugPrint('Error playing audio: $e\n$st');
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Failed to play audio.'),
                            ),
                          );
                        }
                      }
                    },
                    child: CircleAvatar(
                      radius: 20,
                      backgroundColor: AppColors.primary,
                      child: Icon(
                        _isPlayingAudio ? Icons.pause : Icons.play_arrow,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StreamBuilder<Duration?>(
                      stream: _audioPlayer?.positionStream,
                      builder: (context, snapshot) {
                        final position = snapshot.data ?? Duration.zero;
                        final duration =
                            _audioPlayer?.duration ?? Duration.zero;
                        double sliderValue =
                            duration.inMilliseconds == 0
                                ? 0.0
                                : position.inMilliseconds.toDouble() /
                                    duration.inMilliseconds;
                        return SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2.0,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6.0,
                            ),
                            overlayShape: SliderComponentShape.noOverlay,
                            activeTrackColor: AppColors.textPrimary,
                            inactiveTrackColor: AppColors.textPrimary
                                .withOpacity(0.3),
                            thumbColor: AppColors.accent,
                          ),
                          child: Slider(
                            min: 0.0,
                            max: 1.0,
                            value: sliderValue.isNaN ? 0.0 : sliderValue,
                            onChanged: (value) {
                              if (_audioPlayer != null &&
                                  duration != Duration.zero) {
                                final newPosition = Duration(
                                  milliseconds:
                                      (duration.inMilliseconds * value).round(),
                                );
                                _audioPlayer!.seek(newPosition);
                              }
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(
                  left: 4.0,
                  right: 4.0,
                  bottom: 4.0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        content.isNotEmpty
                            ? content
                            : (mediaUrl != null
                                ? Uri.decodeComponent(mediaUrl.split('/').last)
                                : 'Audio Message'),
                        style: TextStyle(
                          color:
                              widget.isCurrentUser
                                  ? Colors.white70
                                  : AppColors.textSecondary,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    StreamBuilder<Duration?>(
                      stream: _audioPlayer?.durationStream,
                      builder: (context, snapshot) {
                        final duration = snapshot.data ?? Duration.zero;
                        final minutes = duration.inMinutes;
                        final seconds = duration.inSeconds.remainder(60);
                        return Text(
                          '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}',
                          style: TextStyle(
                            color:
                                widget.isCurrentUser
                                    ? Colors.white70
                                    : AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        break;
      case 'video':
        messageContentWidget = Column(
          children: [
            if (mediaUrl != null && mediaUrl.isNotEmpty)
              GestureDetector(
                onTap: () => widget.onMediaTap(mediaUrl, 'video'),
                child: FutureBuilder(
                  future: _initializeVideoPlayerFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.done &&
                        _videoController != null &&
                        _videoController!.value.isInitialized) {
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          AspectRatio(
                            aspectRatio: _videoController!.value.aspectRatio,
                            child: VideoPlayer(_videoController!),
                          ),
                          if (!_videoController!.value.isPlaying)
                            CircleAvatar(
                              radius: 25,
                              backgroundColor: Colors.black54,
                              child: IconButton(
                                icon: const Icon(
                                  Icons.play_arrow,
                                  color: Colors.white,
                                ),
                                onPressed: () {
                                  if (mounted) {
                                    setState(() {
                                      _videoController!.play();
                                    });
                                  }
                                },
                              ),
                            ),
                        ],
                      );
                    } else if (snapshot.connectionState ==
                            ConnectionState.done &&
                        (_videoController == null ||
                            !_videoController!.value.isInitialized)) {
                      return const Icon(
                        Icons.error,
                        color: AppColors.error,
                        size: 50,
                      );
                    }
                    return const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.secondary,
                      ),
                    );
                  },
                ),
              ),
            if (content.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(
                  top: mediaUrl != null && mediaUrl.isNotEmpty ? 8.0 : 0.0,
                ),
                child: Text(
                  content,
                  style: TextStyle(
                    color:
                        widget.isCurrentUser
                            ? Colors.white
                            : AppColors.textPrimary,
                    fontSize: 16,
                  ),
                ),
              ),
          ],
        );
        break;
      case 'document':
        messageContentWidget = GestureDetector(
          onTap: () {
            final String fileName =
                content.isNotEmpty
                    ? content
                    : (mediaUrl != null
                        ? Uri.decodeComponent(mediaUrl.split('/').last)
                        : 'Document');
            if (mediaUrl != null) {
              widget.onDocumentTap(mediaUrl, fileName);
            } else {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Document URL is missing.')),
                );
              }
            }
          },
          child: Row(
            children: [
              Icon(
                Icons.insert_drive_file,
                color:
                    widget.isCurrentUser ? Colors.white : AppColors.textPrimary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  content.isNotEmpty
                      ? content
                      : (mediaUrl != null
                          ? Uri.decodeComponent(mediaUrl.split('/').last)
                          : 'Document'),
                  style: TextStyle(
                    color:
                        widget.isCurrentUser
                            ? Colors.white
                            : AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        );
        break;
      default:
        messageContentWidget = Text(
          content,
          style: TextStyle(
            color: widget.isCurrentUser ? Colors.white : AppColors.textPrimary,
            fontSize: 16,
          ),
        );
        break;
    }
    return messageContentWidget;
  }
}

class _FullScreenVideoPlayer extends StatefulWidget {
  final String videoUrl;

  const _FullScreenVideoPlayer({required this.videoUrl});

  @override
  _FullScreenVideoPlayerState createState() => _FullScreenVideoPlayerState();
}

class _FullScreenVideoPlayerState extends State<_FullScreenVideoPlayer> {
  late VideoPlayerController _controller;
  late Future<void> _initializeVideoPlayerFuture;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.network(widget.videoUrl);
    _initializeVideoPlayerFuture = _controller.initialize();
    _controller.setLooping(true);
    _controller.play();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _initializeVideoPlayerFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.done) {
          return AspectRatio(
            aspectRatio: _controller.value.aspectRatio,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                VideoPlayer(_controller),
                VideoProgressIndicator(_controller, allowScrubbing: true),
                _ControlsOverlay(controller: _controller),
              ],
            ),
          );
        } else {
          return const Center(
            child: CircularProgressIndicator(color: AppColors.secondary),
          );
        }
      },
    );
  }
}

class _ControlsOverlay extends StatelessWidget {
  const _ControlsOverlay({required this.controller});
  static const List<Duration> _exampleChapterTimes = <Duration>[
    Duration(minutes: 5, seconds: 0),
    Duration(minutes: 10, seconds: 0),
    Duration(minutes: 15, seconds: 0),
  ];
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 50),
          reverseDuration: const Duration(milliseconds: 200),
          child:
              controller.value.isPlaying
                  ? const SizedBox.shrink()
                  : Container(
                    color: Colors.black26,
                    child: const Center(
                      child: Icon(
                        Icons.play_arrow,
                        color: Colors.white,
                        size: 100.0,
                        semanticLabel: 'Play',
                      ),
                    ),
                  ),
        ),
        GestureDetector(
          onTap: () {
            controller.value.isPlaying ? controller.pause() : controller.play();
          },
        ),
        Align(
          alignment: Alignment.topRight,
          child: PopupMenuButton<Duration>(
            initialValue: controller.value.position,
            tooltip: 'Seek',
            onSelected: (Duration newPosition) {
              controller.seekTo(newPosition);
            },
            itemBuilder: (BuildContext context) {
              return <PopupMenuItem<Duration>>[
                for (final Duration duration in _exampleChapterTimes)
                  PopupMenuItem<Duration>(
                    value: duration,
                    child: Text(
                      '${duration.inMinutes}:${duration.inSeconds.remainder(60)}',
                    ),
                  ),
              ];
            },
          ),
        ),
      ],
    );
  }
}

class FullScreenImageViewer extends StatelessWidget {
  final String imageUrl;
  const FullScreenImageViewer({super.key, required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.pop(context),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Hero(
            tag: imageUrl,
            child: InteractiveViewer(child: Image.network(imageUrl)),
          ),
        ),
      ),
    );
  }
}
