import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Represents either a royalty-free library track (`feed_music_tracks`) or
/// an original sound derived from an existing Feed video post.
class FeedMusicTrack {
  final String id;
  final String title;
  final String artist;
  final String audioUrl;
  final String coverUrl;
  final int startSeconds;
  final int durationSeconds;
  final String mood;
  final int useCount;
  final bool isOriginalSound;
  final String? sourcePostId;

  const FeedMusicTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.audioUrl,
    this.coverUrl = '',
    this.startSeconds = 0,
    this.durationSeconds = 30,
    this.mood = 'trending',
    this.useCount = 1,
    this.isOriginalSound = false,
    this.sourcePostId,
  });

  String get formattedDuration {
    final m = durationSeconds ~/ 60;
    final s = (durationSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  factory FeedMusicTrack.fromTrackRow(Map<String, dynamic> row) {
    return FeedMusicTrack(
      id: (row['id'] ?? '').toString(),
      title: (row['title'] ?? 'Ngam Audio').toString(),
      artist: (row['artist'] ?? 'Ngam Audio').toString(),
      audioUrl: (row['audio_url'] ?? '').toString(),
      coverUrl: (row['cover_url'] ?? '').toString(),
      startSeconds: (row['clip_start_seconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (row['duration_seconds'] as num?)?.toInt() ?? 30,
      mood: (row['mood'] ?? 'trending').toString(),
      useCount: (row['use_count'] as num?)?.toInt() ?? 0,
      isOriginalSound: false,
    );
  }

  factory FeedMusicTrack.fromSavedRow(Map<String, dynamic> row) {
    final tid = (row['track_id'] ?? '').toString();
    final isOrig = tid.startsWith('original:');
    return FeedMusicTrack(
      id: tid,
      title: (row['track_title'] ?? 'Ngam Audio').toString(),
      artist: (row['track_artist'] ?? 'Ngam Audio').toString(),
      audioUrl: (row['audio_url'] ?? '').toString(),
      coverUrl: (row['cover_url'] ?? '').toString(),
      isOriginalSound: isOrig,
      sourcePostId: isOrig ? tid.substring('original:'.length) : null,
    );
  }

  /// Derives a track from a Feed post map (uses attached library track if any,
  /// otherwise falls back to the post's Original Sound).
  factory FeedMusicTrack.fromFeedPost(
    Map<String, dynamic> post, {
    required String originalSoundPrefix,
  }) {
    final String postId = (post['id'] ?? '').toString();
    final String shopHandle = (post['shopHandle'] ?? post['shopName'] ?? '@ngam').toString();
    final String shopAvatar = (post['shopAvatar'] ?? post['avatar'] ?? '').toString();
    final String musicTrackId = (post['music_track_id'] ?? post['musicTrackId'] ?? '').toString();
    final String musicTitle = (post['music_title'] ?? post['musicTitle'] ?? '').toString();
    final String musicArtist = (post['music_artist'] ?? post['musicArtist'] ?? '').toString();
    final String musicAudioUrl = (post['music_audio_url'] ?? post['musicAudioUrl'] ?? '').toString();
    final int musicStartSec = (post['music_start_seconds'] as num?)?.toInt() ?? 0;
    final int musicDurSec = (post['music_duration_seconds'] as num?)?.toInt() ?? 30;

    if (musicTrackId.isNotEmpty || musicTitle.isNotEmpty) {
      return FeedMusicTrack(
        id: musicTrackId.isNotEmpty ? musicTrackId : 'original:$postId',
        title: musicTitle.isNotEmpty ? musicTitle : '$originalSoundPrefix - $shopHandle',
        artist: musicArtist.isNotEmpty ? musicArtist : shopHandle,
        audioUrl: musicAudioUrl.isNotEmpty ? musicAudioUrl : _extractPostMediaUrl(post),
        coverUrl: shopAvatar,
        startSeconds: musicStartSec,
        durationSeconds: musicDurSec > 0 ? musicDurSec : 30,
        isOriginalSound: musicTrackId.isEmpty,
        sourcePostId: musicTrackId.isEmpty ? postId : null,
      );
    }

    return FeedMusicTrack(
      id: 'original:$postId',
      title: '$originalSoundPrefix - $shopHandle',
      artist: shopHandle,
      audioUrl: _extractPostMediaUrl(post),
      coverUrl: shopAvatar,
      isOriginalSound: true,
      sourcePostId: postId,
    );
  }

  static String _extractPostMediaUrl(Map<String, dynamic> post) {
    final items = post['mediaItems'];
    if (items is List && items.isNotEmpty && items.first is Map) {
      final u = (items.first['url'] ?? '').toString().trim();
      if (u.isNotEmpty) return u;
    }
    return (post['image'] ?? post['media_url'] ?? '').toString().trim();
  }
}

class FeedMusicService {
  static SupabaseClient get _db => Supabase.instance.client;

  /// Fetch active royalty-free tracks from `feed_music_tracks`.
  static Future<List<FeedMusicTrack>> fetchLibraryTracks({String? query}) async {
    try {
      final rows = await _db
          .from('feed_music_tracks')
          .select()
          .eq('is_active', true)
          .order('use_count', ascending: false)
          .order('created_at', ascending: false)
          .limit(60);

      var list = (rows as List)
          .map((e) => FeedMusicTrack.fromTrackRow(Map<String, dynamic>.from(e as Map)))
          .toList();

      final q = (query ?? '').trim().toLowerCase();
      if (q.isNotEmpty) {
        list = list
            .where((t) =>
                t.title.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q) ||
                t.mood.toLowerCase().contains(q))
            .toList();
      }
      return list;
    } catch (e) {
      debugPrint('[FeedMusicService] fetchLibraryTracks notice: $e');
      return [];
    }
  }

  /// Fetch current user's saved sounds/tracks.
  static Future<List<FeedMusicTrack>> fetchSavedTracks() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    try {
      final rows = await _db
          .from('saved_feed_music')
          .select()
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .limit(60);
      return (rows as List)
          .map((e) => FeedMusicTrack.fromSavedRow(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      debugPrint('[FeedMusicService] fetchSavedTracks notice: $e');
      return [];
    }
  }

  static Future<bool> isTrackSaved(String trackId) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || trackId.isEmpty) return false;
    try {
      final rows = await _db
          .from('saved_feed_music')
          .select('id')
          .eq('user_id', uid)
          .eq('track_id', trackId)
          .limit(1);
      return (rows as List).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> toggleSaveTrack(FeedMusicTrack track) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return false;
    try {
      final exists = await isTrackSaved(track.id);
      if (exists) {
        await _db
            .from('saved_feed_music')
            .delete()
            .eq('user_id', uid)
            .eq('track_id', track.id);
        return false;
      } else {
        await _db.from('saved_feed_music').upsert({
          'user_id': uid,
          'track_id': track.id,
          'track_title': track.title,
          'track_artist': track.artist,
          'audio_url': track.audioUrl,
          'cover_url': track.coverUrl,
        }, onConflict: 'user_id,track_id');
        return true;
      }
    } catch (e) {
      debugPrint('[FeedMusicService] toggleSaveTrack error: $e');
      rethrow;
    }
  }

  /// Fetch feed posts that use the given track (or the source post for original sound).
  static Future<List<Map<String, dynamic>>> fetchPostsUsingTrack(FeedMusicTrack track) async {
    try {
      if (!track.isOriginalSound && track.id.length > 20) {
        final rows = await _db
            .from('feed_posts')
            .select('id, caption, media_url, media_type, views_count, likes_count, created_at')
            .eq('music_track_id', track.id)
            .order('created_at', ascending: false)
            .limit(30);
        return (rows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      if (track.sourcePostId != null && track.sourcePostId!.isNotEmpty) {
        final rows = await _db
            .from('feed_posts')
            .select('id, caption, media_url, media_type, views_count, likes_count, created_at')
            .eq('id', track.sourcePostId!)
            .limit(1);
        return (rows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[FeedMusicService] fetchPostsUsingTrack notice: $e');
    }
    return [];
  }
}
