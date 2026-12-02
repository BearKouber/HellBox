local enabled = true
local current_game
local dead = {}
local calls = {}
Unit = { alive = function(unit) return unit ~= nil and not dead[unit] end }
BetterLoadout = { is_active_game = function() return enabled end }
Boot = { state_machine = {
	get_current_state_name = function() return "game" end,
	get_current_state = function() return current_game end,
} }
EnemyTargetComponent = { command_master = function(self, unit, context, command)
	calls[#calls + 1] = { unit = unit, command = command }
	if command == "enable" or command == "disable" then
		context.state.targetable = command == "enable"
		context.state.dirty = true
	end
end }
assert(loadfile("mod/src/better_perks.lua"))()
local perks = BetterPerks
local function new_context(value)
	return { state = { targetable = value } }
end
local function new_game(master)
	return { entity_manager = {
		components = { enemy_target = EnemyTargetComponent },
		component_name_to_contexts = { enemy_target = { master = master } },
	} }
end
local own = new_context(true)
local teammate = new_context(true)
current_game = new_game({ own = own, teammate = teammate })
perks.mysterious.own = { stealthed = true }
perks.sync_mysterious_targeting(current_game, true)
assert(own.state.targetable == false and own.state.dirty)
assert(teammate.state.targetable == true and #calls == 1)
print("PASS stealth disables owned target through native command; teammate unchanged")
perks.sync_mysterious_targeting(current_game, true)
assert(#calls == 1)
print("PASS stable stealth does not resend commands every frame")
EnemyTargetComponent:command_master("own", own, "enable")
assert(own.state.targetable == false)
perks.break_mysterious("own", false, false)
assert(own.state.targetable == true and perks.mysterious_targets.own == nil)
print("PASS native enable is masked during stealth and restored immediately on break")
perks.mysterious.own.stealthed = true
perks.sync_mysterious_targeting(current_game, true)
EnemyTargetComponent:command_master("own", own, "disable")
perks.break_mysterious("own", false, false)
assert(own.state.targetable == false)
print("PASS native disable intent is preserved on break")
EnemyTargetComponent:command_master("own", own, "enable")
perks.mysterious.own.stealthed = true
perks.sync_mysterious_targeting(current_game, true)
enabled = false
perks.sync_mysterious_targeting(current_game, false)
assert(own.state.targetable == true)
enabled = true
print("PASS disabling the feature restores target eligibility")
perks.sync_mysterious_targeting(current_game, true)
local replacement = new_context(true)
current_game.entity_manager.component_name_to_contexts.enemy_target.master.own = replacement
perks.sync_mysterious_targeting(current_game, true)
assert(own.state.targetable == false and replacement.state.targetable == false)
perks.break_mysterious("own", false, false)
assert(replacement.state.targetable == true)
print("PASS replacing a context does not write to the stale context")
perks.mysterious.remote = { stealthed = true }
perks.sync_mysterious_targeting(current_game, true)
assert(perks.mysterious_targets.remote == nil)
print("PASS remote avatars without local authority are not mutated")
perks.mysterious.own.stealthed = true
perks.sync_mysterious_targeting(current_game, true)
local previous_calls = #calls
current_game = new_game({})
perks.clear_match_state()
assert(#calls == previous_calls and next(perks.mysterious_targets) == nil)
print("PASS world change drops records without touching old units")
own = new_context(false)
current_game = new_game({ own = own })
perks.mysterious.own = { stealthed = true }
perks.sync_mysterious_targeting(current_game, true)
perks.clear_match_state()
assert(own.state.targetable == false)
print("PASS initially untargetable avatar stays untargetable after cleanup")
own.state.targetable = true
perks.mysterious.own = { stealthed = true }
perks.sync_mysterious_targeting(current_game, true)
dead.own = true
previous_calls = #calls
perks.sync_mysterious_targeting(current_game, true)
assert(#calls == previous_calls and perks.mysterious_targets.own == nil)
print("PASS dead units are discarded without sending commands")
print("Passed 10 mysterious targeting lifecycle checks")
