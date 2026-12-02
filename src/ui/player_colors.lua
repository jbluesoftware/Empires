local palette = {
  "#FF6B6B",
  "#52D6FF",
  "#FFD166",
  "#B28DFF",
  "#59E391",
  "#FF70C6",
  "#B9F227",
  "#5D8CFF",
  "#FF934F",
  "#5CE1D2",
  "#F05DFF",
  "#FF7070",
}

local UINT32_MODULUS = 4294967296

local function color_for_name(name)
  local hash = 0
  for index = 1, #name do
    hash = (hash * 31 + string.byte(name, index)) % UINT32_MODULUS
  end
  return palette[hash % #palette + 1]
end

local function get(name)
  local color = color_for_name(name)
  return tonumber(string.sub(color, 2, 3), 16) / 255,
    tonumber(string.sub(color, 4, 5), 16) / 255,
    tonumber(string.sub(color, 6, 7), 16) / 255
end

return {
  get = get,
  get_hex = color_for_name,
}
