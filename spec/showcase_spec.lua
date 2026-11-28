-- The pure logic of the showcase tool in tools/showcase/: placement, belt
-- routes under bands, and the camera moves.

local Place = require("tools.showcase.place")
local Camera = require("tools.showcase.camera")

-- blocked["x,y"] = true for a band tile.
local function grid(blocked)
  return function(_, x, y) return not blocked[x .. "," .. y] end
end

describe("showcase placement", function()
  it("spirals out from the centre", function()
    local p = Place.spiral(0, 0, 4, 9)
    assert.are.same({ 0, 0 }, p[1])
    assert.are.equal(9, #p)
    local seen = {}
    for i = 2, 9 do
      assert.is_true(math.abs(p[i][1]) == 4 or math.abs(p[i][2]) == 4, "not on ring 1")
      local key = p[i][1] .. "," .. p[i][2]
      assert.is_nil(seen[key], "repeats " .. key)
      seen[key] = true
    end
  end)

  it("fits a layout only where every building can go", function()
    local layout = { { "stone-furnace", 0, 0 }, { "stone-furnace", 2, 0 } }
    assert.is_true(Place.fit(layout, { 0, 0 }, grid({})))
    assert.is_false(Place.fit(layout, { 0, 0 }, grid({ ["2,0"] = true })))
  end)

  it("gives up when a layout fits nowhere", function()
    local layout = { { "stone-furnace", 0, 0 } }
    assert.is_nil(Place.find(layout, { 0, 0 }, 4, 25, function() return false end))
  end)

  it("finds the first place along a line where a layout fits", function()
    local layout = { { "stone-furnace", 0, 0 }, { "stone-furnace", 0, 1 } }
    local blocked = { ["10,0"] = true, ["11,1"] = true }
    local origin, k = Place.find_along(layout, { 0, 0 }, "east", 10, 20, grid(blocked))
    assert.are.same({ 12, 0 }, origin)
    assert.are.equal(12, k)
    assert.is_nil(Place.find_along(layout, { 0, 0 }, "east", 10, 20, function() return false end))
  end)

  it("bends once when nothing fits on the straight line", function()
    local layout = { { "stone-furnace", 0, 0 } }
    -- Only (6, 5) is free for the furnace. The line x = 0 is all blocked for it.
    local function can_place(name, x, y)
      if name == "stone-furnace" then return x == 6 and y == 5 end
      return true
    end
    local origin, k, side, j = Place.find_bent(layout, { 0, 0 }, "south", 10, 10, can_place)
    assert.are.same({ 6, 5 }, origin)
    assert.are.equal(5, k)
    assert.are.equal("east", side)
    assert.are.equal(6, j)
    assert.is_nil(Place.find_bent(layout, { 0, 0 }, "south", 10, 10, function() return false end))
  end)

  it("goes west on a straight line only where the block leaves the route free", function()
    local layout = { { "stone-furnace", 0, 0 } }
    local function covers(origin)
      return function(x, y) return y == origin[2] and x >= origin[1] and x <= origin[1] + 6 end
    end
    local tiers = { { "underground-belt", 4 } }
    local free = function() return true end
    assert.is_nil(Place.find_along(layout, { 0, 0 }, "west", 4, 6, free, tiers, covers))
    assert.are.same({ -4, 0 },
      Place.find_along(layout, { 0, 0 }, "west", 4, 6, free, tiers, function(o)
        return function(x, y) return x == o[1] and y == o[2] end
      end))
  end)

  it("bends west only where the block does not cover its own route", function()
    -- The block reaches 6 tiles east of its origin.
    local function covers(origin)
      return function(x, y) return y == origin[2] and x >= origin[1] and x <= origin[1] + 6 end
    end
    local layout = { { "stone-furnace", 0, 0 } }
    -- The only free spot for the furnace is west of the line, at (-4, 5).
    local function can_place(name, x, y)
      if name == "stone-furnace" then return x == -4 and y == 5 end
      return true
    end
    local tiers = { { "underground-belt", 4 } }
    assert.is_nil(Place.find_bent(layout, { 0, 0 }, "south", 10, 10, can_place, tiers, covers))
    local function short(origin)
      return function(x, y) return x == origin[1] and y == origin[2] end
    end
    local origin, _, side = Place.find_bent(layout, { 0, 0 }, "south", 10, 10, can_place, tiers,
      short)
    assert.are.same({ -4, 5 }, origin)
    assert.are.equal("west", side)
  end)

  it("routes a belt under a band with the cheapest underground", function()
    local band = { ["5,0"] = true, ["6,0"] = true, ["7,0"] = true }
    local route = Place.route({ 0, 0 }, "east", 12, grid(band),
      { { "underground-belt", 4 }, { "fast-underground-belt", 6 } })
    local names = {}
    for _, e in ipairs(route) do names[#names + 1] = e[1] end
    assert.are.equal("underground-belt", names[5])
    assert.are.equal("underground-belt", names[6])
  end)

  it("takes the next tier for a wider gap, and gives up past the last", function()
    local five = {}
    for x = 5, 9 do five[x .. ",0"] = true end
    local tiers = { { "underground-belt", 4 }, { "fast-underground-belt", 6 } }
    local route = Place.route({ 0, 0 }, "east", 14, grid(five), tiers)
    assert.are.equal("fast-underground-belt", route[5][1])
    local nine = {}
    for x = 5, 13 do nine[x .. ",0"] = true end
    assert.is_nil(Place.route({ 0, 0 }, "east", 18, grid(nine), tiers))
  end)
end)

describe("showcase routes stay inside their length", function()
  local tiers = { { "underground-belt", 4 } }

  it("refuses a route whose gap runs to its last tile", function()
    local band = { ["0,8"] = true, ["0,9"] = true }
    assert.is_nil(Place.route({ 0, 0 }, "south", 10, grid(band), tiers))
    assert.is_not_nil(Place.route({ 0, 0 }, "south", 12, grid(band), tiers))
  end)

  it("skips a place that no route can reach", function()
    local layout = { { "stone-furnace", 0, 0 } }
    -- A band just before x = 10 leaves no room for the exit of the route.
    local band = { ["8,0"] = true, ["9,0"] = true }
    local origin = Place.find_along(layout, { 0, 0 }, "east", 8, 20, grid(band), tiers)
    assert.are.same({ 11, 0 }, origin)
  end)
end)

describe("showcase routes with two gaps", function()
  local tiers = { { "underground-belt", 4 } }

  -- With one free tile between two gaps, that tile holds the exit of the
  -- first pair. It cannot also be the entrance of the second pair.
  it("refuses two gaps with one free tile between them", function()
    local band = { ["4,0"] = true, ["5,0"] = true, ["7,0"] = true, ["8,0"] = true }
    assert.is_nil(Place.route({ 0, 0 }, "east", 12, grid(band), tiers))
  end)

  it("routes two gaps with two free tiles between them", function()
    local band = { ["4,0"] = true, ["5,0"] = true, ["8,0"] = true, ["9,0"] = true }
    local route = Place.route({ 0, 0 }, "east", 14, grid(band), tiers)
    local kinds = {}
    for _, e in ipairs(route) do
      if e[5] then kinds[#kinds + 1] = e[5] .. "@" .. e[2] end
    end
    assert.are.same({ "input@3", "output@6", "input@7", "output@10" }, kinds)
  end)
end)

describe("showcase routes after a turn", function()
  local tiers = { { "underground-belt", 4 } }

  -- An underground entrance takes items from the side on one lane only. So a
  -- belt that turns on the first tile of a route must not go under there.
  it("refuses an entrance on the first tile of a turned route", function()
    local band = { ["1,0"] = true, ["2,0"] = true }
    assert.is_nil(Place.route({ 0, 0 }, "east", 8, grid(band), tiers, true))
    assert.are.equal("input", Place.route({ 0, 0 }, "east", 8, grid(band), tiers)[1][5])
  end)

  it("does not bend where the belt would go under at the corner", function()
    local layout = { { "stone-furnace", 0, 0 } }
    -- A band runs north to south at x = 1 and 2, and nothing fits west.
    local function can_place(_, x, y)
      return x >= 0 and x ~= 1 and x ~= 2 and not (x == 0 and y < 0)
    end
    assert.is_nil(Place.find_bent(layout, { 0, 0 }, "south", 10, 10, can_place, tiers))
  end)
end)

describe("showcase camera", function()
  it("moves position and zoom together, with zoom on a ratio scale", function()
    local path = Camera.move({ 0, 0, 0.25 }, { 100, 0, 1 }, 601)
    assert.are.equal(601, #path)
    assert.are.same({ 0, 0, 0.25 }, path[1])
    assert.are.same({ 100, 0, 1 }, path[601])
    -- Halfway in time is halfway in position, and the geometric mean of the
    -- two zooms, so that the push-in looks even.
    assert.are.near(50, path[301][1], 1e-9)
    assert.are.near(0.5, path[301][3], 1e-9)
  end)

  it("fits a box into a 1920 by 1080 frame, within the zoom limits", function()
    -- 1920 / 32 = 60 tiles wide at zoom 1. A box 120 tiles wide needs zoom 0.5,
    -- and the margin takes 10% off that.
    assert.are.near(0.45, Camera.fit({ left = 0, right = 120, top = 0, bottom = 10 }), 1e-9)
    assert.are.equal(1, Camera.fit({ left = 0, right = 4, top = 0, bottom = 4 }))
    assert.are.equal(0.3, Camera.fit({ left = 0, right = 2000, top = 0, bottom = 10 }))
  end)

  it("gives each stage its own move", function()
    local box = { left = 0, right = 120, top = 0, bottom = 60 }
    local focus = { 20, 30 }
    -- Stage 1 pushes in on the first block.
    local one = Camera.clip(1, box, focus, 600)
    assert.are.same({ 60, 30, 0.5 }, one[1])
    assert.are.same({ 20, 30, 0.9 }, one[600])
    -- Stages 2 to 4 cross the base from left to right and close in a little.
    local three = Camera.clip(3, box, focus, 600)
    assert.are.same({ 0, 30, 0.7 }, three[1])
    assert.are.same({ 120, 30, 0.8 }, three[600])
    -- Stage 5 starts on the block and pulls out until the whole base shows.
    local five = Camera.clip(5, box, focus, 600)
    assert.are.same({ 20, 30, 1 }, five[1])
    assert.are.same({ 60, 30, Camera.fit(box) }, five[600])
  end)
end)
