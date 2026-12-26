/// 站点地址的规范化与站点身份。
///
/// 服务端 API 全部挂在根路径 `/api/...`，因此带子路径的地址一律拒绝，避免
/// 用户在部署反向代理时输入错误前缀却得到难以理解的 404。
abstract final class SiteUrl {
  /// 把用户输入转成可用于拼接 API 的基础地址。
  /// 抛 [FormatException] 时消息可直接展示给用户。
  static Uri normalize(String input) {
    final raw = input.trim();
    if (raw.isEmpty) {
      throw const FormatException('请输入服务器地址');
    }
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      throw const FormatException('服务器地址需以 http:// 或 https:// 开头');
    }

    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      throw const FormatException('服务器地址格式无效');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const FormatException('服务器地址不允许包含用户名或密码');
    }
    final path = uri.path;
    if (path.isNotEmpty && path != '/') {
      throw const FormatException('服务器地址不应包含子路径，请填写站点根地址');
    }
    if (uri.hasQuery || uri.hasFragment) {
      throw const FormatException('服务器地址不应包含查询参数或片段');
    }

    return Uri(scheme: uri.scheme, host: uri.host, port: uri.port);
  }

  /// 站点身份：协议 + 主机 + 端口。Cookie、缓存和权限都按此隔离。
  static String siteId(Uri base) => base.origin.toLowerCase();

  static Uri endpoint(Uri base, String path) {
    final question = path.indexOf('?');
    if (question < 0) {
      return base.replace(path: path, query: '', fragment: '');
    }
    return base.replace(
      path: path.substring(0, question),
      query: path.substring(question + 1),
      fragment: '',
    );
  }
}
