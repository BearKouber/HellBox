local positions = { player = { x = 0, y = 0 }, enemy = { x = 0, y = 0 } }
local health = { player = { hitpoints = 100 }, enemy = {} }
local character = {}
local alive = true
local fallback_radius
WorldManager = { update = function() end }
Unit = {
	alive = function(unit) return unit == "player" or alive end,
	world_position = function(unit) return positions[unit] end,
}
EntityAux = {
	has_component = function(unit, name)
		return name == "health" or (name == "character" and unit == "player")
	end,
	state = function(unit, name)
		return name == "health" and health[unit] or name == "character" and character or nil
	end,
}
EntityAux.state_master = EntityAux.state
LuaSettingsManager = { get_settings_by_unit = function() return { unit_radius = fallback_radius } end }
BetterLoadout = {
	is_active_game = function() return true end,
	get_unit_perk = function() return "perk_mysterious" end,
}
assert(loadfile("mod/src/better_perks.lua"))()
local function upvalue(func, wanted)
	local index = 1
	while true do
		local name, value = debug.getupvalue(func, index)
		if not name then error("Missing upvalue: " .. wanted) end
		if name == wanted then return value end
		index = index + 1
	end
end
local update = upvalue(upvalue(WorldManager.update, "tick"), "update_mysterious")
local near = upvalue(update, "has_enemy_within_2m")
local context = { settings = { unit_radius = 4 } }
local group = { master = { enemy = context }, slave = { enemy = context } }
local state = {
	entity_manager = { component_name_to_contexts = { enemy = group } },
	players = { { player_go = {
		exists = function() return true end, has = function() return true end,
		get = function() return "player" end,
	} } },
}
local function reset()
	BetterPerks.mysterious.player = {
		stealthed = true, cd = 0, exposed_flash = 0, near_enemy_t = 0, ambush_t = 0, last_hp = 100,
	}
	return BetterPerks.mysterious.player
end
positions.enemy.x = 6
assert(near(state, 0, 0))
positions.enemy.x = 6.01
assert(not near(state, 0, 0))
print("PASS boss collision edge includes exactly two metres and excludes farther positions")
local record = reset()
update(state, 0.25)
positions.enemy.x = 5
for step = 1, 11 do update(state, 0.25) end
assert(record.stealthed and record.near_enemy_t == 2.75)
update(state, 0.25)
assert(not record.stealthed and record.cd == 8)
print("PASS approaching boss reveals stationary player after three seconds, not before")
context.settings.unit_radius = 2
positions.enemy.x = 3.5
record = reset()
for step = 1, 12 do update(state, 0.25) end
assert(not record.stealthed)
print("PASS tank edge proximity reveals even when centre is farther than two metres")
record = reset()
for step = 1, 8 do update(state, 0.25) end
positions.enemy.x = 10
update(state, 0.25)
assert(record.near_enemy_t == 0 and record.stealthed)
positions.enemy.x = 3.5
for step = 1, 11 do update(state, 0.25) end
assert(record.stealthed)
update(state, 0.25)
assert(not record.stealthed)
print("PASS leaving the radius resets the three-second timer")
health.enemy.is_dead = true
assert(not near(state, 0, 0))
health.enemy.is_dead = false
alive = false
assert(not near(state, 0, 0))
alive = true
print("PASS dead and invalid enemies do not reveal")
group.master = {}
assert(near(state, 0, 0))
group.slave = {}
state.entity_manager.component_name_to_contexts.vehicle = { master = { enemy = context } }
assert(not near(state, 0, 0))
print("PASS slave enemies count but friendly vehicle-only entities do not")
group.slave.enemy = context
context.settings.unit_radius = nil
fallback_radius = 2
assert(near(state, 0, 0))
fallback_radius = nil
assert(not near(state, 0, 0))
for _, radius in ipairs({ -1, math.huge, 0 / 0 }) do
	context.settings.unit_radius = radius
	assert(not near(state, 0, 0))
end
print("PASS settings fallback works and invalid radii cannot create unlimited detection")
print("Passed 7 proximity checks")
