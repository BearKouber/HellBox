local evidence = assert(arg[1], "Pass the extracted enemy-target-20261031 directory")
local own_unit, teammate_unit, enemy_unit = 123, 999, 555
local master = { state = { targetable = true } }
local targets = {
	[own_unit] = { state = { targetable = true } },
	[teammate_unit] = { state = { targetable = true } },
}
local health = { is_dead = false, is_downed = false, dodging = false, hitpoints = 100, max_hitpoints = 100 }
local environment = setmetatable({}, { __index = _G })
environment._G = environment
environment.class = function() return {} end
environment.require = function() end
environment.Profiler = { start = function() end, stop = function() end }
environment.FlatProfiler = environment.Profiler
environment.Unit = {
	alive = function(unit) return unit ~= nil end,
	world_position = function(unit) return unit == own_unit and 1 or unit == teammate_unit and 2 or 0 end,
	world_rotation = function() return 1 end,
}
environment.Vector3 = {
	zero = function() return 0 end,
	distance = function(left, right) return math.abs(left - right) end,
	distance_squared = function(left, right) return (left - right) ^ 2 end,
	length_squared = function(value) return value ^ 2 end,
	length = math.abs, normalize = function() return 1 end,
	dot = function() return 1 end, cross = function() return { z = 0 } end,
}
environment.Vector3Aux = {
	box = function(box, value) box.value = value end,
	unbox = function(box) return box.value end,
}
environment.QuaternionAux = {}
environment.Quaternion = { forward = function() return 1 end }
local queued = {}
environment.EntityAux = {
	state = function(unit, name)
		if name == "health" then return health end
		if name == "enemy_target" then return targets[unit] and targets[unit].state end
	end,
	state_master = function() return {} end,
	has_component = function(unit, name)
		return (name == "character" or name == "enemy_target") and targets[unit] ~= nil
	end,
	has_component_master = function() return {} end,
	owned = function() return true end,
	queue_command_master = function(...) queued[#queued + 1] = { ... } end,
}
local function load_chunk(name)
	setfenv(assert(loadfile(evidence .. "/chunk_" .. name .. "/chunk.ljbc")), environment)()
end
load_chunk("003e1d68")
load_chunk("001502e7")
load_chunk("0017195b")
local manager = {
	get_slave_entities = function() return targets end,
	components = { enemy_target = environment.EnemyTargetComponent },
	component_name_to_contexts = { enemy_target = { master = { [own_unit] = master } } },
}
local game = { entity_manager = manager }
environment.BetterLoadout = { is_active_game = function() return true end }
environment.Boot = { state_machine = {
	get_current_state_name = function() return "game" end,
	get_current_state = function() return game end,
} }
setfenv(assert(loadfile("mod/src/better_perks.lua")), environment)()
local perks = environment.BetterPerks
local component = setmetatable({ entity_manager = manager }, { __index = environment.EnemyComponent })
local function enemy_context(aggro)
	return {
		state = { aggro_table = aggro or {}, target = {}, to_target = {}, target_closest = {},
			total_damage_taken = 0, hit_info = {}, group_entities = {} },
		settings = { enemy_info = { aggro_range = 100,
			threat_calculation = function(threat) return threat.damage - threat.distance end } },
	}
end
local context = enemy_context({ [own_unit] = { damage = 100 } })
component:update_target(enemy_unit, context)
assert(context.state.target_unit == own_unit)
perks.mysterious[own_unit] = { stealthed = true }
perks.sync_mysterious_targeting(game, true)
assert(master.state.targetable == false and master.state.dirty == true)
targets[own_unit].state.targetable = master.state.targetable
component:update_target(enemy_unit, context)
assert(context.state.target_unit == teammate_unit and context.state.aggro_table[own_unit] == nil)
print("PASS existing native aggro drops hidden avatar and keeps visible teammate")
local spawned = enemy_context()
component:update_target(enemy_unit, spawned)
assert(spawned.state.target_unit == teammate_unit and spawned.state.aggro_table[own_unit] == nil)
print("PASS newly spawned enemy cannot acquire hidden avatar")
component:command_master(enemy_unit, context, "damage_taken", { owner_unit = own_unit, unit = own_unit, damage = 25 })
assert(context.state.aggro_table[own_unit] == nil and context.state.total_damage_taken == 25 and #queued == 0)
print("PASS silent weapon damage does not recreate native aggro")
targets[teammate_unit].state.targetable = false
component:update_target(enemy_unit, spawned)
assert(spawned.state.target_unit == nil and environment.EnemyUtility.check_alert(spawned.state, 100, true) == false)
print("PASS no visible targets means no new native proximity alert")
perks.break_mysterious(own_unit, false, false)
targets[own_unit].state.targetable = master.state.targetable
component:update_target(enemy_unit, context)
assert(context.state.target_unit == own_unit)
print("PASS breaking stealth allows native acquisition again")
print("Passed 5 native checks; target-field replication is simulated")
