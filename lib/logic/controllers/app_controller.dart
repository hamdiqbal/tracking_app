import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppController extends GetxController {
  // Current tab index for bottom navigation
  final RxInt currentTabIndex = 0.obs;
  
  // App language
  final RxString currentLanguage = 'en'.obs;
  
  // App version
  final String appVersion = '1.0.0';
  
  // App name
  final String appName = 'Habitual';
  
  // SharedPreferences instance
  late SharedPreferences _prefs;
  
  @override
  void onInit() async {
    super.onInit();
    await _initPrefs();
    _loadSettings();
  }
  
  Future<void> _initPrefs() async {
    _prefs = await SharedPreferences.getInstance();
  }
  
  void _loadSettings() {
    // Load language
    currentLanguage.value = _prefs.getString('language') ?? 'en';
  }
  
  // Change app language
  Future<void> changeLanguage(String languageCode) async {
    currentLanguage.value = languageCode;
    await _prefs.setString('language', languageCode);
    
    // Update app locale
    Get.updateLocale(Locale(languageCode));
  }
  
  // Change current tab
  void changeTab(int index) {
    currentTabIndex.value = index;
  }
}
