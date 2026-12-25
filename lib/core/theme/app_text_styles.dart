import 'package:flutter/material.dart';
import 'app_colors.dart';

class AppTextStyles {
  // تعريف الخط العربي (Tajawal)
  static const String fontFamily = 'Tajawal';
  
  // عنوان كبير (للشاشات الرئيسية)
  static const TextStyle titleLarge = TextStyle(
    fontFamily: fontFamily,
    fontSize: 24,
    fontWeight: FontWeight.bold,
    color: AppColors.textPrimary,
  );
  
  // عنوان متوسط (لأسماء البودكاست)
  static const TextStyle titleMedium = TextStyle(
    fontFamily: fontFamily,
    fontSize: 20,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
  );
  
  // نص عادي (للوصف)
  static const TextStyle bodyMedium = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    fontWeight: FontWeight.normal,
    color: AppColors.textPrimary,
  );
  
  // نص صغير (للتوقيت والتاريخ)
  static const TextStyle bodySmall = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12,
    fontWeight: FontWeight.normal,
    color: AppColors.textSecondary,
  );
}
