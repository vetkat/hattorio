-- The showcase: builds a base in five stages on each planet in planets.lua,
-- and records a screenshot and a clip of each stage.
--
-- tools/showcase.sh writes planets.lua and runs the game. The script logs
-- lines that start with SHOWCASE, and tools/showcase.sh reads them.

local Build = require("build")
local Camera = require("camera")
local Kit = require("layouts.kit")
local planets = require("planets")

-- require works only while control.lua loads, so the layouts load here.
local layouts = {}
for _, name in ipairs(planets) do layouts[name] = require("layouts." .. name) end

local WARM_TICKS = 18000
local WARM_SPEED = 16
-- The last 30 seconds of a warm-up: one sample of the machines each second.
local SAMPLES = 30
local SAMPLE_TICKS = 60
local CLIP_FRAMES = 600
local MIN_WORKING = 0.6

-- A queue of steps. `head` is the next one, so that a step leaves the queue
-- without moving the others.
local steps = {}
local head = 1
local wait = 0

local function say(text) log("SHOWCASE " .. text) end

-- No character in the shots. A player in single player joins after the
-- first tick, so the script removes characters before each screenshot.
local function no_characters()
  for _, player in pairs(game.players) do
    if player.character then player.character.destroy() end
  end
end

local function shot(surface, position, zoom, path, resolution, quality)
  no_characters()
  game.take_screenshot({
    surface = surface, position = position, zoom = zoom, path = path,
    resolution = resolution or { 1600, 900 }, quality = quality,
    show_gui = false, show_entity_info = false, daytime = 0, anti_alias = true,
  })
end

-- Mark the prerequisites of a technology as researched, and queue it, so
-- that labs have something to work on.
local function research(force, name)
  for _, pre in pairs(force.technologies[name].prerequisites) do Kit.unlock(force, pre.name) end
  force.add_research(name)
end

local function add(fn, ticks) steps[#steps + 1] = { fn = fn, ticks = ticks or 0 } end

local function plan_planet(name)
  local layout = layouts[name]
  local b
  add(function()
    local planet = game.planets[name]
    local surface = planet and (planet.surface or planet.create_surface())
    if not surface then say("ERROR missing surface " .. name) return end
    surface.always_day = layout.always_day ~= false
    surface.peaceful_mode = true
    surface.request_to_generate_chunks({ 0, 0 }, 10)
    surface.force_generate_chunk_requests()
    b = Build.new(surface)
  end, 60)
  for stage = 1, 5 do
    local before
    local path
    add(function()
      before = b.placed
      local refused = b.refused
      layout.stages[stage](b)
      local placed = b.placed - before
      say(string.format("STAGE %s %d placed=%d refused=%d", name, stage, placed,
        b.refused - refused))
      if placed == 0 then say("ERROR " .. name .. " stage " .. stage .. " placed nothing") end
      if b.research then research(b.force, b.research) b.research = nil end
      game.speed = WARM_SPEED
      b.recent = {}
    end, WARM_TICKS - SAMPLES * SAMPLE_TICKS)
    for _ = 1, SAMPLES do
      add(function() b:sample() end, SAMPLE_TICKS)
    end
    add(function()
      game.speed = 1
      local n, total, by_status = b:working()
      local parts = {}
      for status, count in pairs(by_status) do parts[#parts + 1] = status .. "=" .. count end
      table.sort(parts)
      say(string.format("WORKING %s %d working=%d total=%d %s", name, stage, n, total,
        table.concat(parts, " ")))
      if total > 0 and n / total < MIN_WORKING then
        say(string.format("ERROR %s stage %d: %d of %d machines work", name, stage, n, total))
      end
      -- The stage names its main block in b.focus. Without one, the shot
      -- shows the middle of the base.
      local focus = b.focus or b:middle()
      shot(b.surface, focus, 1, "showcase/shots/" .. name .. "-" .. stage .. ".png")
      b.focus = nil
      -- Camera.clip gives each stage its own move: see camera.lua.
      path = Camera.clip(stage, b:bounds(), focus, CLIP_FRAMES)
    end, 1)
    for f = 1, CLIP_FRAMES do
      add(function()
        shot(b.surface, { path[f][1], path[f][2] }, path[f][3],
          string.format("showcase/frames/%s-%d/%04d.jpg", name, stage, f),
          { 1920, 1080 }, 90)
      end, 1)
    end
    -- The game saves screenshots from a queue. Wait until the queue is
    -- empty, so that ffmpeg finds every frame on disk.
    add(function() game.set_wait_for_screenshots_to_finish() end, 2)
    add(function() say(string.format("CLIP %s %d frames=%d", name, stage, CLIP_FRAMES)) end)
  end
  add(function()
    shot(b.surface, b:middle(), 0.3, "showcase/shots/" .. name .. "-wide.png")
  end, 2)
end

-- Freeplay shows an intro that waits for a key, and puts a crashed ship at
-- the origin. The showcase needs neither.
script.on_init(function()
  if remote.interfaces.freeplay then
    if remote.interfaces.freeplay.set_skip_intro then
      remote.call("freeplay", "set_skip_intro", true)
    end
    if remote.interfaces.freeplay.set_disable_crashsite then
      remote.call("freeplay", "set_disable_crashsite", true)
    end
  end
end)

local started = false
script.on_event(defines.events.on_tick, function()
  if not started then
    started = true
    no_characters()
    for _, name in ipairs(planets) do plan_planet(name) end
    add(function() say("DONE") end)
  end
  if wait > 0 then
    wait = wait - 1
    return
  end
  -- Run the steps that need no wait in the same tick. A step with a wait
  -- ends the tick: each frame of a clip waits one tick, so that it shows a
  -- tick of its own.
  while steps[head] do
    local step = steps[head]
    steps[head] = nil
    head = head + 1
    step.fn()
    if step.ticks > 0 then
      wait = step.ticks - 1
      return
    end
  end
end)
