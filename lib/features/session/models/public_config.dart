import 'dart:convert';

/// 站点公开配置。字段与后端 `PublicConfig` 的 PascalCase 键一一对应，
/// 缺失字段按服务端默认语义补齐，不把解析失败伪装成“配置为空”。
class PublicConfig {
  const PublicConfig({
    required this.siteName,
    required this.announcement,
    required this.doubanProxyType,
    required this.doubanProxy,
    required this.doubanImageProxyType,
    required this.doubanImageProxy,
    required this.disableYellowFilter,
    required this.fluidSearch,
    required this.enableWebLive,
    required this.enableRegister,
    required this.customCategories,
  });

  final String siteName;
  final String announcement;
  final String doubanProxyType;
  final String doubanProxy;
  final String doubanImageProxyType;
  final String doubanImageProxy;
  final bool disableYellowFilter;
  final bool fluidSearch;
  final bool enableWebLive;
  final bool enableRegister;
  final List<PublicCustomCategory> customCategories;

  factory PublicConfig.fromJson(Map<String, dynamic> json) {
    final rawCategories = json['CustomCategories'];
    final categories = <PublicCustomCategory>[];
    if (rawCategories is List) {
      for (final item in rawCategories) {
        if (item is Map<String, dynamic>) {
          categories.add(PublicCustomCategory.fromJson(item));
        } else if (item is Map) {
          categories.add(
            PublicCustomCategory.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return PublicConfig(
      siteName: _string(json['SiteName']),
      announcement: _string(json['Announcement']),
      doubanProxyType: _string(json['DoubanProxyType']),
      doubanProxy: _string(json['DoubanProxy']),
      doubanImageProxyType: _string(json['DoubanImageProxyType']),
      doubanImageProxy: _string(json['DoubanImageProxy']),
      disableYellowFilter: _bool(json['DisableYellowFilter']),
      fluidSearch: _bool(json['FluidSearch']),
      enableWebLive: _bool(json['EnableWebLive']),
      enableRegister: _bool(json['EnableRegister']),
      customCategories: categories,
    );
  }

  static String _string(Object? value) => value is String ? value : '';
  static bool _bool(Object? value) => value is bool ? value : false;
}

class PublicCustomCategory {
  const PublicCustomCategory({
    required this.name,
    required this.type,
    required this.query,
  });

  final String name;
  final String type;
  final String query;

  factory PublicCustomCategory.fromJson(Map<String, dynamic> json) =>
      PublicCustomCategory(
        name: PublicConfig._string(json['name']),
        type: PublicConfig._string(json['type']),
        query: PublicConfig._string(json['query']),
      );
}

/// `GET /api/server-config` 的响应。
class ServerConfig {
  const ServerConfig({
    required this.siteName,
    required this.storageType,
    required this.version,
    required this.publicConfig,
  });

  final String siteName;
  final String storageType;
  final String version;
  final PublicConfig publicConfig;

  factory ServerConfig.fromJson(Map<String, dynamic> json) {
    final public = json['PublicConfig'];
    if (public is! Map) {
      throw const FormatException('server-config 缺少 PublicConfig');
    }
    final config = PublicConfig.fromJson(Map<String, dynamic>.from(public));
    final name = json['SiteName'];
    return ServerConfig(
      siteName: name is String && name.trim().isNotEmpty
          ? name.trim()
          : config.siteName.trim(),
      storageType: json['StorageType'] is String
          ? json['StorageType'] as String
          : '',
      version: json['Version'] is String ? json['Version'] as String : '',
      publicConfig: config,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'SiteName': siteName,
    'StorageType': storageType,
    'Version': version,
    'PublicConfig': <String, dynamic>{
      'SiteName': publicConfig.siteName,
      'Announcement': publicConfig.announcement,
      'DoubanProxyType': publicConfig.doubanProxyType,
      'DoubanProxy': publicConfig.doubanProxy,
      'DoubanImageProxyType': publicConfig.doubanImageProxyType,
      'DoubanImageProxy': publicConfig.doubanImageProxy,
      'DisableYellowFilter': publicConfig.disableYellowFilter,
      'FluidSearch': publicConfig.fluidSearch,
      'EnableWebLive': publicConfig.enableWebLive,
      'EnableRegister': publicConfig.enableRegister,
      'CustomCategories': publicConfig.customCategories
          .map(
            (item) => <String, dynamic>{
              'name': item.name,
              'type': item.type,
              'query': item.query,
            },
          )
          .toList(),
    },
  };

  @override
  String toString() => 'ServerConfig(${jsonEncode(toJson())})';
}
