import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/pengaturan_warung_model.dart';
import '../models/pengguna_model.dart';
import 'storage_scope.dart';

class AuthLoginResult {
  final PenggunaModel? user;
  final String? errorMessage;
  final String? suggestedRole;

  const AuthLoginResult({
    this.user,
    this.errorMessage,
    this.suggestedRole,
  });

  bool get isSuccess => user != null;
}

class AuthService {
  static const String _supabaseUrl = 'https://vcdqvxuwpxdbadavjwym.supabase.co';
  static const String _supabaseAnonKey =
      'sb_publishable_ahrFUu2QiZuNveLHFFcKoQ_EkswUutm';

  SupabaseClient get _client => Supabase.instance.client;

  static const String _keyActiveSession = 'simwar_active_session_v1';
  static const String _keyLocalAccounts = 'simwar_local_accounts_v1';
  static const String _keyRegisteredPemilikPhone = 'simwar_reg_pemilik_hp_v1';
  static const String _keyRegisteredPenjagaPhone = 'simwar_reg_penjaga_hp_v1';

  static String get _activeScopeKey => StorageScope.activeScope;
  static String get activeScopeKey => StorageScope.activeScope;

  static String normalizePhone(String phone) {
    return phone.replaceAll(RegExp(r'\s+|-|\(|\)'), '').trim();
  }

  /// Menghasilkan variasi format nomor HP Indonesia yang ekuivalen (08..., 628..., +628...)
  /// agar login dan lupa sandi tetap cocok meski berbeda awalan.
  static List<String> phoneVariants(String phone) {
    final clean = normalizePhone(phone);
    if (clean.isEmpty) return const [];
    final digits = clean.replaceAll(RegExp(r'[^0-9]'), '');
    final set = <String>{clean};
    if (digits.isNotEmpty) {
      set.add(digits);
      if (digits.startsWith('0') && digits.length > 1) {
        final tail = digits.substring(1);
        set.add('62$tail');
        set.add('+62$tail');
      } else if (digits.startsWith('62') && digits.length > 2) {
        final tail = digits.substring(2);
        set.add('0$tail');
        set.add('+$digits');
      } else if (digits.startsWith('8')) {
        set.add('0$digits');
        set.add('62$digits');
        set.add('+62$digits');
      }
    }
    return set.toList();
  }

  static bool isSamePhone(String a, String b) {
    final va = phoneVariants(a);
    final vb = phoneVariants(b);
    if (va.isEmpty || vb.isEmpty) return false;
    return va.any(vb.contains);
  }

  static String computeScopeKey(PenggunaModel user) {
    final clean = normalizePhone(user.effectiveOwnerPhone)
        .replaceAll(RegExp(r'[^0-9a-zA-Z_]'), '');
    return clean.isNotEmpty ? clean : 'default';
  }

  static void setActiveScopeForUser(PenggunaModel user) {
    StorageScope.setScope(user.effectiveOwnerPhone);
  }

  static void clearScope() {
    StorageScope.clear();
  }

  static String scopedKey(String baseKey) => StorageScope.key(baseKey);

  /// Ambil sesi pengguna yang masih aktif (untuk auto-login ke dashboard)
  Future<PenggunaModel?> getActiveSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyActiveSession);
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is Map) {
          final user = PenggunaModel.fromMap(Map<String, dynamic>.from(decoded));
          setActiveScopeForUser(user);
          return user;
        }
      }
    } catch (e) {
      debugPrint('Gagal membaca sesi aktif: $e');
    }
    return null;
  }

  /// Simpan sesi aktif agar saat membuka aplikasi lagi langsung ke Dashboard
  Future<void> saveActiveSession(PenggunaModel user) async {
    try {
      setActiveScopeForUser(user);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyActiveSession, jsonEncode(user.toMap()));
      await _saveRegisteredPhoneForRole(user.peran, user.nomorHp);
    } catch (e) {
      debugPrint('Gagal menyimpan sesi aktif: $e');
    }
  }

  /// Hapus sesi aktif saat pengguna menekan Logout
  Future<void> clearActiveSession() async {
    try {
      clearScope();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyActiveSession);
    } catch (e) {
      debugPrint('Gagal menghapus sesi aktif: $e');
    }
  }

  Future<void> _saveRegisteredPhoneForRole(String peran, String nomorHp) async {
    final cleanHp = normalizePhone(nomorHp);
    if (cleanHp.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (peran.toLowerCase() == 'pemilik') {
      await prefs.setString(_keyRegisteredPemilikPhone, cleanHp);
    } else {
      await prefs.setString(_keyRegisteredPenjagaPhone, cleanHp);
    }
  }

  /// Ambil nomor HP terakhir yang pernah didaftarkan / login untuk peran tertentu
  Future<String> getRegisteredPhone(String peran) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = peran.toLowerCase() == 'pemilik'
          ? _keyRegisteredPemilikPhone
          : _keyRegisteredPenjagaPhone;
      return prefs.getString(key) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Simpan atau perbarui akun di penyimpanan lokal + catat nomor HP terdaftar
  Future<void> saveLocalAccount({
    required PenggunaModel user,
    required String password,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = await _loadLocalAccountsRaw(prefs);
      final cleanHp = normalizePhone(user.nomorHp);

      final idx = list.indexWhere(
        (m) =>
            isSamePhone((m['nomor_hp'] ?? '').toString(), cleanHp) &&
            (m['peran'] ?? '').toString().toLowerCase() ==
                user.peran.toLowerCase(),
      );

      final existingPwd =
          idx != -1 ? (list[idx]['password'] ?? '').toString() : '';
      final effectivePwd =
          password.trim().isNotEmpty ? password.trim() : existingPwd;

      final entry = {
        ...user.toMap(),
        'nomor_hp': cleanHp,
        'password': effectivePwd,
      };

      if (idx != -1) {
        list[idx] = entry;
      } else {
        list.insert(0, entry);
      }

      await prefs.setString(_keyLocalAccounts, jsonEncode(list));
      await _saveRegisteredPhoneForRole(user.peran, cleanHp);
    } catch (e) {
      debugPrint('Gagal menyimpan akun lokal: $e');
    }
  }

  Future<List<Map<String, dynamic>>> _loadLocalAccountsRaw(
    SharedPreferences prefs,
  ) async {
    final jsonStr = prefs.getString(_keyLocalAccounts);
    if (jsonStr == null || jsonStr.isEmpty) return [];
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  /// Ambil daftar akun tim (penjaga/pemilik) milik warung aktif saat ini (Cloud + Lokal)
  Future<List<PenggunaModel>> getTeamAccounts({String? peranFilter}) async {
    final List<PenggunaModel> result = [];
    final currentScope = _activeScopeKey;

    void addIfMatch(PenggunaModel u) {
      if (peranFilter != null &&
          u.peran.toLowerCase() != peranFilter.toLowerCase()) {
        return;
      }
      if (currentScope != 'default' && computeScopeKey(u) != currentScope) {
        return;
      }
      final cleanHp = normalizePhone(u.nomorHp);
      final exists = result.any(
        (x) =>
            normalizePhone(x.nomorHp) == cleanHp &&
            x.peran.toLowerCase() == u.peran.toLowerCase(),
      );
      if (!exists) {
        result.add(u);
      }
    }

    // 1. Ambil dari Supabase Cloud jika kolom owner_phone sudah aktif
    if (currentScope.isNotEmpty && currentScope != 'default') {
      try {
        final cloudRows = await _client
            .from('pengguna')
            .select()
            .eq('owner_phone', currentScope)
            .eq('status_aktif', true);
        for (final row in cloudRows) {
          addIfMatch(PenggunaModel.fromMap(Map<String, dynamic>.from(row)));
        }
      } catch (_) {}
    }

    // 2. Gabungkan dengan cache akun lokal
    try {
      final prefs = await SharedPreferences.getInstance();
      final localRows = await _loadLocalAccountsRaw(prefs);
      for (var row in localRows) {
        addIfMatch(PenggunaModel.fromMap(row));
      }
    } catch (_) {}

    return result;
  }

  /// Daftarkan atau perbarui akun pengguna (Pemilik atau Penjaga)
  Future<PenggunaModel> registerOrUpdateAccount({
    required String nama,
    required String nomorHp,
    required String password,
    required String peran,
    String? namaWarung,
    String? ownerPhone,
  }) async {
    final cleanHp = normalizePhone(nomorHp);
    final roleTitle =
        peran.toLowerCase() == 'pemilik' ? 'Pemilik' : 'Penjaga';
    final effectiveOwner = roleTitle == 'Pemilik'
        ? cleanHp
        : normalizePhone(ownerPhone ?? _activeScopeKey);
    final effectiveWarung = (namaWarung != null && namaWarung.trim().isNotEmpty)
        ? namaWarung.trim()
        : PengaturanStore.instance.pengaturan.namaWarung;

    PenggunaModel? pengguna;

    try {
      final allRows = await _client
          .from('pengguna')
          .select()
          .ilike('peran', roleTitle)
          .timeout(const Duration(seconds: 10));
      Map<String, dynamic>? existing;
      for (final r in allRows) {
        if (isSamePhone((r['nomor_hp'] ?? '').toString(), cleanHp)) {
          existing = Map<String, dynamic>.from(r);
          break;
        }
      }

      final fullPayload = {
        'nama': nama.trim(),
        'password': password.trim(),
        'peran': roleTitle,
        'status_aktif': true,
        'owner_phone': effectiveOwner,
        'nama_warung': effectiveWarung,
      };
      final legacyPayload = {
        'nama': nama.trim(),
        'password': password.trim(),
        'peran': roleTitle,
        'status_aktif': true,
      };

      Map<String, dynamic> dbRow;
      if (existing != null) {
        final existingId = existing['id_pengguna'];
        try {
          dbRow = await _client
              .from('pengguna')
              .update(fullPayload)
              .eq('id_pengguna', existingId)
              .select()
              .single();
        } catch (_) {
          dbRow = await _client
              .from('pengguna')
              .update(legacyPayload)
              .eq('id_pengguna', existingId)
              .select()
              .single();
        }
      } else {
        try {
          dbRow = await _client
              .from('pengguna')
              .insert({'nomor_hp': cleanHp, ...fullPayload})
              .select()
              .single();
        } catch (_) {
          dbRow = await _client
              .from('pengguna')
              .insert({'nomor_hp': cleanHp, ...legacyPayload})
              .select()
              .single();
        }
      }

      pengguna = PenggunaModel.fromMap({
        ...dbRow,
        'nama_warung': (dbRow['nama_warung'] ?? effectiveWarung).toString(),
        'owner_phone': (dbRow['owner_phone'] ?? effectiveOwner).toString(),
      });
    } catch (e) {
      debugPrint('Gagal registrasi ke Supabase SDK, coba HTTP REST langsung: $e');
      try {
        final payload = {
          'nomor_hp': cleanHp,
          'nama': nama.trim(),
          'password': password.trim(),
          'peran': roleTitle,
          'status_aktif': true,
          'owner_phone': effectiveOwner,
          'nama_warung': effectiveWarung,
        };
        final res = await http.post(
          Uri.parse('$_supabaseUrl/rest/v1/pengguna'),
          headers: const {
            'apikey': _supabaseAnonKey,
            'Authorization': 'Bearer $_supabaseAnonKey',
            'Content-Type': 'application/json',
            'Prefer': 'return=representation',
          },
          body: jsonEncode(payload),
        ).timeout(const Duration(seconds: 10));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = jsonDecode(res.body);
          if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
            final dbRow = Map<String, dynamic>.from(decoded.first as Map);
            pengguna = PenggunaModel.fromMap({
              ...dbRow,
              'nama_warung': (dbRow['nama_warung'] ?? effectiveWarung).toString(),
              'owner_phone': (dbRow['owner_phone'] ?? effectiveOwner).toString(),
            });
          }
        }
      } catch (e2) {
        debugPrint('Gagal registrasi via HTTP REST (simpan lokal): $e2');
      }
    }

    pengguna ??= PenggunaModel(
      id: 'USR-${DateTime.now().millisecondsSinceEpoch}',
      nama: nama.trim(),
      nomorHp: cleanHp,
      peran: roleTitle,
      statusAktif: true,
      namaWarung: effectiveWarung,
      ownerPhone: effectiveOwner,
    );

    await saveLocalAccount(user: pengguna, password: password.trim());
    return pengguna;
  }

  /// Perbarui profil &/atau password akun di Supabase dan lokal
  Future<PenggunaModel> updateProfileAndPassword({
    required PenggunaModel user,
    String? newPassword,
  }) async {
    final cleanHp = normalizePhone(user.nomorHp);
    final updatedUser = user.copyWith(nomorHp: cleanHp);
    final trimmedNewPwd = newPassword?.trim();

    try {
      final numId = int.tryParse(user.id);
      final payload = <String, dynamic>{
        'nama': updatedUser.nama,
        'nomor_hp': cleanHp,
        if (trimmedNewPwd != null && trimmedNewPwd.isNotEmpty)
          'password': trimmedNewPwd,
      };
      if (numId != null) {
        await _client.from('pengguna').update(payload).eq('id_pengguna', numId);
      } else {
        await _client.from('pengguna').update(payload).eq('nomor_hp', cleanHp);
      }
    } catch (e) {
      debugPrint('Gagal update profil ke Supabase: $e');
    }

    // Update di cache lokal
    final prefs = await SharedPreferences.getInstance();
    final list = await _loadLocalAccountsRaw(prefs);
    final idx = list.indexWhere(
      (m) =>
          (m['id'] ?? '').toString() == updatedUser.id ||
          isSamePhone((m['nomor_hp'] ?? '').toString(), cleanHp),
    );
    final oldPwd = idx != -1 ? (list[idx]['password'] ?? '').toString() : '';
    final pwdToSave =
        (trimmedNewPwd != null && trimmedNewPwd.isNotEmpty) ? trimmedNewPwd : oldPwd;
    await saveLocalAccount(user: updatedUser, password: pwdToSave);
    await saveActiveSession(updatedUser);
    return updatedUser;
  }

  /// Login dengan nomor HP, password, dan peran.
  /// Mengembalikan [PenggunaModel] jika cocok di Supabase atau cache akun terdaftar, null jika salah.
  Future<PenggunaModel?> login({
    required String nomorHp,
    required String password,
    required String peran,
  }) async {
    final result = await loginDetailed(
      nomorHp: nomorHp,
      password: password,
      peran: peran,
    );
    return result.user;
  }

  /// Login detail dengan diagnosa penyebab gagal (beda format +62/08, salah tab peran, salah sandi, atau offline).
  Future<AuthLoginResult> loginDetailed({
    required String nomorHp,
    required String password,
    required String peran,
  }) async {
    final cleanHp = normalizePhone(nomorHp);
    final targetRole = peran.toLowerCase().trim();
    final trimmedPwd = password.trim();

    bool passwordMatches(String stored) {
      return stored == password ||
          (trimmedPwd.isNotEmpty && stored.trim() == trimmedPwd);
    }

    final List<Map<String, dynamic>> cloudPhoneRows = [];
    bool cloudReached = false;
    String? cloudError;

    // 1A. Ambil data pengguna aktif dari Supabase SDK (filter di Dart agar kebal variasi +62/62/08 & encoding URL)
    List<Map<String, dynamic>> allCloudActiveRows = [];
    try {
      final rawRows = await _client
          .from('pengguna')
          .select()
          .eq('status_aktif', true)
          .timeout(const Duration(seconds: 10));
      cloudReached = true;
      for (final row in rawRows) {
        allCloudActiveRows.add(Map<String, dynamic>.from(row));
      }
    } catch (e) {
      cloudError = e.toString();
      debugPrint('Login Supabase SDK gagal, coba HTTP REST langsung: $e');
    }

    // 1B. Fallback langsung via HTTP REST jika Supabase SDK melempar error / socket stale setelah logout
    if (!cloudReached) {
      try {
        final uri = Uri.parse(
          '$_supabaseUrl/rest/v1/pengguna?select=*&status_aktif=eq.true',
        );
        final res = await http.get(
          uri,
          headers: const {
            'apikey': _supabaseAnonKey,
            'Authorization': 'Bearer $_supabaseAnonKey',
            'Accept': 'application/json',
          },
        ).timeout(const Duration(seconds: 10));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = jsonDecode(res.body);
          if (decoded is List) {
            cloudReached = true;
            cloudError = null;
            for (final item in decoded) {
              if (item is Map) {
                allCloudActiveRows.add(Map<String, dynamic>.from(item));
              }
            }
          }
        } else {
          cloudError = 'HTTP ${res.statusCode}';
        }
      } catch (e) {
        cloudError = e.toString();
        debugPrint('Login HTTP REST langsung juga gagal: $e');
      }
    }

    if (cloudReached) {
      for (final row in allCloudActiveRows) {
        final rowHp = (row['nomor_hp'] ?? '').toString();
        if (isSamePhone(rowHp, cleanHp)) {
          cloudPhoneRows.add(row);
        }
      }

      // Cari kecocokan peran + kata sandi
      Map<String, dynamic>? matchedRow;
      for (final row in cloudPhoneRows) {
        final rowPeran = (row['peran'] ?? '').toString().toLowerCase().trim();
        final rowPwd = (row['password'] ?? '').toString();
        if (rowPeran == targetRole && passwordMatches(rowPwd)) {
          matchedRow = row;
          break;
        }
      }

      if (matchedRow != null) {
        final rowHp =
            normalizePhone((matchedRow['nomor_hp'] ?? cleanHp).toString());
        String savedOwner = (matchedRow['owner_phone'] ?? '').toString().trim();
        String savedWarung =
            (matchedRow['nama_warung'] ?? '').toString().trim();

        final prefs = await SharedPreferences.getInstance();
        final localRows = await _loadLocalAccountsRaw(prefs);
        for (var row in localRows) {
          final lHp = (row['nomor_hp'] ?? '').toString();
          final lPeran = (row['peran'] ?? '').toString().toLowerCase().trim();
          if (isSamePhone(lHp, rowHp) && lPeran == targetRole) {
            if (savedOwner.isEmpty) {
              savedOwner = (row['owner_phone'] ?? '').toString();
            }
            if (savedWarung.isEmpty) {
              savedWarung = (row['nama_warung'] ?? '').toString();
            }
            break;
          }
        }
        // Fallback: jika Penjaga login di HP yang sudah punya akun Pemilik terdaftar, tautkan ke warung Pemilik tersebut
        if (targetRole != 'pemilik' && savedOwner.trim().isEmpty) {
          final regOwnerHp = prefs.getString(_keyRegisteredPemilikPhone) ?? '';
          if (regOwnerHp.trim().isNotEmpty) {
            savedOwner = normalizePhone(regOwnerHp);
          } else {
            for (var row in localRows) {
              if ((row['peran'] ?? '').toString().toLowerCase() == 'pemilik') {
                final hpPemilik =
                    normalizePhone((row['nomor_hp'] ?? '').toString());
                if (hpPemilik.isNotEmpty) {
                  savedOwner = hpPemilik;
                  if (savedWarung.isEmpty) {
                    savedWarung = (row['nama_warung'] ?? '').toString();
                  }
                  break;
                }
              }
            }
          }
        }
        final user = PenggunaModel.fromMap({
          ...matchedRow,
          if (savedWarung.isNotEmpty) 'nama_warung': savedWarung,
          'owner_phone': targetRole == 'pemilik' ? rowHp : savedOwner,
        });
        await saveLocalAccount(
          user: user,
          password: trimmedPwd.isNotEmpty ? trimmedPwd : password,
        );
        await saveActiveSession(user);
        return AuthLoginResult(user: user);
      }
    }

    // 2. Cek di cache akun terdaftar lokal (untuk mode offline / akun baru lokal)
    final List<Map<String, dynamic>> localPhoneRows = [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final localRows = await _loadLocalAccountsRaw(prefs);
      for (var row in localRows) {
        final rowHp = (row['nomor_hp'] ?? '').toString();
        final active = row['status_aktif'] != false;
        if (!active || !isSamePhone(rowHp, cleanHp)) continue;
        localPhoneRows.add(row);

        final rowPwd = (row['password'] ?? '').toString();
        final rowPeran = (row['peran'] ?? '').toString().toLowerCase().trim();

        if (rowPeran == targetRole && passwordMatches(rowPwd)) {
          final mapCopy = Map<String, dynamic>.from(row);
          if (targetRole != 'pemilik' &&
              (mapCopy['owner_phone'] ?? '').toString().trim().isEmpty) {
            final regOwnerHp = prefs.getString(_keyRegisteredPemilikPhone) ?? '';
            if (regOwnerHp.trim().isNotEmpty) {
              mapCopy['owner_phone'] = normalizePhone(regOwnerHp);
            }
          }
          final user = PenggunaModel.fromMap(mapCopy);
          await saveActiveSession(user);
          return AuthLoginResult(user: user);
        }
      }
    } catch (e) {
      debugPrint('Gagal membaca akun lokal saat login: $e');
    }

    // 3. Diagnosa pesan error yang akurat (jangan tutupi error server dengan cache lokal)
    if (!cloudReached) {
      final shortErr = (cloudError ?? 'koneksi bermasalah');
      final clipped =
          shortErr.length > 90 ? '${shortErr.substring(0, 90)}...' : shortErr;
      return AuthLoginResult(
        errorMessage:
            'Tidak dapat terhubung ke server SIMWAR ($clipped). Periksa internet Anda lalu coba lagi.',
      );
    }

    final allPhoneRows = [...cloudPhoneRows, ...localPhoneRows];
    if (allPhoneRows.isNotEmpty) {
      final hasSameRole = allPhoneRows.any(
        (r) => (r['peran'] ?? '').toString().toLowerCase().trim() == targetRole,
      );
      if (hasSameRole) {
        return AuthLoginResult(
          errorMessage:
              'Kata sandi salah untuk akun $peran ini. Periksa kembali atau gunakan "Lupa kata sandi?".',
        );
      }
      final otherRoleRaw = (allPhoneRows.first['peran'] ?? '').toString().trim();
      final actualRole =
          otherRoleRaw.toLowerCase() == 'pemilik' ? 'Pemilik' : 'Penjaga';
      return AuthLoginResult(
        errorMessage:
            'Nomor HP ini terdaftar sebagai $actualRole, bukan $peran. Silakan pilih tab $actualRole lalu masuk kembali.',
        suggestedRole: actualRole,
      );
    }

    return AuthLoginResult(
      errorMessage:
          'Nomor HP $cleanHp belum terdaftar di SIMWAR. Pastikan nomor benar atau daftar akun terlebih dahulu.',
    );
  }
}
