import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/pengaturan_warung_model.dart';
import '../models/pengguna_model.dart';
import '../services/auth_service.dart';
import '../services/session_data_service.dart';
import 'home_screen.dart';
import 'login_screen.dart';

/// SIMWAR — Layar Pembuka Minimalis & Cepat
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const Color _hijauTua = Color(0xFF14372D);
  static const Color _krem = Color(0xFFF4EFE0);
  static const Color _kuning = Color(0xFFF8B62B);

  late final AnimationController _fadeCtrl;
  late final Animation<double> _fadeAnim;

  String _namaWarung = 'Sistem Manajemen Warung';

  @override
  void initState() {
    super.initState();

    _fadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _fadeAnim = CurvedAnimation(
      parent: _fadeCtrl,
      curve: Curves.easeOutCubic,
    );

    _fadeCtrl.forward();
    _siapkanAplikasiDanNavigasi();
  }

  Future<void> _siapkanAplikasiDanNavigasi() async {
    final stopwatch = Stopwatch()..start();

    final PenggunaModel? session = await AuthService().getActiveSession();

    if (session != null) {
      await SessionDataService.loadAllForUser(session);
      final cfgName = PengaturanStore.instance.pengaturan.namaWarung.trim();
      if (mounted && cfgName.isNotEmpty) {
        setState(() => _namaWarung = cfgName);
      }
    } else {
      SessionDataService.resetAllStoresInMemory();
    }

    const minDurationMs = 1000;
    final elapsedMs = stopwatch.elapsedMilliseconds;
    if (elapsedMs < minDurationMs) {
      await Future.delayed(Duration(milliseconds: minDurationMs - elapsedMs));
    }

    if (!mounted) return;

    final Widget targetScreen =
        session != null ? HomeScreen(pengguna: session) : const LoginScreen();

    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => targetScreen,
        transitionsBuilder: (_, anim, __, child) {
          return FadeTransition(
            opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
            child: child,
          );
        },
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  @override
  void dispose() {
    _fadeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _hijauTua,
      body: SafeArea(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  children: [
                    const Spacer(flex: 3),

                    // Emblem Logo Minimalis
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: _kuning,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Center(
                        child: SvgPicture.asset(
                          'assets/ikon-stok.svg',
                          width: 42,
                          height: 42,
                          colorFilter: const ColorFilter.mode(
                            _hijauTua,
                            BlendMode.srcIn,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),

                    Text(
                      'SIMWAR',
                      style: GoogleFonts.fraunces(
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        color: _krem,
                        letterSpacing: 3.0,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(height: 8),

                    Text(
                      _namaWarung,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: _krem.withValues(alpha: 0.78),
                      ),
                    ),

                    const Spacer(flex: 3),

                    SizedBox(
                      width: 120,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          backgroundColor: Colors.white.withValues(alpha: 0.14),
                          valueColor: const AlwaysStoppedAnimation(_kuning),
                        ),
                      ),
                    ),
                    const SizedBox(height: 36),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
