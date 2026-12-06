-- cc-music 一键安装器（CC:Tweaked）
-- 用法: wget run <本文件的 URL>
--
-- 流程: 环境检查 -> 安装官方 ncm 库与依赖 -> 覆盖定制客户端文件 -> 设置开机自启
-- 不落地安装程序本身（wget run 在内存中执行），结束时只留下 /ncm/ 程序本体。

local BASE = "https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@v1.0.0"

local function say(s) print(s) end
local function fail(s)
  print("")
  print("安装失败: " .. tostring(s))
  error("install failed", 0)
end

-- 1. 环境检查
if not http then
  fail("没有 HTTP 能力：请使用高级电脑（Advanced Computer）并开启 http API")
end
if not peripheral.find("speaker") then
  fail("没有检测到扬声器：请先连接并在电脑旁放置扬声器")
end
say("环境检查: 高级电脑 + HTTP + 扬声器 OK")

-- 2. 安装官方 ncm 库与依赖（下载非交互安装器并执行）
say("")
say("=== 第 1 步: 安装 ncm 库与依赖 ===")
local h, err = http.get(BASE .. "/ncm-installer.lua", nil, true)
if not h then
  fail("下载安装器失败: " .. tostring(err) .. "（检查网络与 http 白名单）")
end
local installerCode = h.readAll()
h.close()
if type(installerCode) ~= "string" or #installerCode < 1000 then
  fail("安装器内容异常（长度不足）")
end
local chunk, loadErr = loadstring(installerCode, "ncm-installer")
if not chunk then
  fail("安装器语法错误: " .. tostring(loadErr))
end
local ok, runErr = pcall(chunk,
  "https://cdn.jsdelivr.net/gh/colorgarden/NeteaseCloudMusicApiLibCCT@main",
  "https://cdn.jsdelivr.net/gh/AngusAU293/aeslua-cc@0.2.1-CC/src")
if not ok then
  fail("ncm 安装失败: " .. tostring(runErr))
end

-- 3. 覆盖定制客户端文件
say("")
say("=== 第 2 步: 安装定制客户端 ===")
local FILES = {
  "cli.lua",
  "util/md5.lua",
  "util/json.lua",
  "util/aes.lua",
  "util/base64.lua",
  "util/gzip.lua",
  "util/request.lua",
  "module/song_url_v1.lua",
  "module/playlist_detail.lua",
  "module/playlist_track_all.lua",
  "module/captcha_sent.lua",
  "module/login_cellphone.lua",
}

local function mkdirp(dir)
  local cur = ""
  for seg in dir:gmatch("[^/]+") do
    cur = cur .. "/" .. seg
    if not fs.exists(cur) then
      fs.makeDir(cur)
    end
  end
end

local okCount = 0
for _, rel in ipairs(FILES) do
  local url = BASE .. "/files/ncm/" .. rel
  local hh, herr = http.get(url, nil, true)
  if not hh then
    fail("下载 " .. rel .. " 失败: " .. tostring(herr))
  end
  local data = hh.readAll()
  hh.close()
  if type(data) ~= "string" or data == "" then
    fail("下载 " .. rel .. " 内容为空")
  end
  local dest = "/ncm/" .. rel
  local dir = dest:match("^(.*)/[^/]*$")
  if dir and dir ~= "" then
    mkdirp(dir)
  end
  local f = fs.open(dest, "wb")
  if not f then
    fail("无法写入 " .. dest)
  end
  f.write(data)
  f.close()
  okCount = okCount + 1
  say(("  [%d/%d] %s"):format(okCount, #FILES, rel))
end

-- 4. 开机自启
say("")
say("=== 第 3 步: 开机自启 ===")
local START_LINE = 'if fs.exists("/ncm/cli.lua") then shell.run("ncm/cli") end'
local already = false
if fs.exists("/startup.lua") then
  local f = fs.open("/startup.lua", "r")
  if f then
    local content = f.readAll()
    f.close()
    if content:find("ncm/cli", 1, true) then
      already = true
    end
  end
end

local hasAgent = fs.exists("/cc-agent.lua") or fs.exists("/agent.lua") or fs.exists("/cc-agent.cfg")
if already then
  say("  开机自启已存在，跳过")
elseif hasAgent then
  say("  检测到这台电脑已有 cc-agent/agent，跳过自动自启以免冲突")
  say("  如果仍希望开机进网易云，手动在 /startup.lua 末尾添加:")
  say("  " .. START_LINE)
else
  local f = fs.open("/startup.lua", "a")
  if f then
    f.write("\n" .. START_LINE .. "\n")
    f.close()
    say("  已写入开机自启")
  else
    say("  无法写入 /startup.lua，请手动添加:")
    say("  " .. START_LINE)
  end
end

-- 5. 完成
say("")
say("=== 安装完成 ===")
say("运行 ncm/cli 启动网易云客户端")
say("首次登录: 选 1) 登录，把屏幕上的链接粘到 qr-tool.html")
say("生成二维码，用手机网易云 App 扫码并确认")
say("")
say("qr-tool.html 在电脑上双击打开，纯本地不联网")
