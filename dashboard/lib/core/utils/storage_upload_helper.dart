import 'dart:async';

import 'package:firebase_storage/firebase_storage.dart';

import '../widgets/web_file_drop.dart';

/// Resolves a MIME type for common dashboard image, PDF, and attachment files.
String inferDashboardMimeType(String fileName, {String? fallback}) {
  final String lower = fileName.trim().toLowerCase();
  final int dot = lower.lastIndexOf('.');
  final String ext = dot >= 0 ? lower.substring(dot + 1) : '';
  return switch (ext) {
    'pdf' => 'application/pdf',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' =>
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'zip' => 'application/zip',
    'rar' => 'application/vnd.rar',
    'txt' => 'text/plain',
    _ => fallback ?? 'application/octet-stream',
  };
}

/// Uploads [file] bytes to Firebase Storage under `[folder]/<timestamp>_<safeName>`
/// and returns its public download URL.
Future<String> uploadDashboardFileToStorage({
  required String folder,
  required DroppedFileData file,
  String? contentType,
}) async {
  final String rawName = file.name.trim();
  final int dot = rawName.lastIndexOf('.');
  final String ext = dot > 0 ? rawName.substring(dot).toLowerCase() : '';
  final String base = (dot > 0 ? rawName.substring(0, dot) : rawName)
      .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  final String resolvedType =
      contentType ?? inferDashboardMimeType(file.name);
  final String safeName =
      '${base.isEmpty ? 'file' : base}${ext.isEmpty ? (resolvedType == 'application/pdf' ? '.pdf' : '') : ext}';
  final String storagePath =
      '$folder/${DateTime.now().millisecondsSinceEpoch}_$safeName';
  final FirebaseStorage storage = FirebaseStorage.instance;
  try {
    storage.setMaxUploadRetryTime(const Duration(seconds: 25));
    storage.setMaxOperationRetryTime(const Duration(seconds: 25));
  } catch (_) {}
  final Reference storageRef = storage.ref().child(storagePath);
  final UploadTask task = storageRef.putData(
    file.bytes,
    SettableMetadata(contentType: resolvedType),
  );
  try {
    await task.timeout(const Duration(seconds: 90));
  } on TimeoutException {
    unawaited(task.cancel().catchError((_) => false));
    rethrow;
  }
  return storageRef.getDownloadURL().timeout(const Duration(seconds: 25));
}
