local Scene = require("core.scene")
local Button = require("ui.widgets.button")
local fonts = require("ui.fonts")
local theme = require("ui.theme")
local identity = require("net.identity")
local Round = require("game.round")
local Server = require("web.server")
local Textbox = require("ui.widgets.textbox")
local utf8 = require("utf8")

local TITLE_Y = 72
local LIST_TOP_OFFSET = 212
local ROW_HEIGHT = 26
local WORD_ROW_HEIGHT = 48
local BUTTON_HEIGHT = 56
local BUTTON_GAP = 12
local TEXTBOX_HEIGHT = 52
local MAXIMUM_HIGHLIGHT_SECONDS = 3.5

local PlayScene = Scene.extend()

local function trim(text)
  return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

local function create_player_id(random_source)
  local parts = {}
  for index = 1, 8 do
    parts[index] = string.format("%04x", math.floor(random_source() * 65536))
  end
  return table.concat(parts)
end

function PlayScene:enter(context)
  self.context = context
  self.round = nil
  self.server = nil
  self.host_player_id = nil
  self.message = ""
  self.highlight_seconds = 0
  self.roster_scroll = 0
  self.roster_drag_y = nil
  self.force_confirmation = 0
  self.reveal_confirmation = false
  self.control_signature = nil
  self.displayed_phase = nil
  self.buttons = {}

  local virtual_width, virtual_height = context.screen.get_size()
  local safe_left, safe_top, safe_right, safe_bottom = context.screen.safe_area()
  self.virtual_width = virtual_width
  self.virtual_height = virtual_height
  self.safe_top = safe_top
  self.safe_bottom = safe_bottom
  self.content_left = safe_left + theme.spacing.medium
  self.content_width = safe_right - safe_left - theme.spacing.medium * 2
  self.footer_button_y = safe_bottom - theme.spacing.medium - BUTTON_HEIGHT
  self.player_name_box = Textbox.new({
    x = virtual_width / 2,
    y = 310,
    width = math.min(self.content_width, 340),
    height = TEXTBOX_HEIGHT,
    alignment = "CENTRE",
  }, {
    placeholder_text = "Your name",
    maximum_character_count = 24,
  })

  self:refresh_controls()
end

function PlayScene:leave()
  if self.player_name_box then
    self.player_name_box:blur()
  end
  if self.word_box then
    self.word_box:blur()
  end
  if self.server then
    self.server:close()
    self.server = nil
  end
end

function PlayScene:create_game()
  local host_name = trim(self.player_name_box:get_text())
  local host_name_length = utf8.len(host_name)
  if not host_name_length or host_name_length == 0 then
    self.message = "Enter your name before creating the game."
    return
  end

  local html, read_error = love.filesystem.read("web/index.html")
  if not html then
    self.message = "Could not load the player web page: " .. tostring(read_error)
    return
  end

  local random_source = identity.create_random_source()
  local create_id = function()
    return create_player_id(random_source)
  end
  self.host_player_id = create_id()
  self.round = Round.new(host_name, self.host_player_id, create_id)
  self.server = Server.new(self.round, html)
  local did_start, start_error = self.server:start()
  if not did_start then
    self.server:close()
    self.server = nil
    self.round = nil
    self.host_player_id = nil
    self.message = start_error
    return
  end

  self.player_name_box:blur()
  self.message = ""
  self:refresh_controls()
end

function PlayScene:submit_host_word()
  if not self.round or not self.word_box then
    return
  end
  local did_submit, submit_error =
    self.round:submit_word(self.host_player_id, self.word_box:get_text())
  if not did_submit then
    self.message = submit_error
    return
  end
  self.message = ""
  self.word_box:set_text("")
  self.word_box:blur()
  self:refresh_controls()
end

function PlayScene:activate_button(label)
  local succeeded, action_error
  if label == "Create game" then
    self:create_game()
  elseif label == "Begin game" then
    succeeded, action_error = self.round:begin_collecting()
  elseif label == "Start guessing" then
    succeeded, action_error = self.round:start_guessing()
  elseif label == "Forgot word?" then
    self.highlight_seconds = MAXIMUM_HIGHLIGHT_SECONDS
  elseif label == "Reveal my word" then
    if self.reveal_confirmation then
      succeeded, action_error = self.round:reveal_word(self.host_player_id)
      self.reveal_confirmation = false
    else
      self.reveal_confirmation = true
      self.message = "Are you sure you want to reveal your word to everyone?"
    end
  elseif label == "Cancel reveal" then
    self.reveal_confirmation = false
    self.message = ""
  elseif label == "Force End" then
    self.force_confirmation = 1
    self.message = "Are you sure you want to end the game?"
  elseif label == "Continue force end" then
    self.force_confirmation = 2
    self.message = "Are you really sure? This reveals everyone's word."
  elseif label == "Confirm force end" then
    succeeded, action_error = self.round:force_end()
    self.force_confirmation = 0
  elseif label == "Cancel force end" then
    self.force_confirmation = 0
    self.message = ""
  elseif label == "Play again?" then
    succeeded, action_error = self.round:play_again()
  end

  if succeeded == false then
    self.message = action_error
  elseif succeeded then
    self.message = ""
  end
  self:refresh_controls()
end

function PlayScene:add_button(label, x, y, width, callback)
  self.buttons[#self.buttons + 1] = Button.new(label, {
    x = x,
    y = y,
    width = width,
    height = BUTTON_HEIGHT,
  }, callback)
end

function PlayScene:refresh_controls()
  if not self.round then
    if self.control_signature ~= "create" then
      self.control_signature = "create"
      self.buttons = {}
      local button_width = math.min(self.content_width, 340)
      self:add_button(
        "Create game",
        (self.virtual_width - button_width) / 2,
        390,
        button_width,
        function()
          self:activate_button("Create game")
        end
      )
    end
    return
  end

  local snapshot = self.round:get_snapshot(self.host_player_id)
  local phase = snapshot.phase
  if self.displayed_phase ~= phase then
    self.displayed_phase = phase
    self.roster_scroll = 0
  end
  if
    phase ~= Round.PHASE.GUESSING and (self.force_confirmation > 0 or self.reveal_confirmation)
  then
    self.force_confirmation = 0
    self.reveal_confirmation = false
    self.message = ""
  end
  local signature = table.concat({
    phase,
    tostring(snapshot.own_submitted),
    tostring(snapshot.all_words_submitted),
    tostring(snapshot.own_revealed),
    tostring(self.force_confirmation),
    tostring(self.reveal_confirmation),
    tostring(#snapshot.players),
  }, ":")
  if signature == self.control_signature then
    return
  end
  self.control_signature = signature
  self.buttons = {}
  self.word_box = nil

  local button_y = self.footer_button_y
  local gap = BUTTON_GAP
  local half_width = (self.content_width - gap) / 2
  local left = self.content_left
  local right = left + half_width + gap
  local function add(label, x, y, width)
    self:add_button(label, x, y, width, function()
      self:activate_button(label)
    end)
  end

  if phase == Round.PHASE.LOBBY then
    add("Begin game", left, button_y, self.content_width)
  elseif phase == Round.PHASE.COLLECTING then
    if snapshot.own_submitted then
      if snapshot.all_words_submitted then
        add("Start guessing", left, button_y, self.content_width)
      end
    else
      local input_y = button_y - TEXTBOX_HEIGHT - gap
      self.word_box = Textbox.new({
        x = left,
        y = input_y,
        width = half_width,
        height = TEXTBOX_HEIGHT,
      }, {
        placeholder_text = "Secret word",
        maximum_character_count = 40,
        on_changed = function(text)
          local filtered_text = string.gsub(text, "[^A-Za-z0-9 ]", "")
          if filtered_text ~= text then
            self.word_box:set_text(filtered_text)
          end
        end,
        on_submitted = function()
          self:submit_host_word()
        end,
      })
      add("Submit word", right, input_y, half_width)
    end
  elseif phase == Round.PHASE.GUESSING then
    if self.force_confirmation > 0 then
      if self.force_confirmation == 1 then
        add("Continue force end", left, button_y, half_width)
      else
        add("Confirm force end", left, button_y, half_width)
      end
      add("Cancel force end", right, button_y, half_width)
    elseif self.reveal_confirmation then
      add("Reveal my word", left, button_y - BUTTON_HEIGHT - gap, half_width)
      add("Cancel reveal", right, button_y - BUTTON_HEIGHT - gap, half_width)
      add("Force End", left, button_y, self.content_width)
    else
      if not snapshot.own_revealed then
        add("Forgot word?", left, button_y - BUTTON_HEIGHT - gap, half_width)
        add("Reveal my word", right, button_y - BUTTON_HEIGHT - gap, half_width)
      end
      add("Force End", left, button_y, self.content_width)
    end
  elseif phase == Round.PHASE.ENDED then
    add("Play again?", left, button_y, self.content_width)
  end
end

function PlayScene:get_list_bottom()
  local bottom = self.footer_button_y - theme.spacing.medium
  if self.round then
    local snapshot = self.round:get_snapshot(self.host_player_id)
    if snapshot.phase == Round.PHASE.COLLECTING and not snapshot.own_submitted then
      bottom = bottom - TEXTBOX_HEIGHT - BUTTON_GAP
    elseif snapshot.phase == Round.PHASE.GUESSING then
      bottom = bottom - BUTTON_HEIGHT - BUTTON_GAP
    end
  end
  return bottom
end

function PlayScene:update(delta_time_seconds)
  if self.player_name_box then
    self.player_name_box:update(delta_time_seconds)
  end
  if self.word_box then
    self.word_box:update(delta_time_seconds)
  end
  if self.server then
    self.server:update()
  end
  self.highlight_seconds = math.max(0, self.highlight_seconds - delta_time_seconds)
  self:refresh_controls()
end

function PlayScene:draw_landing()
  love.graphics.setColor(theme.colors.text)
  love.graphics.setFont(fonts.get("title"))
  love.graphics.printf("Create a game", 0, TITLE_Y + 90, self.virtual_width, "center")
  love.graphics.setColor(theme.colors.text_dim)
  love.graphics.setFont(fonts.get("body"))
  love.graphics.printf(
    "Enter your name to host a word-guessing game.",
    self.content_left,
    TITLE_Y + 148,
    self.content_width,
    "center"
  )
  self.player_name_box:draw()
  for _, button in ipairs(self.buttons) do
    button:draw()
  end
  self:draw_message(470)
end

function PlayScene:draw_message(y)
  if self.message == "" then
    return
  end
  love.graphics.setColor(theme.colors.danger)
  love.graphics.setFont(fonts.get("small"))
  love.graphics.printf(self.message, self.content_left, y, self.content_width, "center")
end

function PlayScene:draw_player_rows(snapshot, list_top, list_bottom)
  local row_count = #snapshot.players
  local visible_count = math.max(1, math.floor((list_bottom - list_top) / ROW_HEIGHT))
  local maximum_scroll = math.max(0, row_count - visible_count)
  self.roster_scroll = math.max(0, math.min(self.roster_scroll, maximum_scroll))
  local first_row = math.floor(self.roster_scroll) + 1
  local font = fonts.get("small")
  love.graphics.setFont(font)
  for index = first_row, math.min(row_count, first_row + visible_count - 1) do
    local player = snapshot.players[index]
    local y = list_top + (index - self.roster_scroll - 1) * ROW_HEIGHT
    local line = player.name
    if snapshot.phase == Round.PHASE.COLLECTING then
      line = line .. (player.submitted and " - Word submitted" or " - Waiting for word")
    end
    love.graphics.setColor(player.submitted and theme.colors.success or theme.colors.text)
    love.graphics.printf(line, self.content_left, y, self.content_width, "left")
  end
end

function PlayScene:draw_word_rows(snapshot, list_top, list_bottom)
  local row_count = #snapshot.words
  local visible_count = math.max(1, math.floor((list_bottom - list_top) / WORD_ROW_HEIGHT))
  local maximum_scroll = math.max(0, row_count - visible_count)
  self.roster_scroll = math.max(0, math.min(self.roster_scroll, maximum_scroll))
  local first_row = math.floor(self.roster_scroll) + 1
  for index = first_row, math.min(row_count, first_row + visible_count - 1) do
    local item = snapshot.words[index]
    local y = list_top + (index - self.roster_scroll - 1) * WORD_ROW_HEIGHT
    local word_font = fonts.get("body")
    if word_font:getWidth(item.word) > self.content_width then
      word_font = fonts.get("small")
    end
    love.graphics.setFont(word_font)
    local color = item.revealed and theme.colors.text_dim or theme.colors.text
    love.graphics.setColor(
      item.is_own and not item.revealed and self.highlight_seconds > 0 and theme.colors.success
        or color
    )
    love.graphics.print(item.word, self.content_left, y)
    if item.revealed then
      love.graphics.setColor(theme.colors.text_dim)
      love.graphics.setLineWidth(1)
      love.graphics.line(
        self.content_left,
        y + word_font:getHeight() / 2,
        self.content_left + word_font:getWidth(item.word),
        y + word_font:getHeight() / 2
      )
      love.graphics.setFont(fonts.get("small"))
      love.graphics.print(item.name, self.content_left, y + 25)
    end
  end
end

function PlayScene:draw_game()
  local snapshot = self.round:get_snapshot(self.host_player_id)
  self:refresh_controls()
  local list_top = self.safe_top + LIST_TOP_OFFSET
  local list_bottom = self:get_list_bottom()

  love.graphics.setColor(theme.colors.text)
  love.graphics.setFont(fonts.get("title"))
  love.graphics.print("Empires", self.content_left, self.safe_top + 8)

  love.graphics.setColor(theme.colors.primary)
  love.graphics.setFont(fonts.get("small"))
  love.graphics.printf(
    "Join at " .. self.server:get_address(),
    self.content_left,
    self.safe_top + 54,
    self.content_width,
    "left"
  )

  love.graphics.setColor(theme.colors.text_dim)
  love.graphics.setFont(fonts.get("small"))
  local phase_label = snapshot.phase:gsub("^%l", string.upper)
  love.graphics.printf(
    phase_label .. " - " .. #snapshot.players .. " players",
    self.content_left,
    self.safe_top + 82,
    self.content_width,
    "left"
  )
  self:draw_message(self.safe_top + 106)

  love.graphics.setColor(theme.colors.text)
  love.graphics.setFont(fonts.get("body"))
  local is_showing_words = snapshot.phase == Round.PHASE.GUESSING
    or snapshot.phase == Round.PHASE.ENDED
  local list_label = is_showing_words and "Words" or "Players"
  love.graphics.print(list_label, self.content_left, self.safe_top + 150)
  if snapshot.phase == Round.PHASE.GUESSING or snapshot.phase == Round.PHASE.ENDED then
    self:draw_word_rows(snapshot, list_top, list_bottom)
  else
    self:draw_player_rows(snapshot, list_top, list_bottom)
  end

  if
    snapshot.phase == Round.PHASE.COLLECTING
    and snapshot.own_submitted
    and not snapshot.all_words_submitted
  then
    love.graphics.setColor(theme.colors.text_dim)
    love.graphics.setFont(fonts.get("small"))
    love.graphics.printf(
      "Waiting for everyone to submit a word.",
      self.content_left,
      self.footer_button_y,
      self.content_width,
      "center"
    )
  end

  if self.word_box then
    self.word_box:draw()
  end
  for _, button in ipairs(self.buttons) do
    button:draw()
  end
end

function PlayScene:draw()
  if self.round then
    self:draw_game()
  else
    self:draw_landing()
  end
end

function PlayScene:pointerpressed(virtual_x, virtual_y)
  if self.round then
    if self.word_box then
      self.word_box:pointerpressed(virtual_x, virtual_y)
    end
    if virtual_y >= self.safe_top + LIST_TOP_OFFSET and virtual_y <= self:get_list_bottom() then
      self.roster_drag_y = virtual_y
    end
  else
    self.player_name_box:pointerpressed(virtual_x, virtual_y)
  end
  for _, button in ipairs(self.buttons) do
    button:pointerpressed(virtual_x, virtual_y)
  end
end

function PlayScene:pointermoved(_, virtual_y, _, virtual_delta_y)
  if self.roster_drag_y then
    local row_count = self.round and #self.round.players or 0
    local list_height = math.max(0, self:get_list_bottom() - (self.safe_top + LIST_TOP_OFFSET))
    local is_showing_words = self.displayed_phase == Round.PHASE.GUESSING
      or self.displayed_phase == Round.PHASE.ENDED
    local row_height = is_showing_words and WORD_ROW_HEIGHT or ROW_HEIGHT
    local maximum_scroll = math.max(0, row_count - math.floor(list_height / row_height))
    self.roster_scroll =
      math.max(0, math.min(maximum_scroll, self.roster_scroll - virtual_delta_y / row_height))
    self.roster_drag_y = virtual_y
  end
end

function PlayScene:pointerreleased(virtual_x, virtual_y)
  self.roster_drag_y = nil
  for _, button in ipairs(self.buttons) do
    button:pointerreleased(virtual_x, virtual_y)
  end
end

function PlayScene:keypressed(key)
  local textbox = self.word_box or self.player_name_box
  if textbox and textbox:is_focused() then
    return textbox:keypressed(key)
  end
  return false
end

function PlayScene:textinput(incoming_text)
  local textbox = self.word_box or self.player_name_box
  if textbox then
    textbox:textinput(incoming_text)
  end
end

function PlayScene:back()
  local textbox = self.word_box or self.player_name_box
  if textbox and textbox:is_focused() then
    textbox:blur()
    return true
  end
  self.context.scenes.switch("menu")
  return true
end

return PlayScene
