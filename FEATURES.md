# 功能与接口

[项目首页](README.md) · [测试指南](docs/TESTING.md)

## 账号与个人数据

| 功能 | 站点接口 | 行为 |
| --- | --- | --- |
| 连接与登录 | `/api/server-config`、`/api/login`、`/api/register`、`/api/logout`、`/api/change-password` | 获取公开配置并检查站点访问控制。注册入口取决于站点开关，站长密码由服务端维护。 |
| 会话与设备 | `/api/auth/refresh`、`/api/account/sessions` | 登录、注册与续期均要求同时返回 `ntv_session` 和 `ntv_refresh`。按站点和账号隔离数据。支持设备管理时，可查看设备、单独退出或退出其他设备。 |
| 记录与收藏 | `/api/playrecords`、`/api/favorites` | 点播按来源和影片标识记录集数及秒数。直播收藏保留频道身份，重新打开时按频道定位。 |
| 搜索与跳过设置 | `/api/searchhistory`、`/api/skipconfigs` | 记录已提交的搜索词。片头片尾设置按影片和来源保存，手动定位允许观看跳过区间。 |
| 偏好 | `/api/user/preferences` | 按接口支持情况同步去广告开关。主题、倍速和自动连播等本机偏好由客户端维护。 |

电视扫码登录由电视端临时提供网页，手机与电视须能在可信局域网内互访。二维码中的随机密钥通过网址片段传递，表单和结果使用 NaCl 的认证加密。网页本身通过局域网 HTTP 加载，请勿在不可信网络中输入凭据。手机只提交站点地址、账号和密码，电视负责站点校验、登录和会话保存。

## 发现、点播与直播

| 功能 | 站点接口 | 行为 |
| --- | --- | --- |
| 推荐与分类 | `/api/douban`、`/api/douban/categories`、`/api/douban/recommends`、`/api/image-proxy` | 各栏目独立加载。缺图时显示应用标志并保留标题，站点凭据仅发送至本站代理。 |
| 新番放送 | `/api/anime/calendar`、`/api/bangumi/calendar` | 首页优先显示聚合排期中的北京当日作品，无可用完整数据时尝试同日备用排期。片库展示完整周表和待定作品，缺少有效时间时只展示作品信息。 |
| 搜索 | `/api/search`、`/api/search/ws`、`/api/search/one`、`/api/search/suggestions` | 流式搜索使用 SSE。逐源合并结果，保留部分成功的来源。新查询取消旧请求。 |
| 点播与续看 | `/api/detail` | 匹配播放源时显示进度并可取消。详情页可展开完整简介。相关推荐先按类型相关性和年份接近程度取四部，再按原精选顺序取两部，缺额互补。续看按已有来源、影片和分集恢复。切源前核对作品和集数，失败时保留原播放。 |
| 频道与节目单 | `/api/live/sources`、`/api/live/channels`、`/api/live/epg`、`/api/live/precheck` | 按来源、分组和收藏浏览。切台时忽略过期请求，节目单缺失时仍可播放。 |
| 媒体转发 | `/api/proxy/m3u8`、`/api/proxy/segment`、`/api/proxy/key` | 按来源配置选择直连或站点转发。受保护媒体需要设备与站点支持相应协议。 |

点播与直播全屏时，点击音量图标后上下拖动竖条调节音量。在点播设置中点击「片头」记录已播时长，点击「片尾」记录剩余时长，保存后对当前账号、当前片源的同一作品生效。可单独清除任一时长后保存，也可用「删除设置」直接删除整组。

`/api/search/resources` 和 `/api/proxy/logo` 是服务端可用路径，当前客户端没有单独调用它们。定时刷新由服务端处理，客户端不调用 `/api/cron`。

## 站点管理

通过 `/api/admin/config` 回读当前账号权限和配置。写入时使用站点版本，出现冲突先重新读取配置并核对差异。普通账号没有后台入口，具体操作以服务端授权为准。

| 模块 | 接口 | 注意事项 |
| --- | --- | --- |
| 站点配置 | `/api/admin/site` | 修改站点名、公告、注册、过滤、直播及代理配置。 |
| 配置订阅、配置文件 | `/api/admin/config_subscription/fetch`、`/api/admin/config_file` | 预览内容和来源差异。仅修改订阅策略时省略配置正文。显式清空配置可能移除全部视频源和直播源。 |
| 用户、用户组 | `/api/admin/user` | 个人授权优先于组授权。删除、封禁、提权或重置密码前核对对象。 |
| 视频源 | `/api/admin/source`、`/api/admin/source/validate` | 管理来源、排序和启用状态，验证结果按来源返回。 |
| 分类 | `/api/admin/category` | 区分手工分类与配置文件导入的分类。 |
| 直播源 | `/api/admin/live`、`/api/admin/live/refresh` | 配置播放列表、节目单和代理，刷新后回读频道及失败信息。 |
| 角色 | `/api/admin/permissions` | 后台模块授权与用户能访问的片源范围分别管理。 |
| 数据迁移 | `/api/admin/data_migration/export`、`/api/admin/data_migration/import` | 导出加密备份，导入覆盖前核对文件与目标站点。 |
| 重置 | POST `/api/admin/reset` | 仅站长可用，先确认备份可恢复。禁止预取和自动重试。 |
| 版本 | `/api/version/latest` | 查询站点版本信息，客户端安装包单独管理。 |
