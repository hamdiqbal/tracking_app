import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../../core/constants/colors.dart';
import '../../../core/routes/app_routes.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with SingleTickerProviderStateMixin {
  bool _navigated = false;
  StreamSubscription<User?>? _authSub;
  late final AnimationController _controller;
  late final Animation<Offset> _slide;
  late final Animation<double> _fade;
  late final DateTime _readyAt; // earliest time we allow navigation

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
    _slide = Tween<Offset>(begin: const Offset(-0.6, 0), end: Offset.zero)
        .animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _fade = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
    _controller.forward();
    // Enforce a minimum splash visibility (matches the previous delay of 1200ms)
    _readyAt = DateTime.now().add(const Duration(milliseconds: 1200));
    // 1) Listen for restored sessions (idTokenChanges fires after restoration)
    _authSub = FirebaseAuth.instance.idTokenChanges().listen((user) {
      if (!mounted || _navigated) return;
      if (user != null) {
        _tryNavigate(AppRoutes.home);
      }
    });

    // 2) After a short splash delay, if not navigated yet, decide based on currentUser
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (!mounted || _navigated) return;
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        _tryNavigate(AppRoutes.home);
      } else {
        // Give a small grace period for late restoration; then go to Sign In
        Future.delayed(const Duration(milliseconds: 600), () {
          if (!mounted || _navigated) return;
          _tryNavigate(AppRoutes.signIn);
        });
      }
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _tryNavigate(String route) {
    if (_navigated) return;
    final remaining = _readyAt.difference(DateTime.now());
    final wait = remaining.isNegative ? Duration.zero : remaining;
    Future.delayed(wait, () {
      if (!mounted || _navigated) return;
      _navigated = true;
      Get.offAllNamed(route);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primary,
      body: SafeArea(
        child: Center(
          child: FadeTransition(
            opacity: _fade,
            child: SlideTransition(
              position: _slide,
              child: const Text(
                'organize your life',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
