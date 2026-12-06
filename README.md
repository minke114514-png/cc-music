# cc-music v1.1.0

CC:Tweaked 网易云音乐客户端。支持中文播放界面、搜索、歌单与循环播放。播放器里的「返回」会回到当前列表页，← / → 可切歌，空格暂停，A / D 定位。

## 版本

| 版本 | 发布说明与下载 | 源码 |
| --- | --- | --- |
| v1.1.0（当前版） | [v1.1.0 Release](https://github.com/minke114514-png/cc-music/releases/tag/v1.1.0) | [v1.1.0 源码](https://github.com/minke114514-png/cc-music/tree/v1.1.0) |
| v1.0.0（初版归档） | [v1.0.0 Release](https://github.com/minke114514-png/cc-music/releases/tag/v1.0.0) | [v1.0.0 源码](https://github.com/minke114514-png/cc-music/tree/v1.0.0) |

安装命令按版本标签固定。各版改动见 [更新记录](CHANGELOG.md)。

## 安装

在带扬声器的高级电脑中运行。服务器需启用 HTTP，并允许安装源、依赖源和你选择的音源、转码服务。

```text
wget run https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@v1.1.0/install.lua
```

运行 `ncm/cli`。登录时选择「1) 登录」，把终端显示的网址粘到 [二维码工具](qr-tool.html)，用手机网易云 App 扫码。升级会保留登录和解码设置，旧程序目录备份到 `/ncm-backup-<时间>`。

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

## 许可

基于 [NeteaseCloudMusicApiLibCCT](https://github.com/colorgarden/NeteaseCloudMusicApiLibCCT) 修改。客户端按 GPL-2.0 发布，`files/ncm/lib/speaker.lua` 按 MPL-2.0 发布。第三方组件见 [NOTICE](NOTICE) 及 [MPL-2.0 许可证](LICENSE-MPL-2.0)。

仅供个人学习、研究和技术交流。请遵守网易云音乐服务条款。
