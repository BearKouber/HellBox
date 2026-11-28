-- 经验冻结 = 等级解锁全放行 + 难度等级要求 1 的离线检查
local path = arg[1]
local pass, fail = 0, 0
local function ok(c, msg)
	if c then pass = pass + 1 else fail = fail + 1; print("FAIL " .. msg) end
end

HellBoxOptions = { xp_freeze = false }
ProgressionSettings = {
	ranks = { { required_xp = 0, unlocks = { primary_weapon = { "ar" } } }, { required_xp = 100, unlocks = { primary_weapon = { "lmg" } } } },
}
function ProgressionSettings.can_use(name, kind, xp)
	for _, r in ipairs(ProgressionSettings.ranks) do
		if xp >= r.required_xp then
			for _, n in ipairs(r.unlocks[kind] or {}) do
				if n == name then return true end
			end
		end
	end
	return false
end
function ProgressionSettings.get_mission_xp_gain() return 500 end
DifficultySettings = { required_level_per_planet_difficulty = { 1, 2, 3, 4, 5 } }
local updates = 0
WorldManager = { update = function() updates = updates + 1 end }

local chunk = assert(loadfile(path))
local okload, err = pcall(chunk)
ok(okload, "加载 profile_tool: " .. tostring(err))

local req = DifficultySettings.required_level_per_planet_difficulty
local function frame() WorldManager.update(WorldManager, 0.016) end

frame()
ok(updates == 1, "WorldManager.update 照常调用原函数")
ok(ProgressionSettings.can_use("lmg", "primary_weapon", 0) == false, "关着：等级不够的武器不能用")
ok(ProgressionSettings.can_use("ar", "primary_weapon", 0) == true, "关着：一级武器能用")
ok(req[5] == 5, "关着：难度 5 要 5 级")
ok(ProgressionSettings.get_mission_xp_gain() == 500, "关着：经验照常")

HellBoxOptions.xp_freeze = true
frame()
ok(ProgressionSettings.can_use("lmg", "primary_weapon", 0) == true, "开着：等级不够的武器能用")
ok(ProgressionSettings.can_use("whatever", "perks", 0) == true, "开着：天赋能用")
ok(ProgressionSettings._hb_orig_can_use("lmg", "primary_weapon", 0) == false, "原版判断留着（潜兵页用）")
for i = 1, 5 do ok(req[i] == 1, "开着：难度 " .. i .. " 要求 1 级") end
ok(ProgressionSettings.get_mission_xp_gain() == 0, "开着：经验 0")
ok(DifficultySettings.required_level_per_planet_difficulty == req, "没换表（原地改）")

frame(); frame()
local wrapped = ProgressionSettings.can_use
frame()
ok(ProgressionSettings.can_use == wrapped, "每帧不重复包")

HellBoxOptions.xp_freeze = false
frame()
ok(ProgressionSettings.can_use("lmg", "primary_weapon", 0) == false, "再关：等级不够的武器又不能用")
for i = 1, 5 do ok(req[i] == i, "再关：难度 " .. i .. " 恢复 " .. i .. " 级") end

print(string.format("================ 经验冻结检查：PASS=%d FAIL=%d ================", pass, fail))
os.exit(fail == 0 and 0 or 1)
