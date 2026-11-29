-- The camera path of a showcase clip. Pure: no Factorio API.

local Camera = {}

-- The clips are 1920 by 1080, and zoom 1 shows 32 pixels a tile.
local FRAME_TILES_X = 1920 / 32
local FRAME_TILES_Y = 1080 / 32
-- Below this zoom the game takes too long to render a frame.
local MIN_ZOOM = 0.3

local function ease(t) return t * t * (3 - 2 * t) end

--- `frames` steps of `{x, y, zoom}` from `from` to `to`, eased in and out.
--- Zoom changes on a ratio scale, so a push-in from 0.25 to 1 passes 0.5
--- halfway. On a linear scale the move would look fast at the start and slow
--- at the end.
function Camera.move(from, to, frames)
  local out = {}
  local ratio = to[3] / from[3]
  for i = 1, frames do
    local s = ease((i - 1) / (frames - 1))
    out[i] = {
      from[1] + (to[1] - from[1]) * s,
      from[2] + (to[2] - from[2]) * s,
      from[3] * ratio ^ s,
    }
  end
  out[frames] = { to[1], to[2], to[3] }
  return out
end

--- The zoom that shows all of `box` in the frame, with a margin of 10%,
--- between MIN_ZOOM and 1.
function Camera.fit(box)
  local zoom = math.min(FRAME_TILES_X / (box.right - box.left),
    FRAME_TILES_Y / (box.bottom - box.top)) * 0.9
  return math.max(MIN_ZOOM, math.min(1, zoom))
end

--- The path of the clip of `stage`. `box` is the bounding box of the base, and
--- `focus` is the main block of the stage.
---
--- - Stage 1 pushes in from the middle of the base to its first block.
--- - Stages 2 to 4 cross the base from left to right and close in a little.
--- - Stage 5 starts on its block and pulls out until the whole base shows.
---   This is the reveal shot that a trailer ends on.
function Camera.clip(stage, box, focus, frames)
  local mx, my = (box.left + box.right) / 2, (box.top + box.bottom) / 2
  if stage == 1 then
    return Camera.move({ mx, my, 0.5 }, { focus[1], focus[2], 0.9 }, frames)
  elseif stage == 5 then
    return Camera.move({ focus[1], focus[2], 1 }, { mx, my, Camera.fit(box) }, frames)
  end
  return Camera.move({ box.left, my, 0.7 }, { box.right, my, 0.8 }, frames)
end

return Camera
