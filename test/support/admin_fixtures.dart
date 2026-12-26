import 'dart:convert';

import 'package:neweratv/core/network/api_failure.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/admin/data/admin_api.dart';
import 'package:neweratv/features/admin/domain/admin_controller.dart';
import 'package:neweratv/features/session/models/session_snapshot.dart';

import 'session_fixtures.dart';

const String ownerSiteJson =
    '{"SiteName":"夜行放映室","Announcement":"欢迎","EnableRegister":true,'
    '"FluidSearch":true,"SearchDownstreamMaxPage":5,"SiteInterfaceCacheTime":1800,'
    '"DoubanProxyType":"direct","DoubanProxy":"",'
    '"DoubanImageProxyType":"server","DoubanImageProxy":"",'
    '"EnableWebLive":true,"DisableYellowFilter":false}';

Map<String, dynamic> ownerSite() =>
    Map<String, dynamic>.from(jsonDecode(ownerSiteJson) as Map);

Map<String, dynamic> adminConfigResponse({
  String role = 'owner',
  String actor = 'boss',
  String version = 'v1',
  bool withSite = true,
  List<String> permissions = const <String>[],
  Map<String, dynamic>? site,
}) => {
  'Role': role,
  'Actor': actor,
  'Version': version,
  'Config': {
    'AdminPermissions': permissions,
    if (withSite) 'SiteConfig': site ?? ownerSite(),
    'UserConfig': {
      'Users': [
        {'username': 'alice', 'role': 'user', 'banned': false},
      ],
    },
    'SourceConfig': [
      {'key': 'api-a', 'name': '来源A'},
    ],
  },
};

/// 管理传输夹具：GET /api/admin/config 由 [configProvider] 提供，
/// POST /api/admin/site 记录载荷并按 [saveStatus] 返回；
/// [saveNetworkError] 模拟传输层失败（写入结果未知）。
class AdminTransport implements ApiTransport {
  @override
  Stream<String> sendStream(ApiRequest request, {CancelToken? cancelToken}) =>
      throw UnsupportedError('no stream in test');

  AdminTransport();

  final List<ApiRequest> requests = <ApiRequest>[];
  Map<String, dynamic> Function(ApiRequest request)? configProvider;
  int saveStatus = 200;
  String saveBody = '{"ok":true}';
  bool saveNetworkError = false;
  final List<String> savedBodies = <String>[];

  @override
  Future<ApiResponse> send(ApiRequest request, {CancelToken? cancelToken}) {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/api/admin/config')) {
      return Future.value(
        ApiResponse(
          statusCode: 200,
          headers: const {},
          body: jsonEncode(configProvider!(request)),
        ),
      );
    }
    if (path.endsWith('/api/admin/site')) {
      if (saveNetworkError) {
        throw const ApiException(kind: ApiFailureKind.network, message: '网络中断');
      }
      savedBodies.add(request.body ?? '');
      return Future.value(
        ApiResponse(statusCode: saveStatus, headers: const {}, body: saveBody),
      );
    }
    return Future.value(
      ApiResponse(statusCode: 404, headers: const {}, body: '{}'),
    );
  }
}

AdminController adminControllerFor(
  AdminTransport transport, {
  UserRole role = UserRole.owner,
}) => AdminController(
  api: AdminApi(transport, Uri.parse('https://qa.example')),
  cookieResolver: () => testSessionCookie,
  actorResolver: () => 'boss',
  roleResolver: () => role,
);

AdminController fixtureAdmin() => adminControllerFor(
  AdminTransport()..configProvider = (_) => adminConfigResponse(),
);
