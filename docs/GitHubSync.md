# CalorieCapture Web 与 iPhone 同步

网页：https://zongyyang.github.io/CalorieCapture/web/ 。客户端源码是公开的；数据仅使用独立私有库 ZongyYang/CalorieCapture-data 的默认分支。不要将密钥、令牌、数据库、截屏或导出文件加入代码仓库。

## 首次连接（先手机，后网页）

1. 登录 GitHub，在 https://github.com/settings/personal-access-tokens/new 创建细粒度令牌，Repository access 选 Only select repositories，仅勾选 CalorieCapture-data。Repository permissions → Contents 选 Read and write。建议每台设备使用独立令牌。不要发送给任何人。
2. iPhone 1.0.53 或更高版本：设置 → GitHub 数据同步 → 生成新密钥。复制后在密码管理器另存这把密钥。**不要重新生成替代已有的密钥**。忘记令牌可以另建，丢失同步密钥则无法解密云端文件。
3. 粘贴 GitHub 令牌，点「立即同步」，确认备份和上传。等待显示记录总数。选择钥匙串保存会在首次成功后启用自动同步。只有手机可初始化尚无 records.enc 的仓库。
4. 在可信浏览器打开上面的 HTTPS 地址，设置 → GitHub 私有同步。输入相同的同步密钥和有权限的 GitHub 令牌，点「连接并同步」。首次核对记录和习惯总数。两端分别操作一条测试记录，确认同步后再删除测试记录。
5. 网页仅在本次页面会话持有令牌和密钥。在可信电脑可勾选保留加密离线副本，之后断网时使用原地址和密钥解锁（令牌留空）；联网后再输入密钥和令牌同步。若未启用副本，待同步记录仅留在此页面，**关闭前务必确认已同步**。清理浏览器数据会移除离线副本。请勿在公共电脑保留凭据。

## 功能与边界

- 同步食物摄入和保存的习惯，包括增改删。目标、体重、聊天、API 密钥、图片、Apple 健康消耗不在同步范围。网页统计按当地日历汇总摄入，日均按所选自然日数计算。网页新增记录不会自动写入 HealthKit；手机原有记录的编辑和删除仍遵循原有 HealthKit 授权。
- 手机打开或记录变化约 5 秒后尝试同步，需保持前台，也可手动立即同步。网页修改后主动同步，前台约每 2 分钟检查，切回标签页时也会按间隔检查。遇到错误后请手动重试。不是实时推送。
- 网页可粘贴图片、填写描述并逐项确认 Qwen 估算的摄入。通义千问密钥需在网页设置单独配置，仅当前会话可用。点击识别会直连所选区域的服务，可能产生费用，发送前遮挡个人信息。原始图片不进仓库。
- iPhone 先在本机写入受文件保护的备份，保留最近 12 份不同内容的快照。迁移前仍应备份整个 App 容器。不要以同步代替备份。
- GitHub 传输使用 AES-256-GCM，文件为 12 字节随机 nonce + 密文 + 16 字节认证标签，明文为 schemaVersion 1 的 UTF-8 JSON，记录 ID 为 food: 或 habit: 加小写 UUID，时间为 Unix 秒，热量为 kcal。浏览器离线副本使用独立的附加认证数据。Git 历史仍保留历史密文、提交时间和文件大小。不要分享密钥。上限为 8,000,000 字节，超过后停止写入；大于 1 MB 的内容按 blob 读取。
- 两端根据上次快照做三方合并，写入时校验文件 SHA。相同记录发生并发修改或删除冲突，不静默覆盖；手机点立即同步，网页点处理冲突，确认后选择本机或云端。首次手机同步发现不同 ID、相近时间且内容相同的疑似重复项时停止。出现远端文件丢失、密钥错误或格式不兼容时，先检查仓库、令牌和密钥，不要手动删除基线或覆盖仓库。

## 开发与部署

- Node 22+：`node --test tools/data-sync/*.test.mjs web/*.test.mjs`。macOS + Xcode：`bash tools/data-sync/test.sh`。均使用合成数据。
- 运行 `bash tools/prepare-web.sh /tmp/caloriecapture-public`，目标必须为空。仅从生成的目录提供静态文件（如 `python3 -m http.server 5183 --bind 127.0.0.1 --directory /tmp/caloriecapture-public`，访问 http://127.0.0.1:5183/web/）。不要把整个项目目录作为网站根目录。
- 当前 GitHub Pages 从 gh-pages 分支根目录发布。该分支只放 prepare-web.sh 生成的白名单文件，不能直接发布源码树；发布后检查 /web/、模块 MIME 与离线加载。若切换为 Actions 部署，先切换 Pages 源，不要同时启用两种方式。
