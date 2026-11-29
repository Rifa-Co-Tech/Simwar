import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Helper untuk menyimpan foto produk / lampiran agar permanen sekaligus
/// tersinkronisasi Full Online antar-HP melalui format data URI base64 terkompresi.
class ProdukImageHelper {
  static final Map<String, Uint8List> _decodedCache = {};

  /// Mengubah XFile hasil kamera/galeri menjadi Data URI JPEG terkompresi
  /// agar otomatis tersinkron ke Supabase Cloud dan tampil di semua HP dalam warung.
  /// Jika ukuran terlalu besar, fallback ke penyimpanan file lokal permanen.
  static Future<String> simpanFotoPermanen(
    XFile source, {
    String prefix = 'produk',
  }) async {
    try {
      final bytes = await source.readAsBytes();
      // Jika sudah berukuran wajar (<= 350 KB, sudah dikompres image_picker),
      // simpan langsung sebagai Data URI agar 100% Full Online lintas HP.
      if (bytes.isNotEmpty && bytes.length <= 350 * 1024) {
        final ext = source.path.toLowerCase().endsWith('.png') ? 'png' : 'jpeg';
        final dataUri = 'data:image/$ext;base64,${base64Encode(bytes)}';
        _cacheBytes(dataUri, bytes);
        return dataUri;
      }
    } catch (e) {
      debugPrint('Fallback ke file lokal untuk foto: $e');
    }

    if (kIsWeb) return source.path;
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final mediaDir = Directory('${appDir.path}/simwar_media');
      if (!await mediaDir.exists()) {
        await mediaDir.create(recursive: true);
      }
      if (source.path.contains('simwar_media') &&
          await File(source.path).exists()) {
        return source.path;
      }
      final ext = source.path.contains('.')
          ? source.path.substring(source.path.lastIndexOf('.'))
          : '.jpg';
      final safeExt =
          (ext.length <= 5 && ext.startsWith('.')) ? ext : '.jpg';
      final destPath =
          '${mediaDir.path}/${prefix}_${DateTime.now().millisecondsSinceEpoch}$safeExt';
      final savedFile = await File(source.path).copy(destPath);
      return savedFile.path;
    } catch (e) {
      debugPrint('Gagal menyalin foto ke direktori permanen: $e');
      return source.path;
    }
  }

  static bool isDataUri(String path) =>
      path.startsWith('data:image/') && path.contains(';base64,');

  static Uint8List? decodeDataUri(String dataUri) {
    final cached = _decodedCache[dataUri];
    if (cached != null) return cached;
    try {
      final commaIdx = dataUri.indexOf(',');
      if (commaIdx == -1) return null;
      final bytes = base64Decode(dataUri.substring(commaIdx + 1));
      _cacheBytes(dataUri, bytes);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static void _cacheBytes(String key, Uint8List bytes) {
    if (_decodedCache.length > 60) {
      _decodedCache.remove(_decodedCache.keys.first);
    }
    _decodedCache[key] = bytes;
  }
}

/// Widget thumbnail gambar barang yang mendukung:
/// 1) Data URI base64 (Full Online sinkron antar-HP)
/// 2) URL HTTP/HTTPS
/// 3) File lokal HP
/// 4) Fallback ikon stok SIMWAR yang bersih
class ProdukThumbnail extends StatelessWidget {
  final String? fotoPath;
  final double size;
  final double borderRadius;
  final Color backgroundColor;

  const ProdukThumbnail({
    super.key,
    required this.fotoPath,
    this.size = 48,
    this.borderRadius = 12,
    this.backgroundColor = const Color(0xFFEFE8D2),
  });

  @override
  Widget build(BuildContext context) {
    final path = fotoPath?.trim() ?? '';
    if (path.isNotEmpty) {
      if (ProdukImageHelper.isDataUri(path)) {
        final bytes = ProdukImageHelper.decodeDataUri(path);
        if (bytes != null) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: Image.memory(
              bytes,
              width: size,
              height: size,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => _buildFallback(),
            ),
          );
        }
      } else if (kIsWeb ||
          path.startsWith('http://') ||
          path.startsWith('https://') ||
          path.startsWith('blob:')) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: Image.network(
            path,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _buildFallback(),
          ),
        );
      } else {
        final file = File(path);
        if (file.existsSync()) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: Image.file(
              file,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _buildFallback(),
            ),
          );
        }
      }
    }
    return _buildFallback();
  }

  Widget _buildFallback() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Center(
        child: SvgPicture.asset(
          'assets/icons/ikon-stok-24x24-23794F.svg',
          width: size * 0.5,
          height: size * 0.5,
        ),
      ),
    );
  }
}
