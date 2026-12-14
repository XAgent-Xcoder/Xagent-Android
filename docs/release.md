# Android 发布检查

[构建、签名、上传与回滚操作](release-workflow.md)是当前命令入口。发布目标为 `XAgent-Xcoder/Xagent-Android`。维护者先核对[客户端配置](../app/lib/update/update_config.dart)与[资产脚本](../tooling/release_assets.py)。自部署时同时核对清单地址、下载地址和签名身份。

1. 在 [TODO](../TODO.md) 登记 AND-REL 索引，在对应详情中列出提交、关联任务、未验收风险与授权范围。打包、打 Tag、发布分别确认。
2. 校对标签、pubspec 版本名、APK 实际 versionCode。构建号按时间生成，同一分钟重建可能重复，必须高于上一个发布包。
3. 验证 arm64 APK 签名指纹与可信旧包一致，拒绝 debug 签名。对照 `SHA256SUMS`、`update.json` 和实际产物逐项检查版本、大小、摘要及链接。
4. 真机做全新安装和旧版覆盖升级，验证设置页检查更新、保留账号与会话。测试增量基包不匹配、校验失败、完整包回退及断网重试。不得安装校验失败的包。
5. 发布后从真实入口重新下载核验。逐个测试启用的镜像，配置存在不等于可访问。检查启动、远程连接和通知。失败时停止分发并检查缓存，已安装设备需更高构建号的修复包。记录结果后再关闭任务。

[旧版上游分发与差分说明](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/release.md)用于追溯格式及故障处理，不沿用其仓库、桶或发布命令。
