-- Modified by cc-music (GPL-2.0) on 2026-12-05. Original: colorgarden/NeteaseCloudMusicApiLibCCT.
-- CC:Tweaked 网易云客户端。设备和自定义转码由解码模块接入。

package.path = "/?.lua;/?/init.lua;" .. package.path

local ncm = require("ncm")
local qr = require("ncm.util.qrcode")
local lib = require("ncm.lib")

-- The `speaker` program (cc_speakerlib) is installed into the library's own
-- dependency directory. It looks for cc_big_http.lua next to itself, so it must
-- always be launched by its absolute path rather than via shell.resolveProgram
-- (which searches the current directory and could pick up the ROM's unrelated
-- `speaker` program instead).
local SPEAKER_PROGRAM = lib.dir .. "/speaker.lua"

local COOKIE_FILE = "/ncm_cookie"

-- ============================================================================
-- Terminal helpers
-- ============================================================================

local function restoreTerminal()
  term.setBackgroundColour(colours.black)
  term.setTextColour(colours.white)
  term.clear()
  term.setCursorPos(1, 1)
end

local function clearScreen()
  term.setBackgroundColour(colours.black)
  term.setTextColour(colours.white)
  term.clear()
  term.setCursorPos(1, 1)
end

-- Prompt for one (trimmed) line of input. `read` is only called with no
-- arguments: in CC its first argument is a replace-character, not a prompt.
local function prompt(label)
  write(label)
  local line = read()
  if type(line) ~= "string" then return "" end
  return (line:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function waitForEnter()
  write("按回车继续...")
  read()
end

-- Turn a raised request answer (a table, see ncm.util.request) into a string.
local function errText(e)
  if type(e) == "table" then
    local body = e.body
    if type(body) == "table" and body.msg then return tostring(body.msg) end
    if e.message then return tostring(e.message) end
    return "请求失败（状态 " .. tostring(e.status) .. "）"
  end
  return tostring(e)
end

-- ============================================================================
-- Cookie persistence
-- ============================================================================

local function loadCookieString()
  if not fs.exists(COOKIE_FILE) then return nil end
  local f = fs.open(COOKIE_FILE, "r")
  if not f then return nil end
  local data = f.readAll()
  f.close()
  if type(data) == "string" and data ~= "" then return data end
  return nil
end

local function saveCookieString(str)
  local f = fs.open(COOKIE_FILE, "w")
  if not f then return false end
  f.write(str)
  f.close()
  return true
end

local cookie = loadCookieString()

-- ============================================================================
-- Playback
-- ============================================================================

local function findSpeaker()
  if peripheral and peripheral.find then return peripheral.find("speaker") end
  return nil
end

-- Hand a link to the `speaker` program. For anything that is not DFPWM it asks
-- its configured transcode service (-server) for a DFPWM stream and plays that,
-- which costs the computer almost no CPU - the way to get smooth audio when
-- local decoding cannot keep up, and the only option for mp3/aac, which the
-- pure-Lua decoder cannot touch at all.
local function clipList(text, width)
  text = tostring(text or ""):gsub("[%z\1-\31\127]", " ")
  local used, last = 0, 0
  for glyph, nextOffset in text:gmatch("([%z\1-\127\194-\244][\128-\191]*)()") do
    used = used + (glyph:byte() >= 224 and 2 or 1)
    if used > width then break end
    last = nextOffset - 1
  end
  return text:sub(1, last)
end

local function pickList(title, lines, anchor, default)
  anchor = anchor or 1
  while true do
    local w, h = term.getSize()
    local rows = math.max(1, h - 4)
    local pages = math.ceil(#lines / rows)
    local page = math.min(pages, math.floor((anchor - 1) / rows) + 1)
    local first = (page - 1) * rows + 1
    local last = math.min(first + rows - 1, #lines)

    clearScreen()
    local suffix = pages > 1 and (" [%d/%d]"):format(page, pages) or ""
    term.write(clipList(title, w - #suffix) .. suffix)
    for i = first, last do
      term.setCursorPos(1, i - first + 2)
      term.write(clipList(lines[i], w))
    end
    term.setTextColor(colors.cyan)
    if pages > 1 then
      term.setCursorPos(1, h - 1)
      term.write("[上页]")
      term.setCursorPos(8, h - 1)
      term.write("[下页]")
    end
    term.setCursorPos(15, h - 1)
    term.write("[返回]")
    term.setTextColor(colors.white)
    term.setCursorPos(1, h)
    term.write(default and "序号/回车选默认" or "序号回车 / Esc 返回")
    local input = ""
    while true do
      local ev, key, x, y = os.pullEvent()
      local turn
      if ev == "char" and key:match("^[0-9nNpP]$") and #input < 4 then
        input = input .. key
        term.write(key)
      elseif ev == "key" then
        if key == keys.escape then return nil end
        if key == keys.backspace and input ~= "" then
          input = input:sub(1, -2)
          local col = term.getCursorPos()
          term.setCursorPos(col - 1, h)
          term.write(" ")
          term.setCursorPos(col - 1, h)
        elseif key == keys.enter then
          if input == "" then return default end
          if input:lower() == "p" then turn = -1
          elseif input:lower() == "n" then turn = 1
          else
            local index = tonumber(input)
            if index and lines[index] then return index end
            break
          end
        end
      elseif ev == "mouse_click" and key == 1 then
        if y == h - 1 then
          if x >= 15 and x <= 20 then return nil end
          if pages > 1 then
            if x >= 1 and x <= 6 then turn = -1 end
            if x >= 8 and x <= 13 then turn = 1 end
          end
        elseif y >= 2 and y <= last - first + 2 then
          return first + y - 2
        end
      elseif ev == "term_resize" then
        break
      end
      if turn then
        anchor = (math.max(1, math.min(pages, page + turn)) - 1) * rows + 1
        break
      end
    end
  end
end

local decoder = require("ncm.decoder")
local player = require("ncm.player")
local CHANNEL_FILE = "/ncm/decode-channel.cfg"
local channel = decoder.defaultChannel
do
  local file = fs.open(CHANNEL_FILE, "r")
  if file then
    local saved = file.readLine()
    file.close()
    if saved == "public" then channel = "public" end
    if (saved == "service" or saved == "vps") and decoder.configured() then channel = "service" end
  end
end

local function channelName()
  return channel == "service" and decoder.label or "原服务"
end

local function chooseDecoder()
  clearScreen()
  print("解码渠道: " .. channelName())
  print("")
  print("  1) " .. decoder.label)
  print("  2) 原服务")
  print("  回车返回")
  local choice = prompt("请选择: ")
  if choice == "" then return end
  local value
  if choice == "1" then
    local ok, reason = decoder.configure(prompt)
    if not ok then
      if reason then print(reason); waitForEnter() end
      return
    end
    value = "service"
  elseif choice == "2" then
    value = "public"
  else
    print("无效选择")
    waitForEnter()
    return
  end
  local file = fs.open(CHANNEL_FILE, "w")
  if not file then
    print("保存失败")
    waitForEnter()
    return
  end
  file.writeLine(value)
  file.close()
  channel = value
end

local function playTrack(track, navigation)
  clearScreen()
  print(clipList("正在获取: " .. track.title, term.getSize()))
  local resolved, response = pcall(ncm.song_url_v1, { id = track.id, level = "lossless", cookie = cookie })
  local entry = resolved and response and response.body and response.body.data and response.body.data[1]
  if not entry or not entry.url or entry.url == "" then
    print("没有可播放的音源")
    sleep(1)
    return "unavailable"
  end

  local ok, action = pcall(function()
    local readPcm
    if channel == "service" then
      readPcm = decoder.prepare()
      if not readPcm then return "back" end
    end
    return player.play(entry.url, track.title, navigation, readPcm)
  end)
  if ok then return action end
  if tostring(action):find("Terminated", 1, true) then error(action, 0) end
  clearScreen()
  print(tostring(action))
  waitForEnter()
  return "back"
end

local function playQueue(tracks, index, mode)
  local count, unavailable = #tracks, 0
  while true do
    local action = playTrack(tracks[index], { previous = index > 1, next = index < count })
    if action == "previous" and index > 1 then
      index = index - 1
    elseif action == "next" and index < count then
      index = index + 1
    elseif action == "ended" or action == "unavailable" then
      unavailable = action == "unavailable" and unavailable + 1 or 0
      if mode == 1 or unavailable >= count or (mode == 4 and unavailable > 0) then return index end
      if mode == 2 then
        if index == count then return index end
        index = index + 1
      elseif mode == 3 then
        index = index % count + 1
      elseif mode == 5 and count > 1 then
        local nextIndex = math.random(count - 1)
        index = nextIndex >= index and nextIndex + 1 or nextIndex
      end
    else
      return index
    end
  end
end

local PLAY_MODES = {
  "1. 只播这一首",
  "2. 从这里顺序播放",
  "3. 列表循环",
  "4. 单曲循环",
  "5. 随机播放",
}

local function browseTracks(title, tracks)
  local labels = {}
  for i, track in ipairs(tracks) do labels[i] = ("%2d. %s"):format(i, track.title) end
  local anchor
  while true do
    local index = pickList(title, labels, anchor)
    if not index then return end
    anchor = index
    local mode = pickList("播放模式", PLAY_MODES, nil, 1)
    if mode then anchor = playQueue(tracks, index, mode) end
  end
end

local function doPlayById()
  clearScreen()
  local id = prompt("歌曲 ID: ")
  if id == "" then return end
  local mode = pickList("播放模式", { PLAY_MODES[1], "2. 单曲循环" }, nil, 1)
  if mode then
    playQueue({ { id = tonumber(id) or id, title = "歌曲 " .. id } }, 1, mode == 2 and 4 or 1)
  end
end

local function doPlayDfpwm()
  clearScreen()
  print("仅支持 DFPWM 本地播放")
  local target = prompt("DFPWM 路径或 URL: ")
  if target == "" then return end

  local bare = target:lower():match("^([^?]*)") or target:lower()
  if not bare:match("%.dfpwm$") then
    print("拒绝：必须以 .dfpwm 结尾")
    print("请先在 PC 上转好 DFPWM")
    waitForEnter()
    return
  end

  local speaker = findSpeaker()
  if not speaker then
    print("没有连接扬声器")
    waitForEnter()
    return
  end

  local isUrl = target:match("^https?://") ~= nil
  if isUrl and fs.exists(SPEAKER_PROGRAM) then
    print("启动播放器（直通）...")
    shell.run(SPEAKER_PROGRAM, target, "-id", "ncm_cli")
    return
  end

  local audio = require("ncm.util.audio")
  print("本地播放中...")
  local count, err
  if isUrl then
    count, err = audio.playUrl(target, { volume = 1.0, speaker = speaker })
  else
    count, err = audio.playFile(target, { volume = 1.0, speaker = speaker })
  end
  if not count then
    print("播放失败: " .. tostring(err))
  else
    print(("完成：播放 %.1f 秒"):format(count / 48000))
  end
  waitForEnter()
end

-- ============================================================================
-- Search
-- ============================================================================

local function doSearch()
  clearScreen()
  local keyword = prompt("搜索关键词: ")
  if keyword == "" then return end
  print("搜索中...")
  local ok, res = pcall(ncm.search, { keywords = keyword, type = 1, limit = 30, cookie = cookie })
  if not ok then
    print("搜索失败: " .. errText(res))
    waitForEnter()
    return
  end
  local songs = (res.body and res.body.result and res.body.result.songs) or {}
  if #songs == 0 then
    print("没有结果: " .. keyword)
    waitForEnter()
    return
  end
  local tracks = {}
  for i, song in ipairs(songs) do
    local artist = song.artists and song.artists[1] and song.artists[1].name or "?"
    tracks[i] = { id = song.id, title = tostring(song.name) .. " - " .. tostring(artist) }
  end
  browseTracks("搜索 " .. keyword, tracks)
end

local function doImportCookie()
  clearScreen()
  print("导入凭据")
  print("从浏览器开发者工具复制")
  print("（Application -> Cookies）")
  print("分两段粘贴，每段最多 500")
  io.write("第一段: ")
  local p1 = read() or ""
  io.write("第二段（没有就回车）: ")
  local p2 = read() or ""
  local ck = (p1 .. p2):gsub("^%s+", ""):gsub("%s+$", "")
  if ck == "" then
    print("已取消（空）")
    waitForEnter()
    return
  end
  local f = fs.open(COOKIE_FILE, "w")
  f.write(ck)
  f.close()
  cookie = ck
  print("已保存，正在验证...")
  local ok, res = pcall(ncm.user_account, { cookie = ck })
  if ok and res.body and res.body.profile then
    print("已登录: " .. tostring(res.body.profile.nickname))
  else
    print("验证失败: " .. (ok and "没有账号信息" or errText(res)))
  end
  waitForEnter()
end

local function doLoginUrl()
  clearScreen()
  print("正在申请登录链接...")
  local ok, res = pcall(ncm.login_qr_key, {})
  if not ok then
    print("登录失败: " .. errText(res))
    waitForEnter()
    return
  end
  local unikey = res.body and res.body.data and res.body.data.unikey
  if not unikey then
    print("服务器没有返回登录 key")
    waitForEnter()
    return
  end
  local okCreate, created = pcall(ncm.login_qr_create, { key = unikey })
  if not okCreate then
    print("生成登录链接失败: " .. errText(created))
    waitForEnter()
    return
  end
  local qrurl = created.body and created.body.data and created.body.data.qrurl
  if not qrurl then
    print("没有返回登录链接")
    waitForEnter()
    return
  end

  clearScreen()
  print("链接粘贴到 qr-tool.html:")
  print("（或在手机上打开）：")
  print("")
  local tw = 26
  local okSize, w = pcall(term.getSize)
  if okSize and w then tw = w end
  local total = 0
  do local _, n = qrurl:gsub("()", "") total = n - 1 end
  local pos = 1
  while pos <= total do
    print(qrurl:sub(pos, pos + tw - 1))
    pos = pos + tw
  end
  print("")
  print("等待扫码确认...")

  local last
  while true do
    sleep(1)
    local okCheck, s = pcall(ncm.login_qr_check, { key = unikey })
    if okCheck then
      local code = s.body and s.body.code
      if code == 800 then
        print("链接已过期，请重新登录")
        waitForEnter()
        return
      elseif code == 803 then
        local ck = s.body and s.body.cookie
        if (type(ck) ~= "string" or ck == "") and type(s.cookie) == "table" then
          ck = table.concat(s.cookie, "; ")
        end
        clearScreen()
        if type(ck) == "string" and ck ~= "" then
          cookie = ck
          if saveCookieString(ck) then
            print("登录成功，凭据已保存")
          else
            print("登录成功，但凭据保存失败")
          end
        else
          print("登录成功但没拿到凭据")
        end
        waitForEnter()
        return
      elseif code == 802 then
        if last ~= 802 then print("已扫码，请在手机上确认...") end
      elseif code == 801 then
        if last ~= 801 then print("等待扫码确认...") end
      elseif code then
        print("状态: " .. tostring(code))
      end
      last = code
    end
  end
end

local function doLogin()
  doLoginUrl()
end

local function openPlaylist(playlist)
  clearScreen()
  print("正在加载曲目...")
  local ok, res = pcall(ncm.playlist_detail, { id = playlist.id, cookie = cookie })
  local detail = ok and res.body and res.body.playlist
  if not detail then
    print("歌单详情失败: " .. errText(res))
    waitForEnter()
    return
  end
  local ids = {}
  local entries = detail.trackIds and #detail.trackIds > 0 and detail.trackIds or detail.tracks or {}
  for _, entry in ipairs(entries) do ids[#ids + 1] = entry.id end
  if #ids == 0 then
    print("歌单是空的")
    waitForEnter()
    return
  end

  local names = {}
  for start = 1, #ids, 100 do
    local batch = {}
    for i = start, math.min(start + 99, #ids) do batch[#batch + 1] = tostring(ids[i]) end
    local found, songs = pcall(ncm.song_detail, { ids = table.concat(batch, ","), cookie = cookie })
    for _, song in ipairs(found and songs.body and songs.body.songs or {}) do
      local artist = song.artists and song.artists[1] and song.artists[1].name or "?"
      names[song.id] = tostring(song.name) .. " - " .. tostring(artist)
    end
  end
  local tracks = {}
  for i, id in ipairs(ids) do tracks[i] = { id = id, title = names[id] or ("歌曲 " .. tostring(id)) } end
  browseTracks(tostring(playlist.name), tracks)
end

local function doPlaylists()
  clearScreen()
  if not cookie then
    print("未登录（没有保存的凭据）")
    waitForEnter()
    return
  end
  print("正在加载歌单...")
  local ok, acc = pcall(ncm.user_account, { cookie = cookie })
  if not ok or not acc.body or not acc.body.profile then
    print("账号检查失败: " .. errText(acc))
    waitForEnter()
    return
  end
  local found, res = pcall(ncm.user_playlist, { uid = acc.body.profile.userId, limit = 1000, cookie = cookie })
  local playlists = found and res.body and res.body.playlist
  if not playlists or #playlists == 0 then
    print(playlists and "没有歌单" or ("歌单请求失败: " .. errText(res)))
    waitForEnter()
    return
  end

  local labels = {}
  for i, playlist in ipairs(playlists) do
    local tag = playlist.specialType == 5 and " *" or ""
    labels[i] = ("%3d. %s (%s)%s"):format(i, tostring(playlist.name), tostring(playlist.trackCount), tag)
  end
  local anchor
  while true do
    local index = pickList("我的歌单", labels, anchor)
    if not index then return end
    anchor = index
    openPlaylist(playlists[index])
  end
end

local function doShowAccount()
  clearScreen()
  if not cookie then
    print("未登录（没有保存的凭据）")
  else
    local ok, res = pcall(ncm.user_account, { cookie = cookie })
    if not ok then
      print("Account check failed: " .. errText(res))
    else
      local profile = res.body and res.body.profile
      if profile and profile.nickname then
        print("Logged in as: " .. tostring(profile.nickname))
        if profile.userId then print("用户 ID: " .. tostring(profile.userId)) end
      else
        print("凭据已加载，读取账号失败")
      end
    end
  end
  waitForEnter()
end

local function doLogout()
  clearScreen()
  if not cookie then
    print("未登录")
  else
    local ok, res = pcall(ncm.logout, { cookie = cookie })
    if not ok then
      print("服务器登出失败: " .. errText(res))
    else
      print("已在服务器登出")
    end
    cookie = nil
    if fs.exists(COOKIE_FILE) then pcall(fs.delete, COOKIE_FILE) end
    print("已清除保存的凭据")
  end
  waitForEnter()
end

-- ============================================================================
-- Menu
-- ============================================================================

local function main()
  while true do
    clearScreen()
    print("==========================================")
    print("  网易云音乐 CC 客户端")
    print("==========================================")
    if cookie then
      print("登录态: 已加载 (" .. COOKIE_FILE .. ")")
    else
      print("登录态: 未登录")
    end
    print("")
    print("  1) 登录")
    print("  2) 搜索并播放")
    print("  3) 按 ID 播放")
    print("  4) 播放 DFPWM")
    print("  5) 我的歌单")
    print("  6) 查看账号")
    print("  7) 退出登录")
    print("  8) 退出")
    print("  9) 解码 [" .. channelName() .. "]")
    print("")

    local choice = prompt("请选择: ")
    if choice == "1" then
      doLogin()
    elseif choice == "2" then
      doSearch()
    elseif choice == "3" then
      doPlayById()
    elseif choice == "4" then
      doPlayDfpwm()
    elseif choice == "5" then
      doPlaylists()
    elseif choice == "6" then
      doShowAccount()
    elseif choice == "7" then
      doLogout()
    elseif choice == "9" then
      chooseDecoder()
    elseif choice == "8" or choice == "q" or choice == "Q" then
      return
    else
      print("无效选择: " .. choice)
      waitForEnter()
    end
  end
end

-- Ctrl+T (and any other error) unwinds through this pcall; the terminal is
-- always restored afterwards.
local ok, err = pcall(main)
restoreTerminal()
if not ok then
  local msg = tostring(err)
  if not msg:find("Terminated", 1, true) then
    print("Program error: " .. msg)
  end
end
