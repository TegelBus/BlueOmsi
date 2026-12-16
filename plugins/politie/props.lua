-- plugins/politie/props.lua: what the mod draws in the world itself, from triangles and
-- lights: warning triangles, pylons, a marker over a call, flashing blue lights.

local M = {}

local live = {}   -- mesh/light ids this module made, so a call can take its own away

local function ground(x, y)
  return omsi.map.ground(x, y) or omsi.map.terrain(x, y) or 0
end

-- A point beside (x, y) along heading `hd` (degrees clockwise from north): `along` m
-- forwards, `side` m to the right.
function M.offset(x, y, hd, along, side)
  local h = math.rad(hd)
  local fx, fy = math.sin(h), math.cos(h)
  local rx, ry = fy, -fx
  return x + fx * along + rx * side, y + fy * along + ry * side
end

local function mesh(id, m)
  local ok = omsi.mesh.set(id, m)
  if ok then live[id] = "mesh" end
  return ok
end

local function light(id, l)
  local ok = omsi.light.set(id, l)
  if ok then live[id] = "light" end
  return ok
end

-- A red warning triangle standing on the road, facing `hd`.
function M.triangle(id, x, y, hd)
  local z = ground(x, y)
  local s = 0.45
  local pos = {
    -s, 0, 0.02,   s, 0, 0.02,   0, 0, 0.02 + s * 1.6,               -- outer
    -s * 0.55, 0.01, 0.12, s * 0.55, 0.01, 0.12, 0, 0.01, 0.12 + s * 0.95, -- inner (white)
  }
  mesh(id .. "_r", {
    positions = { table.unpack(pos, 1, 9) }, indices = { 0, 1, 2 },
    color = { 0.85, 0.05, 0.05 }, origin = { x, y, z },
    rotation = { 0, 0, hd }, two_sided = true,
  })
  mesh(id .. "_w", {
    positions = { table.unpack(pos, 10, 18) }, indices = { 0, 1, 2 },
    color = { 0.95, 0.95, 0.95 }, origin = { x, y, z },
    rotation = { 0, 0, hd }, two_sided = true,
  })
end

-- An orange pylon: a cone of 8 sides with a white band.
function M.pylon(id, x, y)
  local z = ground(x, y)
  local n, r0, r1, h = 8, 0.18, 0.03, 0.75
  local pos, idx = {}, {}
  for i = 0, n - 1 do
    local a = i / n * math.pi * 2
    pos[#pos + 1] = math.cos(a) * r0; pos[#pos + 1] = math.sin(a) * r0; pos[#pos + 1] = 0
    pos[#pos + 1] = math.cos(a) * r1; pos[#pos + 1] = math.sin(a) * r1; pos[#pos + 1] = h
  end
  for i = 0, n - 1 do
    local a, b = i * 2, ((i + 1) % n) * 2
    idx[#idx + 1] = a; idx[#idx + 1] = b; idx[#idx + 1] = a + 1
    idx[#idx + 1] = b; idx[#idx + 1] = b + 1; idx[#idx + 1] = a + 1
  end
  mesh(id, { positions = pos, indices = idx, color = { 1.0, 0.42, 0.05 }, origin = { x, y, z } })
  -- the band
  local bp, bi = {}, {}
  local rb0, rb1, z0, z1 = 0.125, 0.105, 0.3, 0.42
  for i = 0, n - 1 do
    local a = i / n * math.pi * 2
    bp[#bp + 1] = math.cos(a) * rb0 * 1.03; bp[#bp + 1] = math.sin(a) * rb0 * 1.03; bp[#bp + 1] = z0
    bp[#bp + 1] = math.cos(a) * rb1 * 1.03; bp[#bp + 1] = math.sin(a) * rb1 * 1.03; bp[#bp + 1] = z1
  end
  for i = 0, n - 1 do
    local a, b = i * 2, ((i + 1) % n) * 2
    bi[#bi + 1] = a; bi[#bi + 1] = b; bi[#bi + 1] = a + 1
    bi[#bi + 1] = b; bi[#bi + 1] = b + 1; bi[#bi + 1] = a + 1
  end
  mesh(id .. "_b", { positions = bp, indices = bi, color = { 0.95, 0.95, 0.95 }, origin = { x, y, z } })
end

-- A tall see-through column over a call's place, so it can be found from afar.
function M.marker(id, x, y, color)
  local z = ground(x, y)
  local w, h = 0.6, 60
  mesh(id, {
    positions = { -w, 0, 0, w, 0, 0, w, 0, h, -w, 0, h, 0, -w, 0, 0, w, 0, 0, w, h, 0, -w, h },
    indices = { 0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7 },
    color = color or { 1.0, 0.55, 0.0, 0.35 }, origin = { x, y, z }, two_sided = true,
  })
end

-- A blue light that flashes (call `M.flash(t)` every frame).
local flashers = {}
function M.blue(id, x, y, height)
  local z = ground(x, y) + (height or 1.6)
  flashers[id] = { x = x, y = y, z = z }
  light(id, { x = x, y = y, z = z, radius = 14, color = { 0.15, 0.3, 1.0 }, intensity = 0 })
end

function M.flash(t)
  for id, f in pairs(flashers) do
    -- the double flash of a Dutch light bar
    local p = (t * 1.6) % 1.0
    local on = (p < 0.08) or (p > 0.16 and p < 0.24)
    omsi.light.set(id, { x = f.x, y = f.y, z = f.z, radius = 14, color = { 0.15, 0.3, 1.0 },
      intensity = on and 6 or 0 })
  end
end

-- Takes away everything whose id starts with `prefix`.
function M.clear(prefix)
  for id, kind in pairs(live) do
    if id:sub(1, #prefix) == prefix then
      if kind == "mesh" then omsi.mesh.remove(id) else omsi.light.remove(id) end
      live[id] = nil
      flashers[id] = nil
    end
  end
end

return M
