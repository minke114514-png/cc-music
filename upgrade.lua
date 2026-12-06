-- cc-music 独立升级器（公开版，v1.1.0 文件）
-- 用法：wget run https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@main/upgrade.lua
--
-- 适用：已有 /ncm 客户端，但普通安装器升级时提示磁盘空间不足。
-- 逻辑：保留 /ncm_cookie 和 /ncm/decode-*.cfg；按需清理 /ncm-backup-* 与失败残留；
--       删除旧 /ncm 后原地安装 v1.1.0，避免“旧版 + 新版 staging”同时占盘。
-- 本文件只下载公开版 v1.1.0 文件，不包含任何服务器地址或设备凭据。

local BASE = "https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@v1.1.0"
local VERSION = "v1.1.0"
local NEED = 620000 -- 基础上游解包约 456KB + 定制文件约 112KB，留余量
local FILES = {
  "cli.lua", "player.lua", "decoder.lua", "lib/speaker.lua",
  "util/md5.lua", "util/json.lua", "util/aes.lua", "util/base64.lua",
  "util/gzip.lua", "util/request.lua", "module/song_url_v1.lua",
  "module/playlist_detail.lua", "module/playlist_track_all.lua",
  "module/captcha_sent.lua", "module/login_cellphone.lua",
}
local KEEP = { "decode-channel.cfg", "decode-url.cfg" }

local function download(url)
  local response, reason = http.get(url, nil, true)
  assert(response, "下载失败 " .. url .. ": " .. tostring(reason))
  local contents = response.readAll()
  response.close()
  assert(contents and contents ~= "", "下载内容为空: " .. url)
  return contents
end

local function readFile(path)
  if not fs.exists(path) or fs.isDir(path) then return nil end
  local file = fs.open(path, "rb")
  if not file then return nil end
  local data = file.readAll()
  file.close()
  return data
end

local function writeFile(path, data)
  local dir = fs.getDir(path)
  if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
  local file = assert(fs.open(path, "wb"), "无法写入 " .. path)
  file.write(data)
  file.close()
end

local function dirSize(path)
  if not fs.exists(path) then return 0 end
  if not fs.isDir(path) then
    local size = fs.getSize(path)
    return type(size) == "number" and size or 0
  end
  local total = 0
  local ok, names = pcall(fs.list, path)
  if not ok or not names then return total end
  for _, name in ipairs(names) do
    total = total + dirSize(path .. "/" .. name)
  end
  return total
end

local function cleanable()
  local items = {}
  local ok, names = pcall(fs.list, "/")
  if not ok or not names then return items end
  for _, name in ipairs(names) do
    if name:match("^ncm%-backup%-") or name:match("^%.cc%-music%-stage%-") then
      items[#items + 1] = "/" .. name
    end
  end
  return items
end

local function prompt(text)
  write(text)
  local value = read()
  return value or ""
end

local function formatBytes(n)
  if n >= 1024 then return string.format("%.1f KB", n / 1024) end
  return tostring(n) .. " B"
end

local function main()
  assert(http, "请开启 HTTP API")
  assert(peripheral.find("speaker"), "请先连接扬声器")
  print("cc-music 升级安装器（公开版） " .. VERSION)
  print("请先按 Ctrl+T 退出播放器/Agent，再运行本程序。")
  print("")

  if not fs.exists("/ncm") or not fs.isDir("/ncm") then
    print("没有找到旧客户端 /ncm。")
    print("请改用全新安装：install.lua")
    return
  end

  local oldSize = dirSize("/ncm")
  local free = nil
  if fs.getFreeSpace then
    local ok, value = pcall(fs.getFreeSpace, "/")
    if ok and type(value) == "number" then free = value end
  end
  print(("旧客户端占用约 %s，当前可用 %s。"):format(
    formatBytes(oldSize), free and formatBytes(free) or "未知"))

  local cleanup = cleanable()
  if free and free + oldSize < NEED then
    print(("升级需要约 %s 可用空间；删除旧客户端后仍差 %s。"):format(
      formatBytes(NEED), formatBytes(NEED - free - oldSize)))
    if #cleanup > 0 then
      print("发现旧备份/失败残留：")
      for _, path in ipairs(cleanup) do print("  " .. path .. "  " .. formatBytes(dirSize(path))) end
      if prompt("删除这些旧备份/残留以释放空间？[y/N] "):lower() == "y" then
        for _, path in ipairs(cleanup) do pcall(fs.delete, path) end
        cleanup = {}
        if fs.getFreeSpace then
          local ok, value = pcall(fs.getFreeSpace, "/")
          if ok and type(value) == "number" then free = value end
        end
        print("清理后可用：" .. (free and formatBytes(free) or "未知"))
      end
    end
  end

  if free and free + oldSize < NEED then
    print("空间仍不足，未删除旧客户端。")
    print("请清理其他文件，或联系服主提高 computer_space_limit 后重试。")
    return
  end

  -- 删除旧客户端前，先把新安装器和定制文件下载到内存并校验。
  print("")
  print("下载并校验新安装器与定制文件...")
  local installer = assert(load(download(BASE .. "/ncm-installer.lua"), "=ncm-installer", "t", _ENV))
  local custom = {}
  for _, file in ipairs(FILES) do
    local data = download(BASE .. "/files/ncm/" .. file)
    assert(load(data, "@" .. file, "t", _ENV))
    custom[file] = data
  end

  local keep = {}
  for _, name in ipairs(KEEP) do
    local data = readFile("/ncm/" .. name)
    if data then keep[name] = data end
  end
  print("登录凭据 /ncm_cookie " .. (fs.exists("/ncm_cookie") and "存在，将保留" or "不存在"))
  print("解码配置 " .. (next(keep) and "已暂存" or "未找到，将使用默认"))

  if prompt("将删除旧 /ncm 并安装 " .. VERSION .. "，继续？[y/N] "):lower() ~= "y" then
    print("已取消，旧客户端未改动。")
    return
  end

  print("删除旧 /ncm...")
  assert(fs.delete("/ncm"), "删除 /ncm 失败，请确认播放器已退出后重试")

  print("安装 ncm 库与依赖...")
  installer("https://cdn.jsdelivr.net/gh/colorgarden/NeteaseCloudMusicApiLibCCT@main",
    "https://cdn.jsdelivr.net/gh/AngusAU293/aeslua-cc@0.2.1-CC/src", "/")

  print("写入中文客户端...")
  for _, file in ipairs(FILES) do
    writeFile("/ncm/" .. file, custom[file])
  end
  for name, data in pairs(keep) do
    writeFile("/ncm/" .. name, data)
  end

  print("")
  print("升级完成：" .. VERSION)
  print("登录凭据 /ncm_cookie 未改动；解码设置已保留。")
  print("运行 ncm/cli 继续使用。")
end

local ok, reason = pcall(main)
if not ok then
  print("")
  print("升级失败：" .. tostring(reason))
  print("旧客户端可能已被删除；请重新运行本升级器或 install.lua。")
  error(tostring(reason), 0)
end
