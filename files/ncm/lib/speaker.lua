-- SPDX-FileCopyrightText: 2021 The CC: Tweaked Developers
--
-- SPDX-License-Identifier: MPL-2.0

-- Adapted for cc-music: Chinese controls, track navigation and 48 kHz signed PCM input.
-- This file remains under MPL-2.0. See LICENSE-MPL-2.0 and NOTICE.
local context = ncmPlayback or {}
local fetchPcm, trackTitle, trackNavigation = context.fetchPcm, context.title, context.navigation
local pcmRate = fetchPcm and 48000 or 96000
local pcmSampleBytes = fetchPcm and 1 or 2

local function signedSamples(bytes, count)
    local samples = {}
    for i = 1, count do
        local byte = bytes:byte(i)
        samples[i] = byte < 128 and byte or byte - 256
    end
    return samples
end

-- speakerlib 播放入口，负责下载、转码、播放以及处理外部控制事件。

-- 程序所在目录，用来定位同目录下的可选依赖。
local base = "/" .. fs.getDir(shell.getRunningProgram())

-- 如存在 cc_big_http.lua，则优先使用它作为最终 DFPWM 文件下载器。
local httpx = {
    get = function(url, headers, binary) return http.get(url, headers, binary) end,
    post = function(url, body, headers) return http.post(url, body, headers) end,
}
if fs.exists(base .. "/cc_big_http.lua") then
    local ok, mod = pcall(dofile, base .. "/cc_big_http.lua")
    if ok and mod then
        httpx = mod
    end
end

-- 检测 CC Audio Expand 模组的 API 可用性
local hasAudioExpand = false
local audioOgg = nil
local audioPcm = nil
local hasPlayAudioEx = false

do
    local ok, mod = pcall(require, "cc.audio.ogg")
    if ok and mod and mod.decode then
        hasAudioExpand = true
        audioOgg = mod
    end
end

do
    local ok, mod = pcall(require, "cc.audio.pcm")
    if ok and mod and mod.convert then
        audioPcm = mod
    end
end

-- 检测 speaker.playAudioEx 方法
local testSpeaker = peripheral.find("speaker")
if testSpeaker and type(testSpeaker.playAudioEx) == "function" then
    hasPlayAudioEx = true
end

-- 对外暴露的播放状态，便于其他程序读取或控制当前播放。
-- 总时长，单位按 DFPWM 估算秒数计算。
getPlaymax = 0
-- 当前播放进度，单位按 DFPWM 估算秒数计算。
getPlay = 0
-- 外部请求的跳转目标，播放循环会读取并执行。
setPlay = 0
-- 播放是否处于开启状态，false 时各协程会退出。
Playopen = true
-- 播放是否暂停，true 时只处理控制，不继续送音频。
Playstop = false
-- 是否输出调试日志。
Playprint = false
-- 当前播放音量，范围 0 到 3。
setVolume = 1

-- 当前播放实例的状态信息，供事件和 UI 使用。
-- 当前实例的事件 ID，所有控制事件都依赖它做匹配。
local currentId = nil
-- 当前播放的主 URL，会显示在界面并写入状态事件。
local currentUrl = nil
-- 当前运行模式，取值为 ui 或 noui。
local currentMode = "noui"
-- 当前界面展示的状态文字，例如 Playing、Paused。
local currentStatus = "Starting"
-- 已加载的扬声器分组，按 main/left/right 保存外设句柄。
local speakers = { main = {}, left = {}, right = {} }
-- 默认扬声器配置文件，存在时优先作为默认分组来源。
local speakerConfigFile = "speaker_groups.cfg"

-- 仅在调试模式下输出日志。
local function log(...)
    if Playprint then
        print(...)
    end
end

-- 将单个扬声器名称或名称列表加入指定声道组。
local function addSpeaker(group, value)
    if type(value) == "string" then
        local sp = peripheral.wrap(value)
        if sp and peripheral.hasType(value, "speaker") then
            speakers[group][#speakers[group] + 1] = { name = value, speaker = sp }
        end
    elseif type(value) == "table" then
        for i = 1, #value do
            addSpeaker(group, value[i])
        end
    end
end

-- 读取默认扬声器配置文件，兼容 JSON 与 CC 序列化表格式。
local function readSpeakerConfigFile(path)
    if not fs.exists(path) then
        return nil
    end

    local handle = fs.open(path, "r")
    if not handle then
        return nil
    end

    local content = handle.readAll() or ""
    handle.close()

    local okJson, parsedJson = pcall(textutils.unserialiseJSON, content)
    if okJson and type(parsedJson) == "table" then
        return parsedJson
    end

    local okTable, parsedTable = pcall(textutils.unserialize, content)
    if okTable and type(parsedTable) == "table" then
        return parsedTable
    end

    return nil
end


-- 解析并装载扬声器配置，支持 JSON、逗号分隔列表以及自动扫描。
local function loadSpeakers(spec)
    speakers = { main = {}, left = {}, right = {} }

    -- 优先读取显式扬声器配置；未提供时根据外设名称自动分组。
    if spec and spec ~= "" then
        local ok, parsed = pcall(textutils.unserialiseJSON, spec)
        if ok and type(parsed) == "table" then
            addSpeaker("main", parsed.main)
            addSpeaker("left", parsed.left)
            addSpeaker("right", parsed.right)
        else
            for part in string.gmatch(spec, "[^,]+") do
                addSpeaker("main", part)
            end
            if #speakers.main == 0 then
                addSpeaker("main", spec)
            end
        end
    else
        local config = readSpeakerConfigFile(speakerConfigFile)
        if type(config) == "table" then
            addSpeaker("main", config.main)
            addSpeaker("left", config.left)
            addSpeaker("right", config.right)
        end

        if #speakers.main == 0 and #speakers.left == 0 and #speakers.right == 0 then
            local all = {}
            local used = {}
            local names = peripheral.getNames()
            for i = 1, #names do
                local name = names[i]
                if peripheral.hasType(name, "speaker") then
                    all[#all + 1] = name
                    if name == "left" then
                        addSpeaker("left", name)
                        used[name] = true
                    elseif name == "right" then
                        addSpeaker("right", name)
                        used[name] = true
                    end
                end
            end

            if #speakers.left == 0 or #speakers.right == 0 then
                -- 左右声道不成对时，退回到单一主声道播放。
                speakers = { main = {}, left = {}, right = {} }
                for i = 1, #all do
                    addSpeaker("main", all[i])
                end
            else
                -- 左右声道齐全时，其余扬声器默认归入主声道。
                for i = 1, #all do
                    if not used[all[i]] then
                        addSpeaker("main", all[i])
                    end
                end
            end
        end
    end
end


-- 解析命令行参数，整理成统一的播放配置表。
local function parseArgs(argv)
    if #argv == 0 then
        error("用法: speaker <网址> [选项]", 0)
    end

    local opts = {
        url = argv[1],
        lefturl = nil,
        righturl = nil,
        server = "http://newgmapi.liulikeji.cn/api/ffmpeg",
        noui = false,
        debug = false,
        volume = 1,
        pause = false,
        id = nil,
        speaker = nil,
        mainspeaker = nil,
        leftspeaker = nil,
        rightspeaker = nil,
    }

    local i = 2
    while i <= #argv do
        local a = argv[i]
        if a == "-lefturl" then
            i = i + 1
            opts.lefturl = argv[i]
        elseif a == "-righturl" then
            i = i + 1
            opts.righturl = argv[i]
        elseif a == "-server" then
            i = i + 1
            opts.server = argv[i] or opts.server
        elseif a == "-noui" then
            opts.noui = true
        elseif a == "-debug" then
            opts.debug = true
        elseif a == "-pause" then
            opts.pause = true
        elseif a == "-volume" then
            i = i + 1
            opts.volume = tonumber(argv[i]) or 1
        elseif a == "-id" then
            i = i + 1
            opts.id = argv[i]
        elseif a == "-musicid" then
            i = i + 1
            opts.musicid = argv[i]
        elseif a == "-speaker" then
            i = i + 1
            opts.speaker = argv[i]
        elseif a == "-mainspeaker" then
            i = i + 1
            opts.mainspeaker = argv[i]
        elseif a == "-leftspeaker" then
            i = i + 1
            opts.leftspeaker = argv[i]
        elseif a == "-rightspeaker" then
            i = i + 1
            opts.rightspeaker = argv[i]
        elseif a and a:sub(1, 1) ~= "-" and not opts.speaker then
            opts.speaker = a
        else
            error("未知选项: " .. tostring(a), 0)
        end
        i = i + 1
    end

    opts.volume = math.max(0, math.min(3, tonumber(opts.volume) or 1))
    if not opts.id or opts.id == "" then
        -- 未指定 ID 时生成一个事件 ID，用于区分多次播放实例。
        opts.id = tostring(os.epoch("utc")) .. "_" .. tostring(math.random(100000, 999999))
    end
    return opts
end

-- 打开最终播放文件流，仅用于已确认的 DFPWM 下载。
local function openStream(url)
    local h, err = httpx.get(url, nil, true)
    if not h then
        error("请求失败: " .. tostring(err or "未知错误"), 0)
    end
    return h
end

-- 只请求资源开头的一小段数据，用来判断格式并尽量读取长度信息。
local function openProbeStream(url, bytes)
    local headers = { Range = "bytes=0-" .. tostring(math.max(0, (bytes or 64) - 1)) }
    local h, err = http.get(url, headers, true)
    if not h then
        error("请求失败: " .. tostring(err or "未知错误"), 0)
    end
    return h
end

-- 从响应头中提取总字节数，优先读取 Content-Range，其次读取 Content-Length。
local function getContentLength(headers)
    headers = headers or {}
    local range = headers["Content-Range"] or headers["content-range"]
    if type(range) == "string" then
        local total = range:match("/(%d+)%s*$")
        if total then
            return tonumber(total) or 0
        end
    end

    return tonumber(headers["Content-Length"] or headers["content-length"] or "0") or 0
end

-- 请求转码服务，使用 http.post 发送原始地址并返回转码后的下载地址。
local function transcodeUrl(url, args, server, outputFormat)
    local body = textutils.serializeJSON({
        input_url = url,
        args = args,
        output_format = outputFormat or "dfpwm",
    })
    local response, err = http.post(server, body, { ["Content-Type"] = "application/json" })
    if not response then
        error("请求失败: " .. tostring(err or "未知错误"), 0)
    end
    local data = textutils.unserializeJSON(response.readAll())
    response.close()
    if not data or data.status ~= "success" then
        error("转码失败: " .. tostring(data and data.error or "未知错误"), 0)
    end
    return data.download_url
end

-- 读取资源头部探测结果，供后续判断格式和估算总长度使用。
local probeCache = {}
local function probeSource(url)
    if probeCache[url] then
        return probeCache[url]
    end

    local h = openProbeStream(url, 64)
    local head = h.read(64) or ""
    local headers = h.getResponseHeaders and h.getResponseHeaders() or {}
    h.close()

    local ct = (headers["Content-Type"] or headers["content-type"] or ""):lower()
    local lowerUrl = (url or ""):lower()
    local format = "audio"
    if ct:find("dfpwm", 1, true) or lowerUrl:match("%.dfpwm$") then
        format = "dfpwm"
    elseif head:sub(1, 3) == "ID3"
        or head:sub(1, 2) == string.char(0xFF, 0xFB)
        or head:sub(1, 2) == string.char(0xFF, 0xF3)
        or head:sub(1, 4) == "fLaC"
        or head:sub(1, 4) == "OggS"
        or (head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WAVE") then
        format = "audio"
    end

    local result = {
        format = format,
        headers = headers,
        size = getContentLength(headers),
        head = head,
    }

    probeCache[url] = result
    return result
end

-- 根据原始地址判断格式；这里只做头部探测，不下载整文件。
local function classifySource(url)
    local probe = probeSource(url)
    local format = probe.format

    -- 如果 CC Audio Expand 可用且源文件是 OGG，标记为可直接解码的 ogg
    if hasAudioExpand and format == "audio" then
        local head = probe.head or ""
        if head:sub(1, 4) == "OggS" then
            return "ogg"
        end
    end

    return format
end

-- 生成最终可播放的 URL。
-- 1. 原始资源是 DFPWM 时，直接返回原始 URL。
-- 2. 原始资源是 OGG 且 CC Audio Expand 可用时，直接返回原始 URL。
-- 3. 其他资源：CC Audio Expand 可用时转码为 OGG，否则转码为 DFPWM。
local function preparePlaybackUrl(url, args, server)
    local source = probeSource(url)
    if source.format == "dfpwm" then
        return url, source.size or 0, "dfpwm"
    end

    -- 如果是 OGG 且 CC Audio Expand 可用，直接使用原始 URL
    local head = source.head or ""
    if head:sub(1, 4) == "OggS" and hasAudioExpand then
        return url, source.size or 0, "ogg"
    end

    -- 其他格式：CC Audio Expand 可用时转码为 OGG，否则转码为 DFPWM
    local outputFormat = hasAudioExpand and "ogg" or "dfpwm"
    local transcodedUrl = transcodeUrl(url, args, server, outputFormat)
    local transcodedProbe = probeSource(transcodedUrl)
    return transcodedUrl, transcodedProbe.size or 0, outputFormat
end

-- 原始命令行参数列表。
local argv = { ... }
-- 解析后的播放配置，后续流程统一从这里读取参数。
local opts = parseArgs(argv)

if opts.speaker then
    -- -speaker 提供的配置优先级最高，会覆盖自动检测结果。
    loadSpeakers(opts.speaker)
elseif opts.mainspeaker or opts.leftspeaker or opts.rightspeaker then
    -- 单独指定声道时，使用手动配置替代自动检测结果。
    speakers = { main = {}, left = {}, right = {} }
    if opts.mainspeaker then addSpeaker("main", opts.mainspeaker) end
    if opts.leftspeaker then addSpeaker("left", opts.leftspeaker) end
    if opts.rightspeaker then addSpeaker("right", opts.rightspeaker) end
else
    loadSpeakers(nil)
end

-- 当前播放实例对应的扬声器名称列表，写入状态事件时使用。
local speakerInfo = { main = {}, left = {}, right = {} }
for i = 1, #speakers.main do speakerInfo.main[#speakerInfo.main + 1] = speakers.main[i].name end
for i = 1, #speakers.left do speakerInfo.left[#speakerInfo.left + 1] = speakers.left[i].name end
for i = 1, #speakers.right do speakerInfo.right[#speakerInfo.right + 1] = speakers.right[i].name end

if #speakers.main == 0 and #speakers.left == 0 and #speakers.right == 0 then
    error("未检测到扬声器", 0)
end

if not http or not opts.url:match("^https?://") then
    error("仅支持 HTTP/HTTPS 音源", 0)
end

if opts.debug then
    Playprint = true
end

currentId = opts.id
currentUrl = opts.url
currentMode = opts.noui and "noui" or "ui"
setVolume = opts.volume
Playopen = true
Playstop = opts.pause
setPlay = 0
getPlay = 0
getPlaymax = 0

-- 发送带当前播放 ID 的 speakerlib 事件，供外部程序监听。
local function pushEvent(name, ...)
    os.queueEvent(name, currentId, ...)
end

-- 组装当前状态并以 JSON 事件发出，供外部同步进度与控制信息。
local function stateEvent(extra)
    local data = {
        id = currentId,
        url = currentUrl,
        total = getPlaymax,
        progress = getPlay,
        volume = setVolume,
        mode = currentMode,
        paused = Playstop,
        open = Playopen,
        speakers = speakerInfo,
    }
    if extra then
        for k, v in pairs(extra) do
            data[k] = v
        end
    end
    os.queueEvent("speakerlib_state", currentId, textutils.serializeJSON(data))
end

-- 将秒数格式化为 MM:SS 或 HH:MM:SS。
local function formatClock(seconds, forceHours)
    local total = math.max(0, math.floor(tonumber(seconds) or 0))
    local h = math.floor(total / 3600)
    local m = math.floor((total % 3600) / 60)
    local s = total % 60
    if forceHours or total >= 3600 then
        return string.format("%02d:%02d:%02d", h, m, s)
    end
    return string.format("%02d:%02d", m + h * 60, s)
end

-- 根据显示宽度截断文本，过长时补省略号。
local function clipText(text, width)
    text = tostring(text or ""):gsub("[%z\1-\31\127]", " ")
    if width <= 0 then return "" end
    local used, last, short = 0, 0, 0
    for glyph, nextOffset in text:gmatch("([%z\1-\127\194-\244][\128-\191]*)()") do
        used = used + (glyph:byte() >= 224 and 2 or 1)
        if used > width then
            if width <= 3 then return text:sub(1, last) end
            return text:sub(1, short) .. "..."
        end
        last = nextOffset - 1
        if used <= width - 3 then short = last end
    end
    return text:sub(1, last)
end

local statusText = {
    ["Starting"] = "正在启动",
    ["Checking source"] = "检查音源",
    ["Downloading DFPWM"] = "下载 DFPWM",
    ["Downloading OGG"] = "下载 OGG",
    ["Transcoding main"] = "正在转码",
    ["Transcoding stereo"] = "转码立体声",
    ["Transcoding left"] = "转码左声道",
    ["Transcoding right"] = "转码右声道",
    ["Downloading main"] = "正在下载",
    ["Downloading stereo"] = "下载立体声",
    ["Downloading left"] = "下载左声道",
    ["Downloading right"] = "下载右声道",
    ["Decoding OGG"] = "解码 OGG",
    ["Decoding left OGG"] = "解码左声道",
    ["Decoding right OGG"] = "解码右声道",
    ["Ready"] = "已就绪",
    ["Playing"] = "播放中",
    ["Paused"] = "已暂停",
    ["Stopped"] = "已停止",
}

-- 将进度限制在合法范围内，避免跳转到负值或超出总时长。
local function clampProgress(value)
    if getPlaymax and getPlaymax > 0 then
        return math.max(0, math.min(getPlaymax, value))
    end
    return math.max(0, value)
end

-- 记录 UI 热区，便于点击和拖动时判断命中位置。
local uiHit = { exit = nil, bar = nil, play = nil }

-- 绘制播放界面，包括状态、进度条、时间和控制按钮。
local function drawUi()
    if opts.noui then
        return
    end

    local w, h = term.getSize()
    local barX = 2
    local barY = 3
    local barWidth = math.max(1, w - 2)
    local timeY = 5
    local urlY = h >= 8 and 7 or 6
    local playY = timeY
    local exitText, exitWidth = trackNavigation and "[返回]" or "[退出]", 6
    local exitX = math.max(1, w - exitWidth + 1)
    local button = Playstop and "[继续]" or "[暂停]"
    local buttonWidth = 6
    local buttonX = math.max(1, math.floor((w - buttonWidth) / 2) + 1)
    uiHit.exit = { x1 = exitX, y1 = 1, x2 = exitX + exitWidth - 1, y2 = 1 }
    uiHit.bar = { x1 = barX, y1 = barY, x2 = barX + barWidth - 1, y2 = barY }
    uiHit.play = { x1 = buttonX, y1 = playY, x2 = buttonX + buttonWidth - 1, y2 = playY }

    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()

    term.setCursorPos(2, 1)
    term.write(clipText(statusText[currentStatus] or currentStatus, math.max(0, exitX - 3)))
    term.setCursorPos(exitX, 1)
    term.setTextColor(colors.red)
    term.write(exitText)
    term.setTextColor(colors.white)

    local ratio = 0
    if getPlaymax > 0 then
        ratio = math.max(0, math.min(1, getPlay / getPlaymax))
    end
    local filled = math.floor(barWidth * ratio)
    term.setCursorPos(barX, barY)
    term.write(string.rep("=", filled) .. string.rep("-", barWidth - filled))

    local useHours = getPlaymax >= 3600
    local totalTime = formatClock(getPlaymax, useHours)
    local currentTime = formatClock(getPlay, useHours)
    term.setCursorPos(2, timeY)
    term.write(totalTime)
    term.setCursorPos(math.max(1, w - #currentTime + 1), timeY)
    term.write(currentTime)

    term.setCursorPos(buttonX, playY)
    term.write(button)

    term.setCursorPos(2, urlY)
    term.write(clipText(trackTitle or currentUrl, w - 4))
    uiHit.previous, uiHit.next = nil, nil
    if trackNavigation and h >= 9 and w >= 18 then
        if trackNavigation.previous then
            term.setCursorPos(2, 9)
            term.write("[上一曲]")
            uiHit.previous = { x1 = 2, x2 = 9 }
        end
        if trackNavigation.next then
            term.setCursorPos(w - 8, 9)
            term.write("[下一曲]")
            uiHit.next = { x1 = w - 8, x2 = w - 1 }
        end
    end
end

-- 播放、控制和界面刷新分别运行，互不阻塞。
-- 是否已经发送过 stop 事件，避免结束阶段重复发送。
local stopEventSent = false
-- 是否已经发送过 play_start 事件，保证开始事件只发一次。
local playStartSent = false

-- 负责下载、转码、解码和实际向扬声器写入音频。
local function playbackLoop()
    -- 等待扬声器缓冲区腾空，作为发送下一段音频的节奏控制。
    local function waitAudioEmpty()
        while Playopen do
            os.pullEvent("speaker_audio_empty")
            return
        end
    end

    -- 将一段 PCM 音频写入某个扬声器组，必要时等待并重试失败的设备。
    local function writeToGroup(group, buffer, usePlayAudioEx, format)
        if not buffer or #buffer == 0 or #group == 0 then
            return false
        end

        -- 如果使用 playAudioEx，使用新的 API
        if usePlayAudioEx and hasPlayAudioEx then
            local pending = {}
            for i = 1, #group do
                pending[#pending + 1] = group[i].speaker
            end

            while #pending > 0 and Playopen do
                local retry = {}
                local tasks = {}

                -- 并发调用所有扬声器的 playAudioEx
                for i = 1, #pending do
                    local speaker = pending[i]
                    tasks[#tasks + 1] = function()
                        local options = { format = format or "pcm_s8", sampleRate = 48000, volume = setVolume }
                        if not speaker.playAudioEx(buffer, options) then
                            retry[#retry + 1] = speaker
                        end
                    end
                end

                parallel.waitForAll(table.unpack(tasks))
                pending = retry

                if #pending > 0 and Playopen then
                    waitAudioEmpty()
                end
            end
            return true
        end

        -- 传统 DFPWM 播放方式
        -- 只重试尚未接收当前音频块的扬声器。
        local pending = {}
        for i = 1, #group do
            pending[#pending + 1] = group[i].speaker
        end

        while #pending > 0 and Playopen do
            local retry = {}
            local tasks = {}

            -- 并发调用所有扬声器的 playAudio
            for i = 1, #pending do
                local speaker = pending[i]
                tasks[#tasks + 1] = function()
                    if not speaker.playAudio(buffer, setVolume) then
                        retry[#retry + 1] = speaker
                    end
                end
            end

            parallel.waitForAll(table.unpack(tasks))
            pending = retry

            if #pending > 0 and Playopen then
                waitAudioEmpty()
            end
        end

        return true
    end

    pushEvent("speakerlib_downloading", opts.url)
    stateEvent()
    currentStatus = "Checking source"
    drawUi()

    -- 收到 URL 后先探测头部，再决定是直接下载 DFPWM 还是先转码。
    local sourceKind = fetchPcm and "pcm_s8" or classifySource(opts.url)
    local directDfPwm = sourceKind == "dfpwm" and not opts.lefturl and not opts.righturl
    local directOgg = sourceKind == "ogg" and hasAudioExpand and not opts.lefturl and not opts.righturl
    local usePlayAudioEx = hasPlayAudioEx and (directOgg or directDfPwm)

    local playDecoders = { main = require("cc.audio.dfpwm").make_decoder(), left = require("cc.audio.dfpwm").make_decoder(), right = require("cc.audio.dfpwm").make_decoder() }
    local playUrls = { main = nil, left = nil, right = nil }
    local playData = { main = nil, left = nil, right = nil }
    local playFormats = { main = "dfpwm", left = "dfpwm", right = "dfpwm" }
    local totalSize = 0

    if sourceKind == "pcm_s8" then
        currentStatus = "Transcoding main"
        drawUi()
        playData.main, totalSize = fetchPcm(opts.url)
        playFormats.main = sourceKind
        getPlaymax = totalSize / pcmRate
    elseif directDfPwm then
        playUrls.main = opts.url
        playFormats.main = "dfpwm"
        currentStatus = "Downloading DFPWM"
        drawUi()
        local directProbe = probeSource(opts.url)
        totalSize = directProbe.size or 0
        if totalSize > 0 then getPlaymax = totalSize / 6000 end
    elseif directOgg then
        playUrls.main = opts.url
        playFormats.main = "ogg"
        currentStatus = "Downloading OGG"
        drawUi()
        local directProbe = probeSource(opts.url)
        totalSize = directProbe.size or 0
        -- OGG 文件大小不能直接换算时长，先设为 0，下载后根据解码信息更新
        getPlaymax = 0
    else
        local mainInput = (#speakers.main > 0) and opts.url or nil
        local leftInput = opts.lefturl or ((#speakers.left > 0) and opts.url or nil)
        local rightInput = opts.righturl or ((#speakers.right > 0) and opts.url or nil)

        -- 检测是否是立体声播放（有左右声道扬声器）
        local isStereo = #speakers.left > 0 and #speakers.right > 0

        if mainInput then
            currentStatus = "Transcoding main"
            drawUi()
            playUrls.main, totalSize, playFormats.main = preparePlaybackUrl(mainInput, { "-vn", "-ar", "48000", "-ac", "1" }, opts.server)
            if not Playopen then return end
        end

        -- 如果是立体声且输入相同，只转码/下载一次，后面通过解码时的 outputChannel 分离
        if isStereo and leftInput == rightInput and leftInput == opts.url and not opts.lefturl and not opts.righturl then
            currentStatus = hasAudioExpand and "Transcoding stereo" or "Transcoding left"
            drawUi()
            local url, size, format = preparePlaybackUrl(leftInput, { "-vn", "-ar", "48000", "-ac", "2" }, opts.server)
            if not Playopen then return end
            playUrls.left = url
            playUrls.right = url
            playFormats.left = format
            playFormats.right = format
            totalSize = math.max(totalSize, size)
        else
            if leftInput then
                currentStatus = "Transcoding left"
                drawUi()
                local leftSize = 0
                playUrls.left, leftSize, playFormats.left = preparePlaybackUrl(leftInput, { "-vn", "-ar", "48000", "-filter_complex", "pan=mono|c0=FL" }, opts.server)
                if not Playopen then return end
                totalSize = math.max(totalSize, leftSize)
            end
            if rightInput then
                currentStatus = "Transcoding right"
                drawUi()
                local rightSize = 0
                playUrls.right, rightSize, playFormats.right = preparePlaybackUrl(rightInput, { "-vn", "-ar", "48000", "-filter_complex", "pan=mono|c0=FR" }, opts.server)
                if not Playopen then return end
                totalSize = math.max(totalSize, rightSize)
            end
        end

        -- 只有在转码为 DFPWM 时才能用文件大小估算时长
        -- OGG 格式需要等到解码后根据采样率计算
        if totalSize > 0 and not hasAudioExpand then
            -- 没有 CC Audio Expand 时，转码为 DFPWM
            getPlaymax = totalSize / 6000
        end
    end

    -- 标记左右声道是否使用同一个文件（需要后续用 outputChannel 分离）
    local stereoSameFile = playUrls.left and playUrls.left == playUrls.right

    if playUrls.main then
        currentStatus = "Downloading main"
        drawUi()
        local h = openStream(playUrls.main)
        playData.main = h.readAll() or ""
        h.close()
        if not Playopen then return end

        -- 如果是 OGG 格式，解码为 PCM
        if playFormats.main == "ogg" and audioOgg then
            currentStatus = "Decoding OGG"
            drawUi()
            local pcmData, info = audioOgg.decode(playData.main, { output = "pcm_s16le", outputChannel = "mono_mix" })
            if not Playopen then return end
            playData.main = pcmData
            playFormats.main = "pcm_s16le"
            -- 根据解码信息计算时长：字节数 / (采样率 * 每样本字节数)
            if info and info.sampleRate then
                local bytesPerSample = 2  -- pcm_s16le 是 2 字节/样本
                getPlaymax = #pcmData / (info.sampleRate * bytesPerSample)
            end
        end
    end

    -- 如果左右声道使用同一个文件，只下载一次
    local stereoData = nil
    if stereoSameFile and playUrls.left then
        currentStatus = "Downloading stereo"
        drawUi()
        local h = openStream(playUrls.left)
        stereoData = h.readAll() or ""
        h.close()
        if not Playopen then return end
    end

    if playUrls.left then
        if not stereoSameFile then
            currentStatus = "Downloading left"
            drawUi()
            local h = openStream(playUrls.left)
            playData.left = h.readAll() or ""
            h.close()
            if not Playopen then return end
        else
            playData.left = stereoData
        end

        if playFormats.left == "ogg" and audioOgg then
            currentStatus = "Decoding left OGG"
            drawUi()
            -- 使用模组内置的通道提取
            local pcmData, info = audioOgg.decode(playData.left, { output = "pcm_s16le", outputChannel = stereoSameFile and "mono_left" or "mono_mix" })
            if not Playopen then return end
            playData.left = pcmData
            playFormats.left = "pcm_s16le"
            if info and info.sampleRate and getPlaymax == 0 then
                getPlaymax = #pcmData / (info.sampleRate * 2)
            end
        end
    end

    if playUrls.right then
        if not stereoSameFile then
            currentStatus = "Downloading right"
            drawUi()
            local h = openStream(playUrls.right)
            playData.right = h.readAll() or ""
            h.close()
            if not Playopen then return end
        else
            playData.right = stereoData
        end

        if playFormats.right == "ogg" and audioOgg then
            currentStatus = "Decoding right OGG"
            drawUi()
            -- 使用模组内置的通道提取
            local pcmData, info = audioOgg.decode(playData.right, { output = "pcm_s16le", outputChannel = stereoSameFile and "mono_right" or "mono_mix" })
            if not Playopen then return end
            playData.right = pcmData
            playFormats.right = "pcm_s16le"
            if info and info.sampleRate and getPlaymax == 0 then
                getPlaymax = #pcmData / (info.sampleRate * 2)
            end
        end
    end

    if sourceKind ~= "pcm_s8" then totalSize = math.max(playData.main and #playData.main or 0, playData.left and #playData.left or 0, playData.right and #playData.right or 0) end

    -- 如果还没有计算时长（DFPWM 格式或未解码的数据），使用传统方式估算
    if getPlaymax == 0 and totalSize > 0 then
        if playFormats.main == "dfpwm" or playFormats.left == "dfpwm" or playFormats.right == "dfpwm" then
            getPlaymax = totalSize / 6000
        elseif playFormats.main == "pcm_s16le" or playFormats.left == "pcm_s16le" or playFormats.right == "pcm_s16le" then
            -- PCM S16LE: 48000 采样率 * 2 字节/样本 = 96000 字节/秒
            getPlaymax = totalSize / pcmRate
        end
    end

    -- 最后一次检查是否应该继续（在开始播放前）
    if not Playopen then return end

    pushEvent("speakerlib_ready", directOgg and "ogg" or (directDfPwm and "dfpwm" or "audio"), getPlaymax)
    stateEvent({ format = directOgg and "ogg" or (directDfPwm and "dfpwm" or "audio"), ready = true })
    currentStatus = opts.pause and "Ready" or "Playing"
    drawUi()

    local bytesRead = 0
    -- 根据格式调整块大小
    -- DFPWM: 6000 字节/秒，每次发送 0.5 秒 = 3000 字节
    -- PCM S16LE: 96000 字节/秒，每次发送 0.5 秒 = 48000 字节
    -- 但 playAudioEx 缓冲区较小，需要使用更小的块
    local chunkSize = 3000  -- DFPWM 默认：约 0.5 秒
    local isPcmFormat = sourceKind == "pcm_s8" or playFormats.main == "pcm_s16le" or playFormats.left == "pcm_s16le" or playFormats.right == "pcm_s16le"

    if isPcmFormat then
        -- PCM 格式使用 16KB 块大小（约 0.17 秒）
        -- playAudioEx 推荐 16-32KB，这里使用较小值以保持流畅
        chunkSize = 16384
    end

    if setPlay > 0 then
        -- 跳转播放位置只调整内存中的读取偏移。
        if isPcmFormat then
            bytesRead = math.min(totalSize, math.max(0, math.floor(setPlay * pcmRate)))
            getPlay = bytesRead / pcmRate
        else
            bytesRead = math.min(totalSize, math.max(0, math.floor(setPlay * 6000)))
            getPlay = bytesRead / 6000
        end
        setPlay = 0
    end

    while Playopen do
        if setPlay > 0 then
            if isPcmFormat then
                -- PCM S16LE: 每个样本 2 字节，对齐到 2 字节边界
                -- 为了避免立体声错位，对齐到帧边界（2字节 × 通道数，但这里是单声道所以就是2字节）
                local targetBytes = math.floor(setPlay * pcmRate)
                bytesRead = math.min(totalSize, math.max(0, targetBytes - (targetBytes % pcmSampleBytes)))
                getPlay = bytesRead / pcmRate
            else
                -- DFPWM 格式不支持随机跳转，因为解码器有状态
                -- 但如果必须跳转，至少对齐到合理的边界（比如 chunkSize）
                local targetBytes = math.floor(setPlay * 6000)
                bytesRead = math.min(totalSize, math.max(0, targetBytes - (targetBytes % chunkSize)))
                getPlay = bytesRead / 6000
            end
            setPlay = 0
            stateEvent({ action = "seek" })
        end

        while Playstop and Playopen do
            os.sleep(0.1)
        end
        if not Playopen then
            break
        end

        if not playStartSent then
            playStartSent = true
            currentStatus = "Playing"
            pushEvent("speakerlib_play_start", opts.url, textutils.serializeJSON({
                url = opts.url,
                volume = setVolume,
                mode = currentMode,
                speakers = speakerInfo,
            }))
            stateEvent({ playing = true })
        end

        -- 读取一个音频块并提交到已配置的各个声道。
        local startAt = bytesRead + 1
        local endAt = math.min(totalSize, bytesRead + chunkSize)
        local mainChunk = playData.main and playData.main:sub(startAt, endAt) or nil
        local leftChunk = playData.left and playData.left:sub(startAt, endAt) or nil
        local rightChunk = playData.right and playData.right:sub(startAt, endAt) or nil

        if endAt <= bytesRead or (not mainChunk or #mainChunk == 0) and (not leftChunk or #leftChunk == 0) and (not rightChunk or #rightChunk == 0) then
            break
        end

        local mainBuffer, leftBuffer, rightBuffer

        -- 根据格式选择解码方式
        if sourceKind == "pcm_s8" then
            mainBuffer = signedSamples(mainChunk, endAt - bytesRead)
        elseif playFormats.main == "pcm_s16le" then
            -- PCM 格式直接使用，无需 DFPWM 解码
            mainBuffer = mainChunk
        elseif mainChunk and #mainChunk > 0 then
            mainBuffer = playDecoders.main(mainChunk)
        end

        if playFormats.left == "pcm_s16le" then
            leftBuffer = leftChunk
        elseif leftChunk and #leftChunk > 0 then
            leftBuffer = playDecoders.left(leftChunk)
        end

        if playFormats.right == "pcm_s16le" then
            rightBuffer = rightChunk
        elseif rightChunk and #rightChunk > 0 then
            rightBuffer = playDecoders.right(rightChunk)
        end

        if directDfPwm or directOgg then
            -- 直接 DFPWM/OGG 音频会广播到所有已配置的扬声器组。
            local isPcm = playFormats.main == "pcm_s16le"
            writeToGroup(speakers.main, mainBuffer or leftBuffer or rightBuffer, isPcm, playFormats.main)
            writeToGroup(speakers.left, mainBuffer or leftBuffer or rightBuffer, isPcm, playFormats.main)
            writeToGroup(speakers.right, mainBuffer or leftBuffer or rightBuffer, isPcm, playFormats.main)
        else
            writeToGroup(speakers.main, mainBuffer, playFormats.main == "pcm_s16le", playFormats.main)
            writeToGroup(speakers.left, leftBuffer, playFormats.left == "pcm_s16le", playFormats.left)
            writeToGroup(speakers.right, rightBuffer, playFormats.right == "pcm_s16le", playFormats.right)
        end

        local stepSize = sourceKind == "pcm_s8" and endAt - bytesRead or math.max(mainChunk and #mainChunk or 0, leftChunk and #leftChunk or 0, rightChunk and #rightChunk or 0)
        bytesRead = bytesRead + stepSize

        -- 根据格式计算进度
        if isPcmFormat then
            getPlay = bytesRead / pcmRate
        else
            getPlay = bytesRead / 6000
        end
        stateEvent()

        -- 当前音频块播放完毕后，再发送下一个音频块。
        waitAudioEmpty()
    end
end

-- 负责接收外部控制事件，以及可选的键盘和鼠标交互。
local requestedAction = "back"
local function controlLoop()
    -- 处理外部控制事件以及本地界面输入。
    -- 当前按住的快进/快退键，用于实现持续跳转。
    local heldKey = nil
    -- 连续跳转使用的定时器 ID。
    local repeatTimer = nil

    while Playopen do
        local ev = { os.pullEventRaw() }
        local name = ev[1]
        local eventId = ev[2]

        if name == "speakerlib_stop" and eventId == currentId then
            Playopen = false
            stopEventSent = true
            currentStatus = "Stopped"
            pushEvent("speakerlib_play_stop")
            stateEvent({ stopped = true })
        elseif name == "speakerlib_pause" and eventId == currentId then
            Playstop = true
            currentStatus = "Paused"
            pushEvent("speakerlib_play_pause")
            stateEvent()
        elseif name == "speakerlib_resume" and eventId == currentId then
            Playstop = false
            currentStatus = "Playing"
            pushEvent("speakerlib_play_resume")
            stateEvent()
        elseif name == "speakerlib_seek" and eventId == currentId then
            local pos = tonumber(ev[3])
            if pos then
                setPlay = pos
                stateEvent({ action = "seek" })
            end
        elseif name == "speakerlib_volume" and eventId == currentId then
            local vol = tonumber(ev[3])
            if vol then
                setVolume = math.max(0, math.min(3, vol))
                stateEvent({ volume = setVolume })
            end
        elseif not opts.noui then
            if name == "mouse_click" then
                local x, y = ev[3], ev[4]
                if uiHit.exit and x >= uiHit.exit.x1 and x <= uiHit.exit.x2 and y == uiHit.exit.y1 then
                    Playopen = false
                elseif y == 9 and uiHit.previous and x >= uiHit.previous.x1 and x <= uiHit.previous.x2 then
                    requestedAction, Playopen = "previous", false
                elseif y == 9 and uiHit.next and x >= uiHit.next.x1 and x <= uiHit.next.x2 then
                    requestedAction, Playopen = "next", false
                elseif uiHit.play and x >= uiHit.play.x1 and x <= uiHit.play.x2 and y == uiHit.play.y1 then
                    if Playstop then pushEvent("speakerlib_resume") else pushEvent("speakerlib_pause") end
                elseif uiHit.bar and y == uiHit.bar.y1 and x >= uiHit.bar.x1 and x <= uiHit.bar.x2 and getPlaymax > 0 then
                    local ratio = (x - uiHit.bar.x1) / math.max(1, uiHit.bar.x2 - uiHit.bar.x1)
                    pushEvent("speakerlib_seek", clampProgress(getPlaymax * ratio))
                end
            elseif name == "mouse_drag" then
                local x, y = ev[3], ev[4]
                if uiHit.bar and y == uiHit.bar.y1 and x >= uiHit.bar.x1 and x <= uiHit.bar.x2 and getPlaymax > 0 then
                    local ratio = (x - uiHit.bar.x1) / math.max(1, uiHit.bar.x2 - uiHit.bar.x1)
                    pushEvent("speakerlib_seek", clampProgress(getPlaymax * ratio))
                end
            elseif name == "key" then
                if trackNavigation and ev[2] == keys.left and trackNavigation.previous then
                    requestedAction, Playopen = "previous", false
                elseif trackNavigation and ev[2] == keys.right and trackNavigation.next then
                    requestedAction, Playopen = "next", false
                elseif ev[2] == keys.space then
                    if Playstop then
                        pushEvent("speakerlib_resume")
                    else
                        pushEvent("speakerlib_pause")
                    end
                elseif ev[2] == keys.a or ev[2] == keys.d then
                    heldKey = ev[2]
                    local step = heldKey == keys.a and -1 or 1
                    pushEvent("speakerlib_seek", math.max(0, getPlay + step))
                    repeatTimer = os.startTimer(1)
                elseif ev[2] == keys.escape then
                    Playopen = false
                end
            elseif name == "key_up" and ev[2] == heldKey then
                heldKey = nil
                repeatTimer = nil
            elseif name == "timer" and repeatTimer and ev[2] == repeatTimer and heldKey then
                local step = heldKey == keys.a and -1 or 1
                pushEvent("speakerlib_seek", math.max(0, getPlay + step))
                repeatTimer = os.startTimer(1)
            end
        end
    end
end

-- UI 模式下周期刷新界面，保持进度和状态可见。
local function uiLoop()
    if opts.noui then
        return
    end

    drawUi()
    while Playopen do
        os.sleep(0.5)
        if not Playopen then
            break
        end
        drawUi()
    end
end

if opts.noui then
    parallel.waitForAny(playbackLoop, controlLoop)
else
    parallel.waitForAny(playbackLoop, controlLoop, uiLoop)
end

if Playopen then
    pushEvent("speakerlib_play_end")
elseif not stopEventSent then
    pushEvent("speakerlib_play_stop")
end
stateEvent({ finished = true })
if not opts.noui then
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
end

-- 播放结束后重置共享状态，方便下次启动。
local completed = Playopen
if not completed then
    for _, group in pairs(speakers) do
        for _, device in ipairs(group) do pcall(device.speaker.stop) end
    end
end
Playopen = true
Playstop = false
getPlay = 0
setPlay = 0
if trackNavigation then return completed and "ended" or requestedAction end
return completed
