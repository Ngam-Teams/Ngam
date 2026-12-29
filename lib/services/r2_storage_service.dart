import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

// =============================================================================
// R2StorageService — Muat naik ke Cloudflare R2 melalui PRESIGNED URL.
// Kunci R2 hanya wujud dalam Supabase Edge Function `r2-presign` (secrets),
// TIDAK dibundel dalam aplikasi. Fallback automatik ke Supabase Storage.
// =============================================================================

class R2UploadProgress {
  final int bytesSent;
  final int totalBytes;
  final double progress; // 0.0 to 1.0

  R2UploadProgress({
    required this.bytesSent,
    required this.totalBytes,
    required this.progress,
  });
}

class R2StorageService {
  static final R2StorageService _instance = R2StorageService._internal();
  factory R2StorageService() => _instance;
  R2StorageService._internal();

  /// Konfigurasi R2 diuruskan di pelayan, jadi sentiasa tersedia kepada klien.
  bool get isConfigured => true;

  /// Muat naik fail media (Gambar / Video / Dokumen) ke Cloudflare R2.
  /// Mengembalikan URL awam fail tersebut.
  Future<String> uploadMedia({
    required Uint8List bytes,
    required String fileName,
    String folder = 'feed',
    required String mimeType,
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(0.05);
    String objectKey =
        '$folder/${DateTime.now().millisecondsSinceEpoch}_${fileName.hashCode.abs()}.${_ext(fileName, mimeType)}';

    try {
      final res = await Supabase.instance.client.functions.invoke(
        'r2-presign',
        body: {'folder': folder, 'fileName': fileName, 'mimeType': mimeType},
      );
      final data = res.data is String ? jsonDecode(res.data as String) : res.data;
      final uploadUrl = data['uploadUrl'] as String?;
      final publicUrl = data['publicUrl'] as String?;
      final signedContentType =
          (data['contentType'] as String?)?.trim().isNotEmpty == true
              ? (data['contentType'] as String).trim()
              : mimeType;
      objectKey = (data['objectKey'] as String?) ?? objectKey;
      if (uploadUrl == null ||
          publicUrl == null ||
          publicUrl.toLowerCase().contains('.r2.cloudflarestorage.com')) {
        throw Exception('presign/publicUrl tidak sah');
      }

      onProgress?.call(0.2);
      final response = await http.put(
        Uri.parse(uploadUrl),
        headers: {'Content-Type': signedContentType},
        body: bytes,
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        onProgress?.call(1.0);
        return publicUrl;
      }
      debugPrint('[R2StorageService] PUT R2 gagal (${response.statusCode}), beralih ke Supabase Storage...');
    } catch (e) {
      debugPrint('[R2StorageService] R2 presign/PUT gagal ($e), beralih ke Supabase Storage...');
    }

    // Fallback automatik ke Supabase Storage (business-assets -> chat_images)
    final storage = Supabase.instance.client.storage;
    for (final bucket in const ['business-assets', 'chat_images']) {
      try {
        await storage.from(bucket).uploadBinary(
              objectKey,
              bytes,
              fileOptions: FileOptions(contentType: mimeType, upsert: true),
            );
        onProgress?.call(1.0);
        return storage.from(bucket).getPublicUrl(objectKey);
      } catch (storageErr) {
        debugPrint('[R2StorageService] Supabase Storage bucket "$bucket" gagal: $storageErr');
      }
    }

    throw Exception('Gagal memuat naik fail media ke storan awan.');
  }

  /// Padam satu fail media daripada Cloudflare R2 (selamat jika bukan URL R2 / gagal rangkaian).
  Future<void> deleteMedia(String url) => deleteMediaBatch([url]);

  /// Padam sekumpulan fail media daripada Cloudflare R2 secara senyap melalui `r2-presign`.
  Future<void> deleteMediaBatch(Iterable<String> urls) async {
    final cleanUrls = urls
        .map((u) => u.trim())
        .where((u) => u.startsWith('http://') || u.startsWith('https://'))
        .toSet()
        .toList();
    if (cleanUrls.isEmpty) return;

    try {
      await Supabase.instance.client.functions.invoke(
        'r2-presign',
        body: {'action': 'delete', 'urls': cleanUrls},
      );
    } catch (e) {
      debugPrint('[R2StorageService] R2 deleteMediaBatch gagal ($e)');
    }
  }

  static String _ext(String fileName, String mimeType) {
    if (fileName.contains('.')) {
      final e = fileName.split('.').last.toLowerCase();
      if (RegExp(r'^[a-z0-9]{2,5}$').hasMatch(e)) return e;
    }
    if (mimeType.contains('video')) return 'mp4';
    if (mimeType.contains('png')) return 'png';
    return 'jpg';
  }
}
