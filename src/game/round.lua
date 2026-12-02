local utf8 = require("utf8")

local Round = {}
Round.__index = Round

local PHASE = {
  LOBBY = "lobby",
  COLLECTING = "collecting",
  GUESSING = "guessing",
  ENDED = "ended",
}

local MAXIMUM_PLAYER_COUNT = 32
local MAXIMUM_NAME_LENGTH = 24
local MAXIMUM_THEME_LENGTH = 40
local MAXIMUM_WORD_LENGTH = 40

Round.PHASE = PHASE

local function trim(text)
  return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

local function validate_name(name)
  if type(name) ~= "string" then
    return nil, "Enter a name."
  end

  name = trim(name)
  local character_count = utf8.len(name)
  if not character_count or character_count < 1 or character_count > MAXIMUM_NAME_LENGTH then
    return nil, string.format("Names must be 1-%d characters.", MAXIMUM_NAME_LENGTH)
  end
  if string.find(name, "%c") then
    return nil, "Names cannot contain control characters."
  end
  return name
end

local function validate_theme(theme)
  if theme == nil then
    return nil
  end
  if type(theme) ~= "string" then
    return nil, "The theme must be text."
  end

  theme = trim(theme)
  if theme == "" then
    return nil
  end
  local character_count = utf8.len(theme)
  if not character_count or character_count > MAXIMUM_THEME_LENGTH then
    return nil, string.format("Themes must be no more than %d characters.", MAXIMUM_THEME_LENGTH)
  end
  if string.find(theme, "%c") then
    return nil, "Themes cannot contain control characters."
  end
  return theme
end

function Round.new(host_name, host_id, create_id, theme)
  local validated_host_name, validation_error = validate_name(host_name)
  assert(validated_host_name, validation_error)
  local validated_theme, theme_error = validate_theme(theme)
  assert(not theme_error, theme_error)

  local host = {
    id = host_id,
    name = validated_host_name,
    word = nil,
    revealed = false,
  }
  return setmetatable({
    phase = PHASE.LOBBY,
    theme = validated_theme,
    players = { host },
    player_by_id = { [host_id] = host },
    create_id = create_id,
  }, Round)
end

function Round:get_player(player_id)
  return self.player_by_id[player_id]
end

function Round:join(name)
  if self.phase ~= PHASE.LOBBY then
    return nil, "This game is no longer accepting players."
  end
  if #self.players >= MAXIMUM_PLAYER_COUNT then
    return nil, "This game is full."
  end

  local validated_name, validation_error = validate_name(name)
  if not validated_name then
    return nil, validation_error
  end

  local player_id
  repeat
    player_id = self.create_id()
  until player_id ~= nil and not self.player_by_id[player_id]
  local player = {
    id = player_id,
    name = validated_name,
    word = nil,
    revealed = false,
  }
  self.player_by_id[player_id] = player
  self.players[#self.players + 1] = player
  return player_id
end

function Round:begin_collecting()
  if self.phase ~= PHASE.LOBBY then
    return false, "The game has already started."
  end
  self.phase = PHASE.COLLECTING
  return true
end

function Round:all_words_submitted()
  for _, player in ipairs(self.players) do
    if not player.word then
      return false
    end
  end
  return true
end

function Round:submit_word(player_id, word)
  local player = self:get_player(player_id)
  if not player then
    return false, "Player not found."
  end
  if self.phase ~= PHASE.COLLECTING then
    return false, "The game is not collecting words."
  end
  if player.word then
    return false, "You have already submitted a word."
  end
  if type(word) ~= "string" then
    return false, "Enter a word using letters, numbers, and spaces."
  end

  word = trim(word)
  if #word < 1 or #word > MAXIMUM_WORD_LENGTH or not string.match(word, "^[A-Za-z0-9 ]+$") then
    return false,
      string.format("Words must be 1-%d letters, numbers, or spaces.", MAXIMUM_WORD_LENGTH)
  end

  player.word = string.upper(word)
  return true
end

function Round:all_words_revealed()
  for _, player in ipairs(self.players) do
    if not player.revealed then
      return false
    end
  end
  return true
end

function Round:start_guessing()
  if self.phase ~= PHASE.COLLECTING or not self:all_words_submitted() then
    return false, "Everyone must submit a word before guessing can begin."
  end
  self.phase = PHASE.GUESSING
  return true
end

function Round:reveal_word(player_id)
  local player = self:get_player(player_id)
  if not player then
    return false, "Player not found."
  end
  if self.phase ~= PHASE.GUESSING then
    return false, "The game is not in the guessing phase."
  end
  if player.revealed then
    return false, "Your word has already been revealed."
  end

  player.revealed = true
  if self:all_words_revealed() then
    self.phase = PHASE.ENDED
  end
  return true
end

function Round:force_end()
  if self.phase ~= PHASE.GUESSING then
    return false, "The game is not in the guessing phase."
  end
  for _, player in ipairs(self.players) do
    player.revealed = true
  end
  self.phase = PHASE.ENDED
  return true
end

function Round:get_snapshot(player_id)
  local player = self:get_player(player_id)
  local snapshot = {
    phase = self.phase,
    theme = self.theme,
    players = {},
    own_word = player and player.word or nil,
    own_submitted = player ~= nil and player.word ~= nil,
    own_revealed = player ~= nil and player.revealed,
    all_words_submitted = self:all_words_submitted(),
    words = {},
  }

  for _, member in ipairs(self.players) do
    snapshot.players[#snapshot.players + 1] = {
      name = member.name,
      submitted = member.word ~= nil,
      revealed = member.revealed,
    }
    if self.phase == PHASE.GUESSING or self.phase == PHASE.ENDED then
      snapshot.words[#snapshot.words + 1] = {
        word = member.word,
        name = member.revealed and member.name or nil,
        revealed = member.revealed,
        is_own = member.id == player_id,
        sort_key = member.id,
      }
    end
  end

  table.sort(snapshot.words, function(first, second)
    if first.word == second.word then
      return first.sort_key < second.sort_key
    end
    return first.word < second.word
  end)
  for _, word in ipairs(snapshot.words) do
    word.sort_key = nil
  end
  return snapshot
end

return Round
