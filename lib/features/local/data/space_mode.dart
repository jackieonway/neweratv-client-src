/// 数据空间。服务器空间的数据只由会话控制器管理；本地空间只由本地控制器管理。
enum AppSpaceMode { server, local }

extension AppSpaceModeX on AppSpaceMode {
  String get wireName => this == AppSpaceMode.server ? 'server' : 'local';
  String get label => this == AppSpaceMode.server ? '服务器空间' : '本地空间';

  static AppSpaceMode parse(Object? value) =>
      value == 'local' ? AppSpaceMode.local : AppSpaceMode.server;
}
