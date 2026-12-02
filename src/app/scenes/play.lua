local Scene = require("core.scene")
local Button = require("ui.widgets.button")
local fonts = require("ui.fonts")
local player_colors = require("ui.player_colors")
local theme = require("ui.theme")
local identity = require("net.identity")
local Round = require("game.round")
local Server = require("web.server")
local Textbox = require("ui.widgets.textbox")
local utf8 = require("utf8")

local TITLE_Y = 72
local LIST_TOP_OFFSET = 198
local PLAYER_CARD_MINIMUM_WIDTH = 104
local PLAYER_CARD_HEIGHT = 52
local PLAYER_GRID_GAP = 8
local LIST_PANEL_PADDING = 10
local PLAYER_PANEL_HEIGHT = 142
local WORD_CARD_HEIGHT = 54
local WORD_GRID_GAP = 8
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

local function compute_player_grid_layout(player_count, available_width)
  local column_count = math.max(
    1,
    math.min(
      player_count,
      math.floor(
        (available_width + PLAYER_GRID_GAP) / (PLAYER_CARD_MINIMUM_WIDTH + PLAYER_GRID_GAP)
      )
    )
  )
  local cell_width = (available_width - (column_count - 1) * PLAYER_GRID_GAP) / column_count
  return column_count, cell_width, math.ceil(player_count / column_count)
end

local function compute_visible_row_count(panel_height, row_height, row_gap)
  return math.max(1, math.floor((panel_height + row_gap) / (row_height + row_gap)))
end

local function draw_panel(x, y, width, height)
  love.graphics.setColor(theme.colors.surface)
  love.graphics.rectangle("fill", x, y, width, height, theme.corner_radius, theme.corner_radius)
  love.graphics.setColor(theme.colors.outline)
  love.graphics.setLineWidth(1)
  love.graphics.rectangle("line", x, y, width, height, theme.corner_radius, theme.corner_radius)
end

function PlayScene:enter(context)
  self.context = context
  self.round = nil
  self.server = nil
  self.host_player_id = nil
  self.message = ""
  self.highlight_seconds = 0
  self.player_scroll = 0
  self.word_scroll = 0
  self.drag_target = nil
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
    y = 250,
    width = math.min(self.content_width, 340),
    height = TEXTBOX_HEIGHT,
    alignment = "CENTRE",
  }, {
    placeholder_text = "Your name",
    maximum_character_count = 24,
    initial_text = context.settings.get("player_name"),
  })
  self.theme_box = Textbox.new({
    x = virtual_width / 2,
    y = 340,
    width = math.min(self.content_width, 340),
    height = TEXTBOX_HEIGHT,
    alignment = "CENTRE",
  }, {
    placeholder_text = "Theme (optional)",
    maximum_character_count = 40,
  })

  self:refresh_controls()
end

function PlayScene:leave()
  if self.player_name_box then
    self.player_name_box:blur()
  end
  if self.theme_box then
    self.theme_box:blur()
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
  local font_data, font_error = love.filesystem.read("assets/fonts/MedievalSharp.ttf")
  if not font_data then
    self.message = "Could not load the Empires title font: " .. tostring(font_error)
    return
  end

  local random_source = identity.create_random_source()
  local create_id = function()
    return create_player_id(random_source)
  end
  self.host_player_id = create_id()
  self.round = Round.new(host_name, self.host_player_id, create_id, self.theme_box:get_text())
  self.server = Server.new(self.round, html, font_data)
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
  self.theme_box:blur()
  self.context.settings.set("player_name", host_name)
  self.message = self.context.settings.save() and ""
    or "The game started, but the host name could not be saved."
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
  elseif label == "Submit word" then
    self:submit_host_word()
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
  elseif label == "Return to main menu" then
    self.context.scenes.switch("menu")
    return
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
        420,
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
    self.player_scroll = 0
    self.word_scroll = 0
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
    add("Return to main menu", left, button_y, self.content_width)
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
  if self.theme_box then
    self.theme_box:update(delta_time_seconds)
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
  love.graphics.setFont(fonts.get("medieval"))
  love.graphics.printf("Empires", 0, TITLE_Y, self.virtual_width, "center")
  self.player_name_box:draw()
  local host_name = trim(self.player_name_box:get_text())
  if host_name ~= "" then
    love.graphics.setColor(player_colors.get(host_name))
    love.graphics.setFont(fonts.get("small"))
    love.graphics.printf(
      host_name,
      0,
      self.player_name_box.bounds.y + TEXTBOX_HEIGHT / 2 + 5,
      self.virtual_width,
      "center"
    )
  end
  self.theme_box:draw()
  for _, button in ipairs(self.buttons) do
    button:draw()
  end
  self:draw_message(510)
end

function PlayScene:draw_message(y)
  if self.message == "" then
    return
  end
  love.graphics.setColor(theme.colors.danger)
  love.graphics.setFont(fonts.get("small"))
  love.graphics.printf(self.message, self.content_left, y, self.content_width, "center")
end

function PlayScene:draw_player_grid(snapshot, panel_top, panel_bottom)
  draw_panel(self.content_left, panel_top, self.content_width, panel_bottom - panel_top)

  local inner_left = self.content_left + LIST_PANEL_PADDING
  local inner_top = panel_top + LIST_PANEL_PADDING
  local inner_width = self.content_width - LIST_PANEL_PADDING * 2
  local inner_height = panel_bottom - panel_top - LIST_PANEL_PADDING * 2
  local column_count, cell_width, row_count =
    compute_player_grid_layout(#snapshot.players, inner_width)
  local row_step = PLAYER_CARD_HEIGHT + PLAYER_GRID_GAP
  local visible_rows = compute_visible_row_count(inner_height, PLAYER_CARD_HEIGHT, PLAYER_GRID_GAP)
  local maximum_scroll = math.max(0, row_count - visible_rows)
  self.player_scroll = math.max(0, math.min(self.player_scroll, maximum_scroll))
  local first_row = math.floor(self.player_scroll) + 1

  for row = first_row, math.min(row_count, first_row + visible_rows - 1) do
    local first_player = (row - 1) * column_count + 1
    local players_in_row = math.min(column_count, #snapshot.players - first_player + 1)
    local row_width = players_in_row * cell_width + (players_in_row - 1) * PLAYER_GRID_GAP
    local row_left = inner_left + (inner_width - row_width) / 2
    local y = inner_top + (row - self.player_scroll - 1) * row_step

    for column = 1, players_in_row do
      local player = snapshot.players[first_player + column - 1]
      local x = row_left + (column - 1) * (cell_width + PLAYER_GRID_GAP)
      love.graphics.setColor(theme.colors.background)
      love.graphics.rectangle(
        "fill",
        x,
        y,
        cell_width,
        PLAYER_CARD_HEIGHT,
        theme.corner_radius / 2,
        theme.corner_radius / 2
      )
      love.graphics.setColor(theme.colors.outline)
      love.graphics.rectangle(
        "line",
        x,
        y,
        cell_width,
        PLAYER_CARD_HEIGHT,
        theme.corner_radius / 2,
        theme.corner_radius / 2
      )

      local name_font = fonts.get("small")
      local name_width = cell_width - 12
      local _, name_lines = name_font:getWrap(player.name, name_width)
      local has_status = snapshot.phase == Round.PHASE.COLLECTING or player.revealed
      local name_y = has_status and y + 3
        or y + (PLAYER_CARD_HEIGHT - #name_lines * name_font:getHeight()) / 2
      love.graphics.setFont(name_font)
      if player.revealed then
        love.graphics.setColor(theme.colors.text_dim)
      else
        love.graphics.setColor(player_colors.get(player.name))
      end
      love.graphics.printf(player.name, x + 6, name_y, name_width, "center")

      if player.revealed then
        love.graphics.setColor(theme.colors.text_dim)
        for line_index = 1, #name_lines do
          local line_y = name_y + (line_index - 0.5) * name_font:getHeight()
          love.graphics.line(x + 6, line_y, x + cell_width - 6, line_y)
        end
      end

      local status_text
      if snapshot.phase == Round.PHASE.COLLECTING then
        status_text = player.submitted and "Submitted" or "Waiting"
      elseif player.revealed then
        status_text = "Revealed"
      end
      if status_text then
        love.graphics.setFont(fonts.get("tiny"))
        local status_color = theme.colors.text_dim
        if snapshot.phase == Round.PHASE.COLLECTING and player.submitted then
          status_color = theme.colors.success
        end
        love.graphics.setColor(status_color)
        love.graphics.printf(
          status_text,
          x + 4,
          y + PLAYER_CARD_HEIGHT - fonts.get("tiny"):getHeight() - 3,
          cell_width - 8,
          "center"
        )
      end
    end
  end
end

function PlayScene:draw_word_grid(snapshot, panel_top, panel_bottom)
  draw_panel(self.content_left, panel_top, self.content_width, panel_bottom - panel_top)

  local inner_left = self.content_left + LIST_PANEL_PADDING
  local inner_top = panel_top + LIST_PANEL_PADDING
  local inner_width = self.content_width - LIST_PANEL_PADDING * 2
  local inner_height = panel_bottom - panel_top - LIST_PANEL_PADDING * 2
  local row_step = WORD_CARD_HEIGHT + WORD_GRID_GAP
  local visible_rows = compute_visible_row_count(inner_height, WORD_CARD_HEIGHT, WORD_GRID_GAP)
  local maximum_scroll = math.max(0, #snapshot.words - visible_rows)
  self.word_scroll = math.max(0, math.min(self.word_scroll, maximum_scroll))
  local first_row = math.floor(self.word_scroll) + 1

  for row = first_row, math.min(#snapshot.words, first_row + visible_rows - 1) do
    local item = snapshot.words[row]
    local x = inner_left
    local y = inner_top + (row - self.word_scroll - 1) * row_step
    love.graphics.setColor(theme.colors.background)
    love.graphics.rectangle(
      "fill",
      x,
      y,
      inner_width,
      WORD_CARD_HEIGHT,
      theme.corner_radius / 2,
      theme.corner_radius / 2
    )
    love.graphics.setColor(theme.colors.outline)
    love.graphics.rectangle(
      "line",
      x,
      y,
      inner_width,
      WORD_CARD_HEIGHT,
      theme.corner_radius / 2,
      theme.corner_radius / 2
    )

    local word_font = fonts.get("body")
    if word_font:getWidth(item.word) > inner_width - 16 then
      word_font = fonts.get("small")
    end
    if word_font:getWidth(item.word) > inner_width - 16 then
      word_font = fonts.get("tiny")
    end
    local is_highlighted = item.is_own and not item.revealed and self.highlight_seconds > 0
    love.graphics.setFont(word_font)
    love.graphics.setColor(
      is_highlighted and theme.colors.success
        or item.revealed and theme.colors.text_dim
        or theme.colors.text
    )
    local word_x = x + (inner_width - word_font:getWidth(item.word)) / 2
    local word_y = item.revealed and y + 2 or y + (WORD_CARD_HEIGHT - word_font:getHeight()) / 2
    love.graphics.print(item.word, word_x, word_y)

    if item.revealed then
      love.graphics.setColor(theme.colors.text_dim)
      love.graphics.line(
        word_x,
        word_y + word_font:getHeight() / 2,
        word_x + word_font:getWidth(item.word),
        word_y + word_font:getHeight() / 2
      )
      love.graphics.setFont(fonts.get("tiny"))
      love.graphics.setColor(player_colors.get(item.name))
      love.graphics.printf(item.name, x + 8, y + 31, inner_width - 16, "center")
    end
  end
end

function PlayScene:draw_game()
  local snapshot = self.round:get_snapshot(self.host_player_id)
  self.current_snapshot = snapshot
  self:refresh_controls()
  local list_bottom = self:get_list_bottom()
  local is_showing_words = snapshot.phase == Round.PHASE.GUESSING
    or snapshot.phase == Round.PHASE.ENDED

  love.graphics.setColor(theme.colors.text)
  love.graphics.setFont(fonts.get("medieval"))
  love.graphics.printf("Empires", 0, self.safe_top, self.virtual_width, "center")

  love.graphics.setColor(theme.colors.primary)
  love.graphics.setFont(fonts.get("small"))
  love.graphics.printf(
    "Join at " .. self.server:get_address(),
    0,
    self.safe_top + 66,
    self.virtual_width,
    "center"
  )

  local info_font = fonts.get("small")
  love.graphics.setColor(theme.colors.text_dim)
  love.graphics.setFont(info_font)
  local phase_label = snapshot.phase:gsub("^%l", string.upper)
  love.graphics.printf(
    phase_label .. " - " .. #snapshot.players .. " players",
    0,
    self.safe_top + 92,
    self.virtual_width,
    "center"
  )
  local theme_label = snapshot.theme and ("Theme: " .. snapshot.theme) or "Theme: none"
  local theme_y = self.safe_top + 116
  local _, theme_lines = info_font:getWrap(theme_label, self.content_width)
  love.graphics.printf(theme_label, self.content_left, theme_y, self.content_width, "center")
  local message_y =
    math.max(self.safe_top + 140, theme_y + #theme_lines * info_font:getHeight() + 6)
  self:draw_message(message_y)

  local players_heading_y = self.safe_top + 164
  if self.message ~= "" then
    local _, message_lines = info_font:getWrap(self.message, self.content_width)
    players_heading_y =
      math.max(players_heading_y, message_y + #message_lines * info_font:getHeight() + 8)
  end
  local body_font = fonts.get("body")
  local player_panel_top =
    math.max(self.safe_top + LIST_TOP_OFFSET, players_heading_y + body_font:getHeight() + 8)
  local player_panel_bottom = is_showing_words and player_panel_top + PLAYER_PANEL_HEIGHT
    or list_bottom

  love.graphics.setColor(theme.colors.text)
  love.graphics.setFont(body_font)
  love.graphics.printf("Players", 0, players_heading_y, self.virtual_width, "center")
  self.player_panel_top = player_panel_top
  self.player_panel_bottom = player_panel_bottom
  self:draw_player_grid(snapshot, player_panel_top, player_panel_bottom)

  if is_showing_words then
    local words_heading_y = player_panel_bottom + 10
    local words_panel_top = words_heading_y + fonts.get("body"):getHeight() + 6
    self.word_panel_top = words_panel_top
    self.word_panel_bottom = list_bottom
    love.graphics.setColor(theme.colors.text)
    love.graphics.setFont(fonts.get("body"))
    love.graphics.printf("Words", 0, words_heading_y, self.virtual_width, "center")
    self:draw_word_grid(snapshot, words_panel_top, list_bottom)
  else
    self.word_panel_top = nil
    self.word_panel_bottom = nil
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
  self.drag_target = nil
  if self.round then
    if self.word_box then
      self.word_box:pointerpressed(virtual_x, virtual_y)
    end
    local is_in_content = virtual_x >= self.content_left
      and virtual_x <= self.content_left + self.content_width
    if
      is_in_content
      and self.player_panel_top
      and virtual_y >= self.player_panel_top
      and virtual_y <= self.player_panel_bottom
    then
      self.drag_target = "players"
    elseif
      is_in_content
      and self.word_panel_top
      and virtual_y >= self.word_panel_top
      and virtual_y <= self.word_panel_bottom
    then
      self.drag_target = "words"
    end
  else
    self.player_name_box:pointerpressed(virtual_x, virtual_y)
    self.theme_box:pointerpressed(virtual_x, virtual_y)
  end
  for _, button in ipairs(self.buttons) do
    button:pointerpressed(virtual_x, virtual_y)
  end
end

function PlayScene:pointermoved(virtual_x, virtual_y, virtual_delta_x, virtual_delta_y)
  local snapshot = self.current_snapshot
  if self.drag_target == "players" and snapshot then
    local inner_height = self.player_panel_bottom - self.player_panel_top - LIST_PANEL_PADDING * 2
    local _, _, row_count =
      compute_player_grid_layout(#snapshot.players, self.content_width - LIST_PANEL_PADDING * 2)
    local visible_rows =
      compute_visible_row_count(inner_height, PLAYER_CARD_HEIGHT, PLAYER_GRID_GAP)
    local maximum_scroll = math.max(0, row_count - visible_rows)
    local row_step = PLAYER_CARD_HEIGHT + PLAYER_GRID_GAP
    self.player_scroll =
      math.max(0, math.min(maximum_scroll, self.player_scroll - virtual_delta_y / row_step))
  elseif self.drag_target == "words" and snapshot then
    local inner_height = self.word_panel_bottom - self.word_panel_top - LIST_PANEL_PADDING * 2
    local visible_rows = compute_visible_row_count(inner_height, WORD_CARD_HEIGHT, WORD_GRID_GAP)
    local maximum_scroll = math.max(0, #snapshot.words - visible_rows)
    local row_step = WORD_CARD_HEIGHT + WORD_GRID_GAP
    self.word_scroll =
      math.max(0, math.min(maximum_scroll, self.word_scroll - virtual_delta_y / row_step))
  end
end

function PlayScene:pointerreleased(virtual_x, virtual_y)
  self.drag_target = nil
  for _, button in ipairs(self.buttons) do
    button:pointerreleased(virtual_x, virtual_y)
  end
end

function PlayScene:keypressed(key)
  local textbox = self:get_focused_textbox()
  if textbox and textbox:is_focused() then
    return textbox:keypressed(key)
  end
  return false
end

function PlayScene:textinput(incoming_text)
  local textbox = self:get_focused_textbox()
  if textbox then
    textbox:textinput(incoming_text)
  end
end

function PlayScene:get_focused_textbox()
  if self.word_box and self.word_box:is_focused() then
    return self.word_box
  end
  if self.theme_box and self.theme_box:is_focused() then
    return self.theme_box
  end
  if self.player_name_box and self.player_name_box:is_focused() then
    return self.player_name_box
  end
  return nil
end

function PlayScene:back()
  local textbox = self:get_focused_textbox()
  if textbox and textbox:is_focused() then
    textbox:blur()
    return true
  end
  self.context.scenes.switch("menu")
  return true
end

return PlayScene
