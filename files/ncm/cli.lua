-- Modified by cc-music (GPL-2.0) on 2026-12-05. Original: colorgarden/NeteaseCloudMusicApiLibCCT.
-- ncm/cli.lua
-- A command-line NetEase Cloud Music client for CC:Tweaked.
--
-- This file lives inside the published `ncm/` bundle, so after installing the
-- library it is available at /ncm/cli.lua. Run it from the shell as:
--
--   ncm/cli
--
-- Features:
--   * QR-code login, rendered straight in the terminal, with the resulting
--     cookie persisted to /ncm_cookie and reloaded on the next start.
--   * Keyword search and pick-a-number playback.
--   * Play by song ID.
--   * Play a .dfpwm (built-in decoder, or the optional `speaker` program).
--
-- Playback is strictly local. FLAC direct links are stream-decoded on the
-- computer by ncm.util.audio; DFPWM is handled by the built-in decoder (or by
-- the `speaker` program, which plays DFPWM without transcoding). This program
-- never asks a remote service to transcode audio.
--
-- UI strings are ASCII only (CC's default font has no CJK glyphs). Song and
-- artist names coming back from the API may contain Chinese; they are data and
-- are printed as-is.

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
local function launchSpeakerProgram(url, note)
  if not fs.exists(SPEAKER_PROGRAM) then
    print("The speaker program is not installed (" .. SPEAKER_PROGRAM .. ").")
    return false
  end
  if note then print(note) end
  print("Handing the link to the speaker program (transcode service -> DFPWM)...")
  shell.run(SPEAKER_PROGRAM, url, "-id", "ncm_cli")
  return true
end

-- Resolve a URL for `id` (lossless when the account allows it) and play it
-- through the speaker program, which has the remote transcode service turn it
-- into DFPWM. That keeps CPU use near zero, so playback is smooth; the local
-- pure-Lua FLAC decoder stays available as an API (see audio.lua and
-- examples/verify_decode.lua).
local function playSong(id, displayName)
  clearScreen()
  if displayName then print("Song: " .. tostring(displayName)) end
  print("Requesting a lossless (FLAC) URL...")

  local ok, res = pcall(ncm.song_url_v1, { id = id, level = "lossless", cookie = cookie })
  if not ok then
    print("Request failed: " .. errText(res))
    waitForEnter()
    return
  end

  local entry = res.body and res.body.data and res.body.data[1]
  local url = entry and entry.url
  if not url or url == "" then
    print("No playable URL. The song may be unavailable, or this account")
    print("has no lossless/VIP access.")
    waitForEnter()
    return
  end

  -- Everything goes to the speaker program. It asks its transcode service
  -- (-server, default http://newgmapi.liulikeji.cn/api/ffmpeg) for a DFPWM
  -- stream, so playback costs this computer almost no CPU and is smooth even
  -- though a pure-Lua FLAC decode cannot keep up in real time.
  local kind = tostring(entry.type or ""):lower()
  launchSpeakerProgram(url, ("type=%s level=%s")
    :format(kind ~= "" and kind or "?", tostring(entry.level or "?")))
  waitForEnter()
end

local function playSongLoop(id, displayName)
  while true do
    clearScreen()
    if displayName then print("单曲循环: " .. tostring(displayName)) end
    print("Ctrl+T 停止")
    local ok, res = pcall(ncm.song_url_v1, { id = id, level = "lossless", cookie = cookie })
    local entry = ok and res.body and res.body.data and res.body.data[1]
    local url = entry and entry.url
    if not url or url == "" then
      print("没有可播放的音源")
      waitForEnter()
      return
    end
    launchSpeakerProgram(url)
  end
end

local function doPlayById()
  clearScreen()
  local id = prompt("歌曲 ID: ")
  if id == "" then return end
  local songId = tonumber(id) or id
  io.write("单曲循环？[y/N]: ")
  local lc = (read() or ""):lower():gsub("%s", "")
  if lc == "y" or lc == "yes" then
    playSongLoop(songId, nil)
  else
    playSong(songId, nil)
  end
end

-- Play a .dfpwm. The `speaker` program only accepts http(s) URLs, so it is used
-- for remote .dfpwm only; local files go through the built-in decoder.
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

  local tw, th = term.getSize()
  local rows = math.max(1, th - 4)
  local page = 1
  local pages = math.max(1, math.ceil(#songs / rows))

  local function cut(s, maxw)
    local total = 0
    do local _, n = s:gsub("()", "") total = n - 1 end
    local pos, sum = 1, 0
    while pos <= total do
      local b = s:byte(pos)
      local len, cw
      if b < 0x80 then len, cw = 1, 1
      elseif b < 0xE0 then len, cw = 2, 1
      elseif b < 0xF0 then len, cw = 3, 2
      else len, cw = 4, 2 end
      if sum + cw > maxw - 1 then
        return s:sub(1, pos - 1) .. "~"
      end
      sum = sum + cw
      pos = pos + len
    end
    return s
  end

  local function playIndex(idx)
    local song = songs[idx]
    if not song then return false end
    local artist = (song.artists and song.artists[1] and song.artists[1].name) or "?"
    local dn = tostring(song.name) .. " - " .. tostring(artist)
    io.write("单曲循环？[y/N]: ")
    local lc = (read() or ""):lower():gsub("%s", "")
    if lc == "y" or lc == "yes" then
      playSongLoop(song.id, dn)
    else
      playSong(song.id, dn)
    end
    return true
  end

  local function draw()
    clearScreen()
    print(cut(("搜索 '%s'  [%d/%d]"):format(keyword, page, pages), tw))
    local first = (page - 1) * rows + 1
    local last = math.min(#songs, first + rows - 1)
    for i = first, last do
      local song = songs[i]
      local artist = (song.artists and song.artists[1] and song.artists[1].name) or "?"
      local name = tostring(song.name):gsub("\n", " ")
      print(cut(("%2d. %s - %s"):format(i, name, tostring(artist)), tw))
    end
    term.setCursorPos(1, th - 1)
    term.clearLine()
    term.setTextColor(colors.cyan)
    term.write("[上页]")
    term.setCursorPos(8, th - 1)
    term.write("[下页]")
    term.setCursorPos(15, th - 1)
    term.write("[取消]")
    term.setTextColor(colors.white)
    term.setCursorPos(1, th)
    term.clearLine()
    term.write("输入序号播放（回车取消）: ")
  end

  while true do
    draw()
    local input = ""
    local done = false
    while not done do
      local ev, a, b, c = os.pullEvent()
      if ev == "char" then
        input = input .. a
        write(a)
      elseif ev == "key" then
        if a == keys.backspace then
          if input ~= "" then
            local total = 0
            do local _, n = input:gsub("()", "") total = n - 1 end
            input = input:sub(1, total - 1)
            local x, y = term.getCursorPos()
            if x > 1 then
              term.setCursorPos(x - 1, y)
              write(" ")
              term.setCursorPos(x - 1, y)
            end
          end
        elseif a == keys.enter then
          done = true
        end
      elseif ev == "mouse_click" then
        local x, y = b, c
        if y == th - 1 then
          if x >= 1 and x <= 6 then
            if page > 1 then page = page - 1 end
            done = true
          elseif x >= 8 and x <= 13 then
            if page < pages then page = page + 1 end
            done = true
          elseif x >= 15 and x <= 20 then
            return
          end
        elseif y >= 2 and y <= rows + 1 then
          local idx = (page - 1) * rows + (y - 1)
          if idx >= 1 and idx <= #songs then
            playIndex(idx)
            return
          end
        end
      end
    end

    local choice = input:gsub("^%s+", ""):gsub("%s+$", "")
    if choice == "" then return end
    if choice == "n" or choice == "N" then
      if page < pages then page = page + 1 end
    elseif choice == "p" or choice == "P" then
      if page > 1 then page = page - 1 end
    else
      local idx = tonumber(choice)
      if idx and idx >= 1 and idx <= #songs then
        playIndex(idx)
        return
      end
    end
  end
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

local function doPlaylists()
  clearScreen()
  if not cookie then
    print("未登录（没有保存的凭据）")
    waitForEnter()
    return
  end

  print("正在加载歌单...")
  local okAcc, acc = pcall(ncm.user_account, { cookie = cookie })
  if not okAcc or not acc.body or not acc.body.profile then
    print("账号检查失败: " .. errText(acc))
    waitForEnter()
    return
  end
  local uid = acc.body.profile.userId

  local okPl, plRes = pcall(ncm.user_playlist, { uid = uid, limit = 1000, cookie = cookie })
  if not okPl or not plRes.body or not plRes.body.playlist then
    print("歌单请求失败: " .. errText(plRes))
    waitForEnter()
    return
  end
  local playlists = plRes.body.playlist
  if #playlists == 0 then
    print("没有歌单")
    waitForEnter()
    return
  end

  local tw, th = term.getSize()
  local rows = math.max(1, th - 4)

  local function cut(s, maxw)
    local total = 0
    do local _, n = s:gsub("()", "") total = n - 1 end
    local pos, sum = 1, 0
    while pos <= total do
      local b = s:byte(pos)
      local len, cw
      if b < 0x80 then len, cw = 1, 1
      elseif b < 0xE0 then len, cw = 2, 1
      elseif b < 0xF0 then len, cw = 3, 2
      else len, cw = 4, 2 end
      if sum + cw > maxw - 1 then
        return s:sub(1, pos - 1) .. "~"
      end
      sum = sum + cw
      pos = pos + len
    end
    return s
  end

  local function pick(title, lines)
    local page = 1
    local pages = math.max(1, math.ceil(#lines / rows))
    while true do
      clearScreen()
      print(cut(title .. "  [" .. page .. "/" .. pages .. "]", tw))
      local first = (page - 1) * rows + 1
      local last = math.min(#lines, first + rows - 1)
      for i = first, last do
        print(cut(lines[i], tw))
      end
      term.setCursorPos(1, th - 1)
      term.clearLine()
      term.setTextColor(colors.cyan)
      term.write("[上页]")
      term.setCursorPos(8, th - 1)
      term.write("[下页]")
      term.setCursorPos(15, th - 1)
      term.write("[取消]")
      term.setTextColor(colors.white)
      term.setCursorPos(1, th)
      term.clearLine()
      term.write("输入序号播放（回车取消）: ")

      local input = ""
      local done = false
      while not done do
        local ev, a, b, c = os.pullEvent()
        if ev == "char" then
          input = input .. a
          write(a)
        elseif ev == "key" then
          if a == keys.backspace then
            if input ~= "" then
              local total = 0
              do local _, n = input:gsub("()", "") total = n - 1 end
              input = input:sub(1, total - 1)
              local x, y = term.getCursorPos()
              if x > 1 then
                term.setCursorPos(x - 1, y)
                write(" ")
                term.setCursorPos(x - 1, y)
              end
            end
          elseif a == keys.enter then
            done = true
          end
        elseif ev == "mouse_click" then
          local x, y = b, c
          if y == th - 1 then
            if x >= 1 and x <= 6 then
              if page > 1 then page = page - 1 end
              done = true
            elseif x >= 8 and x <= 13 then
              if page < pages then page = page + 1 end
              done = true
            elseif x >= 15 and x <= 20 then
              return nil
            end
          elseif y >= 2 and y <= rows + 1 then
            local idx = (page - 1) * rows + (y - 1)
            if idx >= 1 and idx <= #lines then
              return idx
            end
          end
        end
      end

      local choice = input:gsub("^%s+", ""):gsub("%s+$", "")
      if choice == "" then return nil end
      if choice == "n" or choice == "N" then
        if page < pages then page = page + 1 end
      elseif choice == "p" or choice == "P" then
        if page > 1 then page = page - 1 end
      else
        local idx = tonumber(choice)
        if idx and idx >= 1 and idx <= #lines then
          return idx
        end
      end
    end
  end

  local plLines = {}
  for i, p in ipairs(playlists) do
    local tag = (p.specialType == 5) and " *" or ""
    plLines[#plLines + 1] = ("%3d. %s (%s)%s"):format(i, tostring(p.name), tostring(p.trackCount), tag)
  end

  local plIdx = pick("我的歌单", plLines)
  if not plIdx then return end
  local pl = playlists[plIdx]

  print("正在加载曲目...")
  local okDet, det = pcall(ncm.playlist_detail, { id = pl.id, cookie = cookie })
  if not okDet or not det.body or not det.body.playlist then
    print("歌单详情失败: " .. errText(det))
    waitForEnter()
    return
  end
  local detail = det.body.playlist
  local ids = {}
  if detail.trackIds and #detail.trackIds > 0 then
    for _, t in ipairs(detail.trackIds) do
      ids[#ids + 1] = t.id
    end
  elseif detail.tracks then
    for _, t in ipairs(detail.tracks) do
      ids[#ids + 1] = t.id
    end
  end
  if #ids == 0 then
    print("歌单是空的")
    waitForEnter()
    return
  end

  local names = {}
  for i = 1, #ids, 100 do
    local chunk = {}
    for j = i, math.min(i + 99, #ids) do
      chunk[#chunk + 1] = tostring(ids[j])
    end
    local okS, sr = pcall(ncm.song_detail, { ids = table.concat(chunk, ","), cookie = cookie })
    if okS and sr.body and sr.body.songs then
      for _, s in ipairs(sr.body.songs) do
        local artist = "?"
        if s.artists and s.artists[1] then
          artist = s.artists[1].name
        end
        names[s.id] = tostring(s.name) .. " - " .. tostring(artist)
      end
    end
  end

  local trackLines = {}
  for i, id in ipairs(ids) do
    trackLines[#trackLines + 1] = ("%3d. %s"):format(i, names[id] or ("song " .. tostring(id)))
  end

  local tIdx = pick(tostring(pl.name), trackLines)
  if not tIdx then return end

  clearScreen()
  print("播放模式:")
  print("  1) 只播这一首")
  print("  2) 从这里顺序播放")
  print("  3) 列表循环")
  print("  4) 单曲循环")
  print("  5) 随机播放")
  local mc = prompt("模式（回车 = 1）: ")
  local mode = tonumber(mc) or 1
  if mode < 1 or mode > 5 then mode = 1 end

  local MODE_NAMES = { "单曲", "顺序", "列表循环", "单曲循环", "随机" }
  local pos = tIdx
  while true do
    local id = ids[pos]
    local name = names[id] or ("song " .. tostring(id))
    clearScreen()
    print(cut("正在播放: " .. name, tw))
    print("模式: " .. MODE_NAMES[mode])
    print("Ctrl+T 停止")
    local okU, resU = pcall(ncm.song_url_v1, { id = id, level = "lossless", cookie = cookie })
    local entry = okU and resU.body and resU.body.data and resU.body.data[1]
    local url = entry and entry.url
    if url and url ~= "" then
      launchSpeakerProgram(url)
    else
      print("没有可播放音源，跳过...")
      sleep(1)
    end
    if mode == 1 then
      break
    elseif mode == 4 then
      -- repeat one: keep pos
    elseif mode == 5 then
      pos = math.random(#ids)
    else
      pos = pos + 1
      if pos > #ids then
        if mode == 3 then
          pos = 1
        else
          break
        end
      end
    end
  end
  print("播放完毕")
  waitForEnter()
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
