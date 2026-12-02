local socket = require("socket")
local log = require("core.log").new("web")

local Server = {}
Server.__index = Server

local BASE_PORT = 8080
local PORT_COUNT = 16
local MAXIMUM_CLIENTS = 64
local MAXIMUM_REQUEST_BYTES = 16384
local MAXIMUM_BODY_BYTES = 4096
local CLIENT_TIMEOUT_SECONDS = 12
local ROUTE_PROBE_ADDRESS = "8.8.8.8"
local ROUTE_PROBE_PORT = 80

local function create_ipv4_tcp_socket()
  return (socket.tcp4 or socket.tcp)()
end

local function json_string(value)
  if value == nil then
    return "null"
  end
  local escaped = string.gsub(value, '[%z\1-\31\\"]', function(character)
    local escapes = {
      ['"'] = '\\"',
      ["\\"] = "\\\\",
      ["\b"] = "\\b",
      ["\f"] = "\\f",
      ["\n"] = "\\n",
      ["\r"] = "\\r",
      ["\t"] = "\\t",
    }
    return escapes[character] or string.format("\\u%04x", string.byte(character))
  end)
  return '"' .. escaped .. '"'
end

local function encode_snapshot(snapshot)
  local player_json = {}
  for _, player in ipairs(snapshot.players) do
    player_json[#player_json + 1] = string.format(
      '{"name":%s,"submitted":%s,"revealed":%s}',
      json_string(player.name),
      tostring(player.submitted),
      tostring(player.revealed)
    )
  end

  local word_json = {}
  for _, word in ipairs(snapshot.words) do
    word_json[#word_json + 1] = string.format(
      '{"word":%s,"name":%s,"revealed":%s,"is_own":%s}',
      json_string(word.word),
      json_string(word.name),
      tostring(word.revealed),
      tostring(word.is_own)
    )
  end

  return string.format(
    '{"phase":%s,"theme":%s,"players":[%s],"own_word":%s,"own_submitted":%s,"own_revealed":%s,'
      .. '"all_words_submitted":%s,"words":[%s]}',
    json_string(snapshot.phase),
    json_string(snapshot.theme),
    table.concat(player_json, ","),
    json_string(snapshot.own_word),
    tostring(snapshot.own_submitted),
    tostring(snapshot.own_revealed),
    tostring(snapshot.all_words_submitted),
    table.concat(word_json, ",")
  )
end

local function encode_error(message)
  return '{"error":' .. json_string(message) .. "}"
end

local function url_decode(text)
  text = string.gsub(text, "%+", " ")
  return (
    string.gsub(text, "%%(%x%x)", function(hex)
      return string.char(tonumber(hex, 16))
    end)
  )
end

local function parse_form(body)
  local fields = {}
  for pair in string.gmatch(body, "[^&]+") do
    local key, value = string.match(pair, "^([^=]*)=(.*)$")
    if key then
      fields[url_decode(key)] = url_decode(value)
    end
  end
  return fields
end

local function parse_target(target)
  local query_start = string.find(target, "?", 1, true)
  local path = query_start and string.sub(target, 1, query_start - 1) or target
  local query = query_start and string.sub(target, query_start + 1) or ""
  local fields = {}
  for pair in string.gmatch(query or "", "[^&]+") do
    local key, value = string.match(pair, "^([^=]*)=(.*)$")
    if key then
      fields[url_decode(key)] = url_decode(value)
    end
  end
  return path, fields
end

local function response(status, content_type, body)
  local status_text = status == 200 and "OK"
    or status == 400 and "Bad Request"
    or status == 401 and "Unauthorized"
    or status == 404 and "Not Found"
    or status == 405 and "Method Not Allowed"
    or "Internal Server Error"
  return string.format(
    "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\n"
      .. "Cache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n\r\n%s",
    status,
    status_text,
    content_type,
    #body,
    body
  )
end

local function json_response(status, body)
  return response(status, "application/json; charset=utf-8", body)
end

local function handle_request(round, html, font_data, request)
  local path, query = parse_target(request.target)
  if request.method == "GET" and path == "/" then
    return response(200, "text/html; charset=utf-8", html)
  end
  if request.method == "GET" and path == "/assets/MedievalSharp.ttf" then
    return response(200, "font/ttf", font_data)
  end
  if path:sub(1, 5) ~= "/api/" then
    return response(404, "text/plain; charset=utf-8", "Not found")
  end

  if request.method == "GET" and path == "/api/state" then
    if query.player and not round:get_player(query.player) then
      return json_response(
        401,
        encode_error("Your player session has expired. Enter your name to join again.")
      )
    end
    return json_response(200, encode_snapshot(round:get_snapshot(query.player)))
  end

  if request.method ~= "POST" then
    return json_response(405, encode_error("Method not allowed."))
  end

  local fields = parse_form(request.body)
  if path == "/api/join" then
    local player_id, join_error = round:join(fields.name)
    if not player_id then
      return json_response(400, encode_error(join_error))
    end
    return json_response(200, '{"player_id":' .. json_string(player_id) .. "}")
  end

  if path == "/api/submit" or path == "/api/reveal" then
    if not fields.player_id or not round:get_player(fields.player_id) then
      return json_response(
        401,
        encode_error("Your player session has expired. Enter your name to join again.")
      )
    end
    local succeeded, action_error
    if path == "/api/submit" then
      succeeded, action_error = round:submit_word(fields.player_id, fields.word)
    else
      succeeded, action_error = round:reveal_word(fields.player_id)
    end
    if not succeeded then
      return json_response(400, encode_error(action_error))
    end
    return json_response(200, '{"ok":true}')
  end

  return json_response(404, encode_error("Unknown action."))
end

local function parse_request(buffer)
  local header_end = string.find(buffer, "\r\n\r\n", 1, true)
  local separator_length = 4
  if not header_end then
    header_end = string.find(buffer, "\n\n", 1, true)
    separator_length = 2
  end
  if not header_end then
    if #buffer > MAXIMUM_REQUEST_BYTES then
      return nil, "request too large"
    end
    return nil
  end

  local header_text = string.sub(buffer, 1, header_end - 1)
  local method, target = string.match(header_text, "^([A-Z]+)%s+([^%s]+)%s+HTTP/1%.[01]")
  if not method then
    return nil, "malformed request line"
  end

  local content_length = 0
  for line in string.gmatch(header_text, "[^\r\n]+") do
    local header_name, header_value = string.match(line, "^([^:]+):%s*(.*)$")
    if header_name and string.lower(header_name) == "content-length" then
      content_length = tonumber(header_value)
      if not content_length or content_length < 0 or content_length > MAXIMUM_BODY_BYTES then
        return nil, "invalid request body size"
      end
    end
  end

  local body_start = header_end + separator_length
  local body_end = body_start + content_length - 1
  if #buffer < body_end then
    if #buffer > MAXIMUM_REQUEST_BYTES then
      return nil, "request too large"
    end
    return nil
  end

  return {
    method = method,
    target = target,
    body = content_length > 0 and string.sub(buffer, body_start, body_end) or "",
  }
end

local function detect_local_ip()
  local probe = (socket.udp4 or socket.udp)()
  local local_ip
  if probe:setpeername(ROUTE_PROBE_ADDRESS, ROUTE_PROBE_PORT) then
    local_ip = probe:getsockname()
  end
  probe:close()
  if local_ip == "0.0.0.0" then
    return nil
  end
  return local_ip
end

function Server.new(round, html, font_data)
  return setmetatable({
    round = round,
    html = html,
    font_data = font_data,
    listener = nil,
    port = nil,
    local_ip = nil,
    clients = {},
  }, Server)
end

function Server:start()
  self:close()
  for port = BASE_PORT, BASE_PORT + PORT_COUNT - 1 do
    local listener = create_ipv4_tcp_socket()
    listener:setoption("reuseaddr", true)
    listener:settimeout(0)
    local bound, bind_error = listener:bind("*", port)
    if bound then
      local listening, listen_error = listener:listen(MAXIMUM_CLIENTS)
      if listening then
        listener:settimeout(0)
        self.listener = listener
        self.port = port
        self.local_ip = detect_local_ip()
        log.info("web game listening on port %d, LAN address %s", port, tostring(self.local_ip))
        return true
      end
      bind_error = listen_error
    end
    listener:close()
    log.warn("could not listen on TCP port %d: %s", port, tostring(bind_error))
  end
  return false,
    string.format("Could not open a web port in %d-%d.", BASE_PORT, BASE_PORT + PORT_COUNT - 1)
end

function Server:close_client(index)
  local client = self.clients[index]
  client.socket:close()
  table.remove(self.clients, index)
end

function Server:close()
  if self.listener then
    self.listener:close()
    self.listener = nil
  end
  for index = #self.clients, 1, -1 do
    self:close_client(index)
  end
  self.port = nil
  self.local_ip = nil
end

function Server:get_address()
  if not self.port then
    return nil
  end
  return self.local_ip and string.format("http://%s:%d", self.local_ip, self.port)
    or string.format("http://<host-LAN-IP>:%d", self.port)
end

function Server:accept_clients()
  for _ = 1, 8 do
    local client_socket = self.listener:accept()
    if not client_socket then
      return
    end
    if #self.clients >= MAXIMUM_CLIENTS then
      client_socket:close()
    else
      client_socket:settimeout(0)
      self.clients[#self.clients + 1] = {
        socket = client_socket,
        buffer = "",
        output = nil,
        output_position = 1,
        last_activity = socket.gettime(),
      }
    end
  end
end

function Server:read_client(client)
  if client.output then
    return
  end
  local chunk, _, partial = client.socket:receive(8192)
  chunk = chunk or partial
  if chunk and #chunk > 0 then
    client.buffer = client.buffer .. chunk
    client.last_activity = socket.gettime()
  end
  if #client.buffer > MAXIMUM_REQUEST_BYTES then
    client.output = json_response(400, encode_error("Request too large."))
    return
  end

  local request, parse_error = parse_request(client.buffer)
  if parse_error then
    client.output = json_response(400, encode_error(parse_error))
  elseif request then
    local succeeded, result = pcall(handle_request, self.round, self.html, self.font_data, request)
    if succeeded then
      client.output = result
    else
      log.error("could not handle web request: %s", tostring(result))
      client.output = json_response(500, encode_error("The game could not process that request."))
    end
  end
end

function Server:write_client(client)
  if not client.output then
    return false
  end
  local sent, send_error, last_byte = client.socket:send(client.output, client.output_position)
  if sent then
    client.output_position = sent + 1
    client.last_activity = socket.gettime()
  elseif send_error == "timeout" and last_byte then
    client.output_position = last_byte + 1
  elseif send_error ~= "timeout" then
    return true
  end
  return client.output_position > #client.output
end

function Server:update()
  if not self.listener then
    return
  end
  self:accept_clients()
  local now = socket.gettime()
  for index = #self.clients, 1, -1 do
    local client = self.clients[index]
    if now - client.last_activity > CLIENT_TIMEOUT_SECONDS then
      self:close_client(index)
    else
      self:read_client(client)
      if self:write_client(client) then
        self:close_client(index)
      end
    end
  end
end

return Server
