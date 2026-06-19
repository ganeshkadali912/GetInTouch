// lib/about_us_page.dart
import 'package:flutter/material.dart';
import 'package:getintouch/main.dart'; // For AppColors

class AboutUsPage extends StatelessWidget {
  const AboutUsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('About Us', style: TextStyle(color: Colors.white)),
        backgroundColor: AppColors.primary,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      backgroundColor: AppColors.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Welcome to GetInTouch!',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'GetInTouch is a next-generation social and messaging platform, blending privacy, creativity, and community. Whether you want to connect with friends, share moments, or discover new creators, GetInTouch brings it all together.',
              style: TextStyle(fontSize: 16, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 24),
            Text(
              '🔓 Two Types of GetInTouch',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            _buildFeatureBullet(
              'Public GetInTouch: Discoverable by anyone, ideal for creators and communities.',
            ),
            _buildFeatureBullet(
              'Private GetInTouch: Only visible to approved friends, for enhanced privacy.',
            ),
            const SizedBox(height: 16),
            Text(
              '🆔 Unique GetInTouch ID',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            _buildFeatureBullet(
              'Every user has a unique handle like @alex_4912 for search, sharing, and identity.',
            ),
            const SizedBox(height: 16),
            Text(
              '🔑 Core Features',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            _buildFeatureBullet(
              'Authentication: Phone/email sign-up, OTP verification, profile setup.',
            ),
            _buildFeatureBullet(
              'Real-time Chat: 1-on-1 & group messaging, reactions, voice notes, E2E encryption.',
            ),
            _buildFeatureBullet(
              'Message Streaks: Track daily interactions with friends, visual streak counter.',
            ),
            _buildFeatureBullet(
              'Vibes: 60-character posts visible for 24 hours, reply via DM.',
            ),
            _buildFeatureBullet(
              'Flows: Short vertical videos (up to 60s), likes, comments, music, creator tools.',
            ),
            _buildFeatureBullet(
              'Moments: Disappearing photos/videos (24h), viewer list, creative Glory filters.',
            ),
            _buildFeatureBullet(
              'Media Sharing: Send images, videos, docs, locations, with optional disappearing media.',
            ),
            _buildFeatureBullet(
              'Voice & Video Calls: 1-on-1 and group calls, missed call alerts.',
            ),
            _buildFeatureBullet(
              'Video Call Filters: Real-time AR masks, beauty filters, backgrounds.',
            ),
            _buildFeatureBullet(
              'Glory Filters: Snapchat-style AR camera filters, seasonal packs, creator mode.',
            ),
            _buildFeatureBullet(
              'Notifications: For chats, streaks, calls, Moments, Flows, Vibes.',
            ),
            _buildFeatureBullet(
              'Privacy & Security: Public/private profiles, block/report, 2FA, disappearing messages.',
            ),
            _buildFeatureBullet(
              'Inspired UI/UX: WhatsApp tabs, Instagram Flows/Vibes, Telegram speed, Snapchat filters.',
            ),
            _buildFeatureBullet(
              'Search: Find users, messages, groups by ID or name.',
            ),
            _buildFeatureBullet(
              'Cloud Sync: Multi-device login, online/last seen, saved media gallery.',
            ),
            const SizedBox(height: 24),
            Text(
              'Thank you for being a part of our community!',
              style: TextStyle(
                fontSize: 16,
                fontStyle: FontStyle.italic,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _buildFeatureBullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.check_circle_outline,
            size: 18,
            color: AppColors.secondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 15,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
