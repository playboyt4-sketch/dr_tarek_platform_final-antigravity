import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/entities/device_info.dart';
import '../../domain/repositories/device_binding_repository.dart';
import '../datasources/device_binding_remote_data_source.dart';
import '../datasources/device_info_data_source.dart';

class DeviceBindingRepositoryImpl implements DeviceBindingRepository {
  static const String _cachePrefix = 'cached_device_auth_v1_';
  static const Duration _offlineGracePeriod = Duration(days: 120);

  final DeviceInfoDataSource deviceInfoDataSource;
  final DeviceBindingRemoteDataSource remoteDataSource;
  final FlutterSecureStorage _secureStorage;

  const DeviceBindingRepositoryImpl({
    required this.deviceInfoDataSource,
    required this.remoteDataSource,
    FlutterSecureStorage secureStorage = const FlutterSecureStorage(),
  }) : _secureStorage = secureStorage;

  @override
  Future<DeviceInfo> getDeviceInfo() {
    return deviceInfoDataSource.getDeviceInfo();
  }

  @override
  Future<bool> validateDevice({
    required String userId,
    required DeviceInfo deviceInfo,
  }) async {
    // Fast-path when completely offline: allow previously verified device
    // within the offline grace period so students can open Offline Mode
    // lectures without internet.
    if (!kIsWeb) {
      try {
        final connectivity = await Connectivity().checkConnectivity();
        final isOffline = connectivity.isEmpty ||
            connectivity.every((c) => c == ConnectivityResult.none);
        if (isOffline) {
          final cachedOk = await _hasValidOfflineCache(
            userId: userId,
            deviceId: deviceInfo.deviceId,
          );
          if (cachedOk) return true;
        }
      } catch (_) {}
    }

    try {
      final allowed = await remoteDataSource
          .validateDevice(userId: userId, deviceInfo: deviceInfo)
          .timeout(const Duration(seconds: 12));
      if (allowed) {
        await _saveOfflineCache(userId: userId, deviceId: deviceInfo.deviceId);
      } else {
        await clearOfflineCache(userId: userId);
      }
      return allowed;
    } catch (error) {
      if (_isRevocationOrAuthError(error)) {
        await clearOfflineCache(userId: userId);
        rethrow;
      }
      if (!kIsWeb && _isNetworkTransportError(error)) {
        final cachedOk = await _hasValidOfflineCache(
          userId: userId,
          deviceId: deviceInfo.deviceId,
        );
        if (cachedOk) return true;
      }
      rethrow;
    }
  }

  Future<void> clearOfflineCache({required String userId}) async {
    try {
      await _secureStorage.delete(key: '$_cachePrefix$userId');
    } catch (_) {}
  }

  Future<void> _saveOfflineCache({
    required String userId,
    required String deviceId,
  }) async {
    if (kIsWeb) return;
    try {
      await _secureStorage.write(
        key: '$_cachePrefix$userId',
        value: jsonEncode(<String, dynamic>{
          'userId': userId,
          'deviceId': deviceId,
          'verifiedAt': DateTime.now().toIso8601String(),
        }),
      );
    } catch (_) {}
  }

  Future<bool> _hasValidOfflineCache({
    required String userId,
    required String deviceId,
  }) async {
    try {
      final raw = await _secureStorage.read(key: '$_cachePrefix$userId');
      if (raw == null || raw.isEmpty) return false;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return false;
      if (decoded['userId'] != userId || decoded['deviceId'] != deviceId) {
        return false;
      }
      final verifiedAt = DateTime.tryParse(
        (decoded['verifiedAt'] as String?) ?? '',
      );
      if (verifiedAt == null) return false;
      return DateTime.now().difference(verifiedAt) <= _offlineGracePeriod;
    } catch (_) {
      return false;
    }
  }

  static bool _isRevocationOrAuthError(Object error) {
    if (error is FirebaseFunctionsException) {
      return error.code == 'permission-denied' ||
          error.code == 'unauthenticated' ||
          error.code == 'failed-precondition';
    }
    return false;
  }

  static bool _isNetworkTransportError(Object error) {
    if (error is TimeoutException ||
        error is SocketException ||
        error is HttpException) {
      return true;
    }
    if (error is FirebaseFunctionsException) {
      return error.code == 'unavailable' ||
          error.code == 'deadline-exceeded' ||
          error.code == 'unknown' ||
          error.code == 'internal';
    }
    return false;
  }
}
