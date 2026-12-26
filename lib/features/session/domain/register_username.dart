/// 注册用户名校验。规则与服务端 `is_valid_register_username` 保持一致：
/// 中国大陆手机号（1 开头、第二位 3–9、共 11 位）或 5–11 位 QQ 号邮箱。
abstract final class RegisterUsername {
  static final RegExp _phone = RegExp(r'^1[3-9][0-9]{9}$');
  static final RegExp _qqEmail = RegExp(
    r'^[1-9][0-9]{4,10}@[qQ][qQ]\.[cC][oO][mM]$',
  );

  static const String hint = '仅支持手机号或 QQ 邮箱注册';

  static bool isValid(String input) {
    final value = input.trim();
    return _phone.hasMatch(value) || _qqEmail.hasMatch(value);
  }
}
