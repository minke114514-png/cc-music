# cc-music v1.1.0

CC:Tweaked 网易云音乐客户端。支持中文播放界面、搜索、歌单和循环播放。

## 版本

| 版本 | 发布说明与下载 | 源码 |
| --- | --- | --- |
| v1.1.0（当前版） | [v1.1.0 Release](https://github.com/minke114514-png/cc-music/releases/tag/v1.1.0) | [v1.1.0 源码](https://github.com/minke114514-png/cc-music/tree/v1.1.0) |
| v1.0.0（初版归档） | [v1.0.0 Release](https://github.com/minke114514-png/cc-music/releases/tag/v1.0.0) | [v1.0.0 源码](https://github.com/minke114514-png/cc-music/tree/v1.0.0) |

安装命令按版本标签固定。各版改动见 [更新记录](CHANGELOG.md)。

## 安装前准备

- **游戏内**准备一台 CC:Tweaked 高级电脑或高级便携电脑，并连接扬声器。终端显示汉字需要中文支持，本项目使用 `cc-tweaked-unicode-support`。
- **网络**需要游戏服务器启用 CC 的 HTTP API。安装会访问 `cdn.jsdelivr.net` 与 `git.liulikeji.cn`。登录和播放还需要访问网易云 API、歌曲音源及所选转码服务。使用自定义服务时，把自己的接口域名加入服务器的 HTTP 允许规则。
- **游戏外**准备一台能打开网页浏览器的设备，以及已登录网易云音乐 App 的手机。手机用来扫登录二维码。

## 一键安装

1. 在游戏中打开 CC 高级电脑的命令行。如果当前在播放器主菜单，输入 `8` 后回车。
2. 在 **CC 命令行**运行以下命令，等到屏幕显示「安装完成。运行 ncm/cli」。

   ```text
   wget run https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@v1.1.0/install.lua
   ```

3. 输入 `ncm/cli` 后回车，进入网易云音乐菜单。装过 Agent 的电脑保留原开机流程。其他电脑如果可写入 `startup.lua`，安装器会添加播放器自启。

## 登录网易云

**二维码工具的文件名是 `qr-tool.html`。** 请在游戏外的浏览器中打开这个 HTML 文件。可直接下载，也可以从 Release 的 **Assets → Source code (zip)** 下载源码，解压后在最外层找到 `qr-tool.html`。[下载 qr-tool.html](https://github.com/minke114514-png/cc-music/releases/download/v1.1.0/qr-tool.html) · [v1.1.0 Release](https://github.com/minke114514-png/cc-music/releases/tag/v1.1.0)

1. 双击下载的 `qr-tool.html`。打开后会看到标题「网易云登录二维码」和一个输入框。
2. 回到游戏，运行 `ncm/cli`，输入 `1` 后回车。CC 屏幕会出现「链接粘贴到 qr-tool.html」和一段网易云登录网址。保持 CC 在「等待扫码确认...」页面。
3. 把网址从 `https://` 开头到最后一个字符完整抄出。便携电脑屏幕窄时，网址会分几行显示，把各行**直接拼接成一行**，中间去掉换行和空格。将整条网址粘贴到网页的输入框，二维码会自动出现。
4. 用手机**网易云音乐 App** 的扫一扫扫描网页上的二维码。手机弹出确认页后，点「确认登录」。
5. 回到 CC 屏幕。出现「登录成功，凭据已保存」后按回车。主菜单显示「登录态: 已加载」时，可以用 `6) 查看账号` 核对登录的账号。

二维码由网页本地生成。如果 CC 提示「链接已过期，请重新登录」，回车回菜单，再选 `1) 登录` 获取新网址。

### 登录后播放

- 输入 `2` 搜索歌曲，输入 `3` 按歌曲 ID 播放，输入 `5` 查看自己的歌单。
- 在列表中点击曲目，或输入曲目前的序号再按回车。出现播放模式菜单时，直接回车会播放这一首。
- 播放中用空格暂停或继续，左右方向键切歌，A / D 定位。按 Esc 或点击「返回」，回到当前歌曲所在的列表页。

## 已安装用户如何升级

在原来的 CC 电脑上退出播放器，重跑上面的 v1.1.0 安装命令。安装后再次运行 `ncm/cli`。安装器保留 `/ncm_cookie` 和解码设置，旧程序目录备份为 `/ncm-backup-<时间>`。网易云登录仍有效时，更新后可以继续使用原账号。

### 升级时提示磁盘空间不足

CC 电脑默认磁盘约 1MB。普通安装器会同时保留旧 `/ncm`、新版本和旧备份，空间可能不够。使用独立升级器：

```text
wget run https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@main/upgrade.lua
```

它会保留 `/ncm_cookie` 和 `/ncm/decode-*.cfg`，在需要时提示清理 `/ncm-backup-*` 和失败残留，删除旧 `/ncm` 后原地安装 v1.1.0，不再保留整份旧程序。升级前请先退出播放器。该脚本位于 `main` 分支，客户端文件仍固定为 v1.1.0 标签。

## 接入自己的解码服务

「9) 解码」默认使用原服务。选择「自定义服务」，输入由你提供的完整 HTTP 或 HTTPS 接口网址，例如 `https://decoder.example.org/audio/pcm`。只有选择此渠道并播放时，客户端才会把当前音源地址发给这个服务。

客户端以 `POST` 发送 `Content-Type: application/json`，请求体如下。

```json
{
  "input_url": "https://media.example.org/song.flac",
  "output_format": "pcm_s8"
}
```

成功时返回 HTTP `200`。响应体直接写入 **48 kHz、单声道、有符号 8 位裸 PCM**，并返回实际字节数的 `Content-Length`。每个字节对应一个采样，响应可以使用 `application/octet-stream`。播放时长与进度定位由样本数计算，转码失败用非 200 状态返回。电脑需要能访问该端点。客户端会读完整首歌的 PCM 响应，部署自己的服务时可按服务器的 HTTP 下载限制约束输出时长。

## 常见问题

| 现象 | 检查方法 |
| --- | --- |
| 安装时提示没有 HTTP 能力或下载失败 | 确认是在 CC 命令行执行安装。请服主检查 CC 的 HTTP 设置，并按报错网址核对允许规则。 |
| 安装时提示请先连接扬声器 | 接上本机可访问的 CC 扬声器，再运行安装命令。 |
| 打开的页面显示 HTML 源码 | 下载文件后，在文件管理器中双击 `qr-tool.html`。保存文件时检查扩展名为 `.html`。 |
| 手机扫过后 CC 仍显示等待 | 在网易云音乐 App 中点「确认登录」。如果已过期，就重新生成网址，并检查是否完整拼接了 CC 屏幕上的各行。 |
| 搜索正常，选歌时转码失败 | 在 `9) 解码` 确认所选服务。使用自定义服务时，检查接口是否可从游戏服务器访问，以及响应是否符合上面的 PCM 协议。 |
| 升级时提示 `not enough disk space` | 先删除旧的 `/ncm-backup-*`，再重跑安装器；仍不足时运行上面的独立升级器。 |

## 许可

基于 [NeteaseCloudMusicApiLibCCT](https://github.com/colorgarden/NeteaseCloudMusicApiLibCCT) 修改。客户端按 GPL-2.0 发布，`files/ncm/lib/speaker.lua` 按 MPL-2.0 发布。第三方组件见 [NOTICE](NOTICE) 及 [MPL-2.0 许可证](LICENSE-MPL-2.0)。

仅供个人学习、研究和技术交流。请遵守网易云音乐服务条款。
