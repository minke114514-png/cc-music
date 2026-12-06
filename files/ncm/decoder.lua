-- SPDX-License-Identifier: GPL-2.0-only
local player = require("ncm.player")
local decoder = { label = "自定义服务", defaultChannel = "public" }
local CONFIG = "/ncm/decode-url.cfg"

local function validUrl(url)
  local authority = url:match("^https?://([^/%s?#]+)")
  return authority and not authority:find("@", 1, true) and not url:find("[%s#]")
end

local function endpoint()
  local file = fs.open(CONFIG, "r")
  if not file then return nil end
  local url = file.readLine()
  file.close()
  if url and validUrl(url) then return url end
end

function decoder.configured()
  return endpoint() ~= nil
end

function decoder.configure(prompt)
  print("输入 PCM 转码接口网址")
  if decoder.configured() then print("留空沿用当前网址") end
  local url = prompt("URL: ")
  if url == "" then return decoder.configured() end
  if not validUrl(url) then return false, "请输入有效的 HTTP/HTTPS 网址" end
  local file = fs.open(CONFIG, "w")
  if not file then return false, "无法保存解码网址" end
  file.writeLine(url)
  file.close()
  return true
end

function decoder.prepare()
  local url = assert(endpoint(), "请在解码菜单配置服务网址。")
  return function(input)
    local pcm, length = player.pcmRequest(url, input)
    if not pcm then error("自定义转码失败 (" .. (length or "网络异常") .. ")。", 0) end
    return pcm, length
  end
end

return decoder
