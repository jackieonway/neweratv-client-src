import 'package:flutter/material.dart';

/// 破晓设计语言色板。
///
/// 取自设计方案：夜幕背景 #0D1117、面板 #171E28、正文 #F8F5ED；
/// 晨光背景 #FAF7EF、正文 #192536；操作主色 #FFAD65（暖橙，配深字）。
/// 集中为语义 token，禁止在页面里散落硬编码颜色。
abstract final class AppColors {
  // 夜幕（深色主题）
  static const Color nightBackground = Color(0xFF0D1117);
  static const Color nightPanel = Color(0xFF171E28);
  static const Color nightPanelRaised = Color(0xFF202A38);
  static const Color nightOnBackground = Color(0xFFF8F5ED);
  static const Color nightOnBackgroundMuted = Color(0xFF9AA6B6);

  // 晨光（浅色主题）
  static const Color dawnBackground = Color(0xFFFAF7EF);
  static const Color dawnPanel = Color(0xFFFFFFFF);
  static const Color dawnOnBackground = Color(0xFF192536);
  static const Color dawnOnBackgroundMuted = Color(0xFF5C6B7B);

  // 操作与品牌（两主题共用）
  static const Color ember = Color(0xFFFFAD65);
  static const Color emberDeep = Color(0xFFE8873B);
  static const Color onEmber = Color(0xFF1A1206);
  static const Color focusRing = Color(0xFFFFAD65);
  static const Color danger = Color(0xFFD9504A);

  // 场景绘制
  static const Color skyTop = Color(0xFF0B1220);
  static const Color skyHorizon = Color(0xFF2A1E2B);
  static const Color skyGlow = Color(0xFFFFAD65);
}
