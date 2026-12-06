-- SPDX-License-Identifier: GPL-2.0-only
local player = {}
local SPEAKER = "/ncm/lib/speaker.lua"

function player.post(endpoint, body, headers)
  local response, _, denied = http.post({
    url = endpoint,
    body = body,
    headers = headers,
    binary = true,
    timeout = 60,
    redirect = false,
  })
  if denied then
    local status = denied.getResponseCode()
    denied.close()
    return nil, status
  end
  return response, response and response.getResponseCode()
end

function player.pcmRequest(endpoint, url, extraHeaders)
  local headers = { ["Content-Type"] = "application/json" }
  for name, value in pairs(extraHeaders or {}) do headers[name] = value end
  local response, status = player.post(endpoint, textutils.serialiseJSON({
    input_url = url,
    output_format = "pcm_s8",
  }), headers)
  if not response then return nil, status end
  if status ~= 200 then
    response.close()
    return nil, status
  end
  local length
  for key, value in pairs(response.getResponseHeaders()) do
    if key:lower() == "content-length" then length = tonumber(value); break end
  end
  local pcm = response.readAll()
  response.close()
  assert(length and length > 0 and pcm and pcm:byte(length) and not pcm:byte(length + 1), "PCM 响应长度有误")
  return pcm, length
end

function player.play(url, title, navigation, fetchPcm)
  local environment = setmetatable({
    shell = setmetatable({ getRunningProgram = function() return SPEAKER end }, { __index = shell }),
    ncmPlayback = { title = title, navigation = navigation, fetchPcm = fetchPcm },
  }, { __index = _ENV })
  local makePackage = dofile("rom/modules/main/cc/require.lua").make
  environment.require, environment.package = makePackage(environment, fs.getDir(SPEAKER))
  local run = assert(loadfile(SPEAKER, "t", environment))
  local ok, action = pcall(run, url, "-id", "ncm_cli")
  if not ok then
    local speaker = peripheral.find("speaker")
    if speaker then pcall(speaker.stop) end
    error(action, 0)
  end
  return action
end

return player
