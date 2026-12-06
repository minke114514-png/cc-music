# cc-music

CC:Tweaked 网易云音乐客户端（搜索 / 歌单 / 播放，中文界面）。

基于 [NeteaseCloudMusicApiLibCCT](https://github.com/colorgarden/NeteaseCloudMusicApiLibCCT)（作者 colorgarden，GPL-2.0）修改：

- 适配 cc-tweaked-unicode-support 的字符串长度语义
- eapi → weapi、gzip 解压、ncm.options 路径修正
- 分页搜索、歌单、播放模式、中文界面
- 登录 URL + 本地二维码工具

安装（需高级电脑 + HTTP + 扬声器；白名单含 cdn.jsdelivr.net、git.liulikeji.cn）：

```
wget run https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@v1.0.0/install.lua
```

登录：`ncm/cli` → `1) 登录` → 把屏幕链接粘到 `qr-tool.html` → 手机网易云 App 扫码确认。

## 许可

本项目修改部分以 GPL-2.0 发布；原项目版权归其作者。第三方组件见 NOTICE。

## 免责

仅供个人学习、研究和技术交流，请勿商用。账号风险自负，请遵守网易云音乐服务条款；与官方无关。

## 致谢

NeteaseCloudMusicApiLibCCT、NeteaseCloudMusicApi、aeslua-cc、cc_big_http、
cc_speakerlib、qrcode-generator 的作者与维护者。
