-- SPDX-License-Identifier: GPL-2.0-only
-- CC:Tweaked: wget run <安装器网址>
local BASE = "https://cdn.jsdelivr.net/gh/minke114514-png/cc-music@v1.1.0"

local FILES = {
  "cli.lua", "player.lua", "decoder.lua", "lib/speaker.lua",
  "util/md5.lua", "util/json.lua", "util/aes.lua", "util/base64.lua",
  "util/gzip.lua", "util/request.lua", "module/song_url_v1.lua",
  "module/playlist_detail.lua", "module/playlist_track_all.lua",
  "module/captcha_sent.lua", "module/login_cellphone.lua",
}

local function download(url)
  local response, reason = http.get(url, nil, true)
  assert(response, "下载失败 " .. url .. ": " .. tostring(reason))
  local contents = response.readAll()
  response.close()
  assert(contents and contents ~= "", "下载内容为空: " .. url)
  return contents
end

local function install()
  assert(http, "请开启 HTTP API")
  assert(peripheral.find("speaker"), "请先连接扬声器")
  local stamp = tostring(os.epoch("utc"))
  local staging = "/.cc-music-stage-" .. stamp .. "/"
  local backup = "/ncm-backup-" .. stamp
  assert(not fs.exists(staging) and not fs.exists(backup), "请重新运行安装器")

  local ok, reason = pcall(function()
    print("安装 ncm 库和依赖...")
    local script = assert(load(download(BASE .. "/ncm-installer.lua"), "=ncm-installer", "t", _ENV))
    script("https://cdn.jsdelivr.net/gh/colorgarden/NeteaseCloudMusicApiLibCCT@main",
      "https://cdn.jsdelivr.net/gh/AngusAU293/aeslua-cc@0.2.1-CC/src", staging)

    print("安装中文客户端...")
    for _, file in ipairs(FILES) do
      local data = download(BASE .. "/files/ncm/" .. file)
      assert(load(data, "@" .. file, "t", _ENV))
      local dest = staging .. "ncm/" .. file
      fs.makeDir(fs.getDir(dest))
      local out = assert(fs.open(dest, "wb"), "无法写入 " .. file)
      out.write(data)
      out.close()
    end
    for _, file in ipairs({ "decode-channel.cfg", "decode-url.cfg" }) do
      local prior = "/ncm/" .. file
      if fs.exists(prior) and not fs.isDir(prior) then fs.copy(prior, staging .. "ncm/" .. file) end
    end

    if fs.exists("/ncm") then fs.move("/ncm", backup) end
    local installed, why = pcall(fs.move, staging .. "ncm", "/ncm")
    if not installed then
      if fs.exists(backup) and not fs.exists("/ncm") then fs.move(backup, "/ncm") end
      error(why, 0)
    end
  end)
  if fs.exists(staging) then pcall(fs.delete, staging) end
  if not ok then error(reason, 0) end
  if fs.exists(backup) then print("上一版保存在 " .. backup) end

  local hasAgent = fs.exists("/cc-agent.lua") or fs.exists("/agent.lua") or fs.exists("/cc-agent.cfg")
  if not hasAgent then
    local current = ""
    local prior = fs.open("/startup.lua", "r")
    if prior then current = prior.readAll(); prior.close() end
    if not current:find("ncm/cli", 1, true) then
      local startup = fs.open("/startup.lua", "a")
      if startup then
        startup.write('\nif fs.exists("/ncm/cli.lua") then shell.run("ncm/cli") end\n')
        startup.close()
      end
    end
  end
  print("安装完成。运行 ncm/cli")
  print("首次登录用 1) 登录和二维码工具")
end

local ok, reason = pcall(install)
if not ok then error("安装失败: " .. tostring(reason), 0) end
