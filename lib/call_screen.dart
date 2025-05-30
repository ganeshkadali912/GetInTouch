import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:convert'; // For jsonEncode/decode

// Project-specific imports
import 'package:getintouch/helper_function.dart'
    as my_helper; // Use alias for helper functions

// Moved CallType enum here as you defined it
enum CallType { video, audio }

class CallScreen extends StatefulWidget {
  final String chatId;
  final String otherUserName;
  final String? otherUserProfileUrl;
  final String otherUserId;
  final bool isGroupChat;
  final CallType callType;
  final bool isIncomingCall;
  final String? offerSdp;
  final String? callId; // To receive the call_id from FCM for incoming calls

  const CallScreen({
    Key? key,
    required this.chatId,
    required this.otherUserName,
    this.otherUserProfileUrl,
    required this.otherUserId,
    required this.isGroupChat,
    required this.callType,
    required this.isIncomingCall,
    this.offerSdp,
    this.callId,
  }) : super(key: key);

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  RTCPeerConnection? _peerConnection;
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  RealtimeChannel? _signalingChannel;

  bool _isCameraMuted = false;
  bool _isMicMuted = false;
  bool _isFrontCamera = true;

  // Flag to ensure outgoing call offer is sent only once
  bool _offerSent = false;
  String? _currentCallId; // To store the ID of the call record in Supabase

  @override
  void initState() {
    super.initState();
    _initRenderers();
    // If it's an incoming call, set _currentCallId from widget.callId
    if (widget.isIncomingCall && widget.callId != null) {
      _currentCallId = widget.callId;
      print('Incoming call with ID: $_currentCallId');
    }
    _initializeWebRTC();
  }

  void _initRenderers() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
  }

  Future<void> _initializeWebRTC() async {
    try {
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video':
            widget.callType == CallType.video ? {'facingMode': 'user'} : false,
      });

      _localRenderer.srcObject = _localStream;

      _peerConnection = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          // TODO: Add your own TURN server for production for better reliability
          // {'urls': 'turn:your.turn.server.com:3478', 'username': 'user', 'credential': 'password'},
        ],
      }, {});

      for (final track in _localStream!.getTracks()) {
        await _peerConnection!.addTrack(track, _localStream!);
      }

      _peerConnection!.onIceCandidate = _onIceCandidate;
      _peerConnection!.onTrack = _onTrack; // Corrected: Use onTrack
      _peerConnection!.onIceConnectionState = _onIceConnectionState;
      _peerConnection!.onRemoveStream = (stream) {
        print('Remote stream removed: ${stream.id}');
        if (_remoteStream?.id == stream.id) {
          setState(() {
            _remoteRenderer.srcObject = null;
            _remoteStream = null;
          });
        }
      };

      // Supabase Realtime channel subscription using onPostgresChanges
      _signalingChannel = Supabase.instance.client
          .channel(
            'call_signaling:${widget.chatId}',
          ) // Use a unique channel name per chat
          .onPostgresChanges(
            event: PostgresChangeEvent.insert, // Listen only for inserts
            schema: 'public', // Your Supabase schema
            table: 'messages', // Your messages table name
            // Filter changed to a single PostgresChangeFilter object for your Supabase version
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq, // Specify the filter type
              column: 'chat_id', // Specify the column to filter on
              value: widget.chatId, // Specify the value to match
            ),
            callback: (payload) {
              // Ensure we are processing only new records from the specific chat
              _handleSignalingMessage(payload.newRecord);
            },
          )
          .subscribe((status, [e]) {
            if (status == RealtimeSubscribeStatus.channelError) {
              print('Realtime channel error: $e');
              _showErrorDialog(
                'Signaling Error',
                'Failed to connect to signaling server. Please check Supabase Realtime setup.',
              );
            } else {
              print('Realtime channel status: $status');
            }
          });

      if (widget.isIncomingCall) {
        if (widget.offerSdp != null) {
          _handleIncomingCall(widget.offerSdp!);
        } else {
          _showErrorDialog('Call Error', 'Incoming call offer SDP is missing.');
          _hangUp();
        }
      } else {
        // Only make the call if an offer hasn't been sent yet for this instance
        if (!_offerSent) {
          _makeCall();
          _offerSent = true; // Set the flag to true
        } else {
          print(
            'DEBUG: Offer already sent for this outgoing call instance, skipping _makeCall().',
          );
        }
      }
    } catch (e) {
      print('Error initializing WebRTC: $e');
      _showErrorDialog('WebRTC Error', 'Failed to initialize video call: $e');
      _hangUp();
    }
  }

  // --- WebRTC Callbacks ---

  void _onIceCandidate(RTCIceCandidate candidate) {
    if (candidate.candidate != null) {
      print('Sending ICE Candidate: ${candidate.candidate}');
      _sendSignalingMessage(
        'webrtc_candidate',
        jsonEncode(candidate.toMap()),
        callId: _currentCallId,
      );
    }
  }

  void _onTrack(RTCTrackEvent event) {
    print('Remote track added (onTrack): ${event.track.kind}');
    if (event.track.kind == 'video' && event.streams.isNotEmpty) {
      setState(() {
        _remoteStream = event.streams[0];
        _remoteRenderer.srcObject = _remoteStream;
      });
    } else if (event.track.kind == 'audio' && event.streams.isNotEmpty) {
      // Audio tracks are typically part of the same stream
    }
  }

  void _onIceConnectionState(RTCIceConnectionState state) {
    print('ICE connection state: $state');
    if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
        state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
      print('Call disconnected or failed due to ICE issues.');
      // Consider adding a reconnect mechanism or clear notification here.
      // _showErrorDialog('Call Disconnected', 'The call was disconnected due to network issues.');
      // _hangUp(); // End the call if connection fails
    } else if (state == RTCIceConnectionState.RTCIceConnectionStateConnected) {
      print('ICE Connection Established!');
    }
  }

  // Implement _handleSignalingMessage
  Future<void> _handleSignalingMessage(Map<String, dynamic> message) async {
    final String type = message['type'] as String;
    final Map<String, dynamic>? contactData =
        message['contact_data'] as Map<String, dynamic>?;

    if (contactData == null) {
      print('Signaling message contact_data is null or invalid: $message');
      return;
    }

    // Extract call_id from signaling message, if present
    final String? receivedCallId = contactData['call_id'] as String?;
    if (_currentCallId == null && receivedCallId != null) {
      // If we don't have a call ID yet (e.g., first message for incoming call), set it
      _currentCallId = receivedCallId;
      print('Set _currentCallId from signaling message: $_currentCallId');
    }

    if (type == 'webrtc_offer') {
      // This path should primarily be handled by FCM notifications bringing the app to CallScreen
      // However, if the app is already open and CallScreen is active, it might receive it.
      // Ensure it doesn't cause duplicate handling.
      if (!widget.isIncomingCall) {
        print('Received offer in outgoing call mode. Ignoring.');
        return;
      }
      // FIX: Changed _peerConnection?.remoteDescription to await _peerConnection?.getRemoteDescription()
      if (_peerConnection != null &&
          await _peerConnection?.getRemoteDescription() == null) {
        print('Received SDP Offer via Realtime: ${contactData['sdp']}');
        final RTCSessionDescription offer = RTCSessionDescription(
          contactData['sdp'] as String,
          contactData['type'] as String,
        );
        await _peerConnection!.setRemoteDescription(offer);
        final answer = await _peerConnection!.createAnswer({});
        await _peerConnection!.setLocalDescription(answer);
        _sendSignalingMessage(
          'webrtc_answer',
          jsonEncode(answer.toMap()),
          callId: _currentCallId,
        );
        // Update status to accepted
        if (_currentCallId != null) {
          await Supabase.instance.client
              .from('calls')
              .update({'status': 'accepted'})
              .eq('id', _currentCallId!);
          print(
            'Call record $_currentCallId updated to accepted via Realtime.',
          );
        }
      }
    } else if (type == 'webrtc_answer') {
      print('Received SDP Answer via Realtime: ${contactData['sdp']}');
      final RTCSessionDescription answer = RTCSessionDescription(
        contactData['sdp'] as String,
        contactData['type'] as String,
      );
      await _peerConnection!.setRemoteDescription(answer);
    } else if (type == 'webrtc_candidate') {
      print('Received ICE Candidate via Realtime: ${contactData['candidate']}');
      final RTCIceCandidate candidate = RTCIceCandidate(
        contactData['candidate'] as String,
        contactData['sdpMid'] as String?,
        contactData['sdpMLineIndex'] as int?,
      );
      await _peerConnection!.addCandidate(candidate);
    } else if (type == 'webrtc_hangup') {
      print('Received Hangup via Realtime. Reason: ${contactData['reason']}');
      _showErrorDialog('Call Ended', 'The other party has ended the call.');
      _hangUp(); // Clean up and pop the screen
    }
  }

  // Initiates an outgoing call by creating an SDP offer
  Future<void> _makeCall() async {
    final currentUser = Supabase.instance.client.auth.currentUser;

    // --- CRITICAL DEBUGGING AND VALIDATION ---
    print('DEBUG: Current user ID: ${currentUser?.id}');
    print('DEBUG: Other user ID: ${widget.otherUserId}');

    if (currentUser == null || currentUser.id.isEmpty) {
      _showErrorDialog(
        'Authentication Error',
        'You must be logged in to make a call.',
      );
      print(
        'Error: Current user is not authenticated or user ID is empty. Aborting call.',
      );
      _hangUp(); // Immediately hang up if not authenticated
      return;
    }

    if (widget.otherUserId.isEmpty) {
      _showErrorDialog('Call Error', 'Invalid recipient ID. Cannot make call.');
      print('Error: Recipient ID is empty. Aborting call.');
      _hangUp(); // Immediately hang up if recipient ID is invalid
      return;
    }
    // --- END CRITICAL DEBUGGING AND VALIDATION ---

    // Insert call record into the 'calls' table
    try {
      final newCallRecord =
          await Supabase.instance.client
              .from('calls')
              .insert({
                'caller_id': currentUser.id, // Use validated currentUser.id
                'receiver_id': widget.otherUserId, // Use validated otherUserId
                'started_at': DateTime.now().toIso8601String(),
                'type': widget.callType.name,
                'status': 'ringing',
              })
              .select('id')
              .single(); // Get the ID of the newly inserted record

      _currentCallId = newCallRecord['id'];
      print('Call record created in Supabase with ID: $_currentCallId');
    } catch (e) {
      print('Error creating call record: $e');
      _showErrorDialog(
        'Call Log Error',
        'Failed to create call record in database: $e',
      );
      _hangUp(); // Abort if we can't log the call
      return; // Stop execution
    }

    final offer = await _peerConnection!.createOffer();
    await _peerConnection!.setLocalDescription(offer);
    print('Sending SDP Offer: ${offer.sdp}');
    _sendSignalingMessage(
      'webrtc_offer',
      jsonEncode(offer.toMap()),
      callId: _currentCallId,
    );
  }

  Future<void> _handleIncomingCall(String offerSdp) async {
    try {
      final RTCSessionDescription offer = RTCSessionDescription(
        jsonDecode(offerSdp)['sdp'],
        jsonDecode(offerSdp)['type'],
      );
      await _peerConnection!.setRemoteDescription(offer);
      print('Set remote description from incoming offer.');

      final answer = await _peerConnection!.createAnswer({});
      await _peerConnection!.setLocalDescription(answer);
      print('Sending SDP Answer: ${answer.sdp}');
      _sendSignalingMessage(
        'webrtc_answer',
        jsonEncode(answer.toMap()),
        callId: _currentCallId,
      );

      // Update the call status to 'accepted' using _currentCallId
      if (_currentCallId != null) {
        await Supabase.instance.client
            .from('calls')
            .update({'status': 'accepted'})
            .eq('id', _currentCallId!);
        print('Call record $_currentCallId updated to accepted.');
      } else {
        print(
          'Warning: No call ID available to update status to accepted for incoming call.',
        );
      }
    } catch (e) {
      print('Error handling incoming call: $e');
      _showErrorDialog(
        'Incoming Call Error',
        'Failed to handle incoming call: $e',
      );
      _hangUp();
    }
  }

  // Modified to accept an optional callId
  Future<void> _sendSignalingMessage(
    String type,
    String content, {
    String? callId,
  }) async {
    try {
      // Decode content to ensure it's valid before embedding
      final decodedContent = jsonDecode(content);
      // Ensure callId is included in the contact_data of the signaling message
      // This is crucial for the receiver to know which call record to update.
      decodedContent['call_id'] = callId;

      // Add null check for currentUser before accessing its ID
      final senderId = Supabase.instance.client.auth.currentUser?.id;
      if (senderId == null || senderId.isEmpty) {
        print(
          'Error: Attempted to send signaling message without a valid sender ID.',
        );
        return; // Prevent insertion if sender ID is missing
      }

      await Supabase.instance.client.from('messages').insert({
        'chat_id': widget.chatId,
        'sender_id': senderId, // Use the validated senderId
        'type': type,
        'content': 'WebRTC Signaling: $type', // Generic content
        'contact_data':
            decodedContent, // Store the full signaling data including call_id
        'timestamp': DateTime.now().toIso8601String(),
      });
      print('Sent signaling message: $type');
    } catch (e) {
      print('Error sending signaling message to Supabase: $e');
      _showErrorDialog('Signaling Error', 'Failed to send message: $e');
    }
  }

  // --- Call Controls ---

  void _toggleCamera() {
    if (_localStream != null) {
      final videoTrack = _localStream!.getVideoTracks().first;
      if (videoTrack != null) {
        setState(() {
          _isCameraMuted = !_isCameraMuted;
          videoTrack.enabled = !_isCameraMuted;
        });
      }
    }
  }

  void _toggleMic() {
    if (_localStream != null) {
      final audioTrack = _localStream!.getAudioTracks().first;
      if (audioTrack != null) {
        setState(() {
          _isMicMuted = !_isMicMuted;
          audioTrack.enabled = !_isMicMuted;
        });
      }
    }
  }

  void _switchCamera() async {
    if (_localStream != null) {
      final videoTrack = _localStream!.getVideoTracks().first;
      if (videoTrack != null) {
        await my_helper.Helper.switchCamera(videoTrack); // Using the alias
        setState(() {
          _isFrontCamera = !_isFrontCamera;
        });
      }
    }
  }

  Future<void> _hangUp() async {
    // Update call record status to 'ended'
    if (_currentCallId != null &&
        Supabase.instance.client.auth.currentUser != null) {
      try {
        await Supabase.instance.client
            .from('calls')
            .update({
              'ended_at': DateTime.now().toIso8601String(),
              'status': 'ended',
            })
            .eq('id', _currentCallId!);
        print('Call record $_currentCallId updated to ended.');
      } catch (e) {
        print('Error updating call record on hangup: $e');
      }
    }

    // Send a hangup message to the other peer
    if (_peerConnection != null &&
        Supabase.instance.client.auth.currentUser != null) {
      await _sendSignalingMessage(
        'webrtc_hangup',
        jsonEncode({'reason': 'user_ended'}),
        callId: _currentCallId,
      );
    }

    try {
      await _localStream?.dispose();
      await _remoteStream?.dispose();
      await _localRenderer.dispose();
      await _remoteRenderer.dispose();

      await _peerConnection?.close();

      await _signalingChannel?.unsubscribe();

      _localStream = null;
      _remoteStream = null;
      _peerConnection = null;
      _signalingChannel = null;
      _currentCallId = null; // Clear the call ID

      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      print('Error hanging up: $e');
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  void _showErrorDialog(String title, String message) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: <Widget>[
            TextButton(
              child: const Text('OK'),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    _localStream?.dispose();
    _remoteStream?.dispose();
    _peerConnection?.close();
    _signalingChannel?.unsubscribe();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.otherUserName),
        actions: [
          if (widget.otherUserProfileUrl != null &&
              widget.otherUserProfileUrl!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: CircleAvatar(
                backgroundImage: NetworkImage(widget.otherUserProfileUrl!),
                radius: 20,
              ),
            ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child:
                _remoteStream != null &&
                        _remoteStream!.getVideoTracks().isNotEmpty
                    ? RTCVideoView(
                      _remoteRenderer,
                      objectFit:
                          RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    )
                    : Container(
                      color: Colors.black,
                      child: Center(
                        child: Text(
                          'Waiting for ${widget.otherUserName}...',
                          style: TextStyle(color: Colors.white, fontSize: 20),
                        ),
                      ),
                    ),
          ),
          Positioned(
            top: 20,
            right: 20,
            child: SizedBox(
              width: 120,
              height: 160,
              child:
                  _localStream != null &&
                          _localStream!.getVideoTracks().isNotEmpty
                      ? RTCVideoView(
                        _localRenderer,
                        objectFit:
                            RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        mirror: _isFrontCamera, // Set mirror property here
                      )
                      : Container(
                        color: Colors.grey[800],
                        child: Center(
                          child: Icon(Icons.videocam_off, color: Colors.white),
                        ),
                      ),
            ),
          ),
          Positioned(
            bottom: 20,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                FloatingActionButton(
                  heroTag: 'mic',
                  onPressed: _toggleMic,
                  backgroundColor: _isMicMuted ? Colors.red : Colors.blue,
                  child: Icon(_isMicMuted ? Icons.mic_off : Icons.mic),
                ),
                FloatingActionButton(
                  heroTag: 'call_end',
                  onPressed: _hangUp,
                  backgroundColor: Colors.red,
                  child: const Icon(Icons.call_end),
                ),
                if (widget.callType == CallType.video)
                  FloatingActionButton(
                    heroTag: 'camera',
                    onPressed: _toggleCamera,
                    backgroundColor: _isCameraMuted ? Colors.red : Colors.blue,
                    child: Icon(
                      _isCameraMuted ? Icons.videocam_off : Icons.videocam,
                    ),
                  ),
                if (widget.callType == CallType.video)
                  FloatingActionButton(
                    heroTag: 'switch_camera',
                    onPressed: _switchCamera,
                    backgroundColor: Colors.blue,
                    child: const Icon(Icons.switch_camera),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
