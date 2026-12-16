import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/validators/egyptian_phone.dart';

/// Storage key for the login "Remember me" choice (default true = current
/// behavior: the Firebase session survives app restarts).
const String rememberMePrefsKey = 'remember_me';

/// Prefix for per-account encrypted credentials in [FlutterSecureStorage].
const String biometricCredentialKeyPrefix = 'biometric_cred_';

/// Key storing the most recently enrolled/signed-in phone number for one-tap
/// Face ID login without typing the phone number.
const String biometricLastUsedPhoneKey = 'biometric_last_phone';

const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: true),
  iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
);

/// Builds the deterministic secure-storage key for a normalized Egyptian phone.
String biometricCredentialKey(String rawPhone) {
  final normalized = normalizeEgyptianPhone(rawPhone);
  return '$biometricCredentialKeyPrefix$normalized';
}

/// Encrypted credential payload stored per Egyptian mobile number on-device.
class SavedAccountCredential {
  final String phoneNumber;
  final String password;
  final bool biometricEnabled;

  const SavedAccountCredential({
    required this.phoneNumber,
    required this.password,
    this.biometricEnabled = true,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'phone': phoneNumber,
        'password': password,
        'biometricEnabled': biometricEnabled,
      };

  static SavedAccountCredential? tryParse(
    String rawJson, {
    required String fallbackPhone,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final password = decoded['password'] as String?;
      if (password == null || password.isEmpty) return null;
      final phone = normalizeEgyptianPhone(
        (decoded['phone'] as String?) ?? fallbackPhone,
      );
      if (!isValidEgyptianPhone(phone)) return null;
      return SavedAccountCredential(
        phoneNumber: phone,
        password: password,
        biometricEnabled: decoded['biometricEnabled'] != false,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Multi-account secure storage contract for per-phone biometric login.
abstract interface class BiometricCredentialStore {
  Future<SavedAccountCredential?> readCredential(String rawPhone);

  Future<SavedAccountCredential?> readLatestCredential();

  Future<void> saveCredential({
    required String rawPhone,
    required String password,
    bool biometricEnabled = true,
  });

  Future<void> updatePasswordIfSaved({
    required String rawPhone,
    required String newPassword,
  });

  Future<void> deleteCredential(String rawPhone);
}

/// Production implementation storing each account under its own encrypted key
/// (`biometric_cred_{normalizedPhone}`) inside [FlutterSecureStorage], so
/// multiple student accounts can coexist safely on the same device.
class SecureBiometricCredentialStore implements BiometricCredentialStore {
  final FlutterSecureStorage storage;

  const SecureBiometricCredentialStore({
    this.storage = _secureStorage,
  });

  @override
  Future<SavedAccountCredential?> readCredential(String rawPhone) async {
    final normalized = normalizeEgyptianPhone(rawPhone);
    if (!isValidEgyptianPhone(normalized)) return null;
    try {
      final raw = await storage.read(key: biometricCredentialKey(normalized));
      if (raw == null || raw.isEmpty) return null;
      return SavedAccountCredential.tryParse(raw, fallbackPhone: normalized);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SavedAccountCredential?> readLatestCredential() async {
    try {
      final lastPhone = await storage.read(key: biometricLastUsedPhoneKey);
      if (lastPhone != null && lastPhone.isNotEmpty) {
        final direct = await readCredential(lastPhone);
        if (direct != null &&
            direct.biometricEnabled &&
            direct.password.isNotEmpty) {
          return direct;
        }
      }
      final all = await storage.readAll();
      for (final entry in all.entries) {
        if (!entry.key.startsWith(biometricCredentialKeyPrefix)) continue;
        final fallbackPhone =
            entry.key.substring(biometricCredentialKeyPrefix.length);
        final parsed = SavedAccountCredential.tryParse(
          entry.value,
          fallbackPhone: fallbackPhone,
        );
        if (parsed != null &&
            parsed.biometricEnabled &&
            parsed.password.isNotEmpty) {
          await storage.write(
            key: biometricLastUsedPhoneKey,
            value: parsed.phoneNumber,
          );
          return parsed;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveCredential({
    required String rawPhone,
    required String password,
    bool biometricEnabled = true,
  }) async {
    final normalized = normalizeEgyptianPhone(rawPhone);
    if (!isValidEgyptianPhone(normalized) || password.isEmpty) return;
    try {
      final cred = SavedAccountCredential(
        phoneNumber: normalized,
        password: password,
        biometricEnabled: biometricEnabled,
      );
      await storage.write(
        key: biometricCredentialKey(normalized),
        value: jsonEncode(cred.toJson()),
      );
      if (biometricEnabled) {
        await storage.write(
          key: biometricLastUsedPhoneKey,
          value: normalized,
        );
      }
    } catch (_) {
      // Best-effort — login must never fail because of local keychain I/O.
    }
  }

  @override
  Future<void> updatePasswordIfSaved({
    required String rawPhone,
    required String newPassword,
  }) async {
    final normalized = normalizeEgyptianPhone(rawPhone);
    if (!isValidEgyptianPhone(normalized) || newPassword.isEmpty) return;
    final existing = await readCredential(normalized);
    if (existing == null) return;
    await saveCredential(
      rawPhone: normalized,
      password: newPassword,
      biometricEnabled: existing.biometricEnabled,
    );
  }

  @override
  Future<void> deleteCredential(String rawPhone) async {
    final normalized = normalizeEgyptianPhone(rawPhone);
    if (!isValidEgyptianPhone(normalized)) return;
    try {
      await storage.delete(key: biometricCredentialKey(normalized));
      final lastPhone = await storage.read(key: biometricLastUsedPhoneKey);
      if (lastPhone == normalized) {
        await storage.delete(key: biometricLastUsedPhoneKey);
      }
    } catch (_) {}
  }
}

final biometricCredentialStoreProvider = Provider<BiometricCredentialStore>(
  (ref) => const SecureBiometricCredentialStore(),
);

/// Reads the persisted "Remember me" choice (true when unset).
Future<bool> loadRememberMeChoice() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(rememberMePrefsKey) ?? true;
  } catch (_) {
    return true;
  }
}

/// Persists the login "Remember me" choice. Best-effort, never throws.
Future<void> saveRememberMeChoice(bool rememberMe) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(rememberMePrefsKey, rememberMe);
  } catch (_) {
    // Persistence is a convenience — login must never fail because of it.
  }
}
