-- 离线基准：热路径包装的单次开销（LuaJIT 2.0 + jit.off()，与 HD1 win32 一致的纯解释器成本模型）
-- 用法（仓库根目录）：
--   luajit.exe tools/hook_overhead_bench.lua [旧版目录]
--   旧版目录：放 HEAD 版本 mod/src 文件的目录（如 git show HEAD:mod/src/xxx.lua > old/xxx.lua），给了就对比「改前 / 改后」，
--             不给就只测当前版本（未缓存路径 vs 帧缓存路径）。
-- 真实模块（各自装进独立沙盒 _G，互不串）：hellbox_alive / hellbox_room_gate / hellbox_bus / custom_modifiers / hellbox_hop。
-- 结构复刻（原代码依赖引擎对象，离线跑不起来，按源码结构 1:1 复刻调用链）：name_font 画字包装、敌军移速总线、netplay 常驻钩子。
-- 不碰游戏、不读写磁盘（心跳文件在内存里）。
if jit and jit.off then
	jit.off()
	jit.flush()
end

local OLD_DIR = arg and arg[1]
local CALLS_PER_FRAME = 200 -- 每帧同一开关查询的次数（画字 / param / C.on 量级）
local FRAMES = 2000

local clock = os.clock
local real_open = io.open

local function bench(label, n, fn)
	fn(64) -- 预热
	local best = math.huge
	for _ = 1, 3 do
		collectgarbage()
		local t0 = clock()
		fn(n)
		local dt = clock() - t0
		if dt < best then best = dt end
	end
	return best / n * 1e6 -- µs / 次
end

local rows = {}
local function row(name, before, after, note)
	rows[#rows + 1] = { name, before, after, note or "" }
end

-- ------------------------------------------------------------------ 沙盒：每个版本一套独立 _G
local SIM_T = 100.0
local function make_env()
	local env = {}
	setmetatable(env, { __index = _G })
	env._G = env
	env.Application = { time_since_launch = function() return SIM_T end } -- C API 替身
	env.HellBoxLog = function() end
	local SM = { name = "game", state = { provinggrounds_seed = 0 } }
	SM.get_current_state_name = function(self) return SM.name end
	SM.get_current_state = function(self) return SM.state end
	env.Boot = { state_machine = SM }
	env.HellBoxNetPlayState = { active = false }
	env.StatusTemplateSettings = {}
	env.WorldManager = { update = function(self, dt) end }
	env.Network = { peer_id = function() return "me" end }
	env.NetworkGlobal = { lobby = nil }
	env.Managers = {}
	return env
end

-- 心跳文件在内存里：HellBox 开着
local real_getenv = os.getenv
os.getenv = function(k)
	if k == "APPDATA" then return "MEM_BENCH" end
	return real_getenv(k)
end
io.open = function(path, mode)
	if type(path) == "string" and path:find("MEM_BENCH", 1, true) then
		if path:find("alive", 1, true) and (mode or "r"):find("r") then
			local beat = tostring(os.time())
			return { read = function() return beat end, close = function() return true end, lines = function() return function() return nil end end }
		end
		return nil
	end
	return real_open(path, mode)
end

local function load_into(env, path)
	local f = real_open(path, "rb")
	if not f then return false, "missing " .. path end
	local src = f:read("*a")
	f:close()
	-- hop 的编译期默认值占位：按游戏里打好的包填一份（长文字 / 连续装填开着）
	src = src:gsub('"@HELLBOX_HOP@"', '{ long_text = "1", bolt_reload = "1" }', 1)
	local chunk, err = loadstring(src, "@" .. path)
	if not chunk then return false, err end
	setfenv(chunk, env)
	return pcall(chunk)
end

local MODS = { "hellbox_alive.lua", "hellbox_room_gate.lua", "hellbox_bus.lua", "custom_modifiers.lua", "hellbox_hop.lua" }

local function build(dir)
	local env = make_env()
	local status = {}
	for _, m in ipairs(MODS) do
		local ok, err = load_into(env, dir .. "/" .. m)
		status[m] = ok and "ok" or tostring(err)
	end
	-- 「每帧」：WorldManager.update 一次（新版在这里自增 HellBoxFrame.n），然后同一帧里重复查询
	env.tick = function()
		SIM_T = SIM_T + 0.008
		pcall(env.WorldManager.update, env.WorldManager, 0.008)
	end
	return env, status
end

local function frame_loop(env, n, q)
	local frames = math.max(1, math.floor(n / CALLS_PER_FRAME))
	for _ = 1, frames do
		env.tick()
		for _ = 1, CALLS_PER_FRAME do q() end
	end
end

local function measure_env(env)
	local out = {}
	local N = CALLS_PER_FRAME * FRAMES
	local A, CM, HOP = env.HellBoxAlive, env.CustomModifiersMod, env.HellBoxHop
	-- 先跑几帧让 alive / hop 进入稳态
	for _ = 1, 5 do env.tick() end
	if type(A) == "table" and type(A.on) == "function" then
		out.alive = bench("alive.on", N, function(n) frame_loop(env, n, A.on) end)
	end
	if type(CM) == "table" then
		if type(CM.apply_mods) == "function" then pcall(CM.apply_mods, "shark_sec=2") end
		local is_off = CM.is_off
		if type(is_off) == "function" then
			out.is_off = bench("is_off", N, function(n) frame_loop(env, n, is_off) end)
		end
		if type(CM.param) == "function" then
			local p = CM.param
			local q = function() return p("shark_sec", 0) end
			out.param = bench("param", N, function(n) frame_loop(env, n, q) end)
		end
	end
	if type(HOP) == "table" and type(HOP.config) == "table" then
		local cfg = HOP.config
		local q = function() return cfg.long_text == "1" end
		out.hop = bench("hop", N, function(n) frame_loop(env, n, q) end)
	end
	return out
end

-- ------------------------------------------------------------------ 1) 真实模块：改前 / 改后
local new_env, new_st = build("mod/src")
local new_r = measure_env(new_env)
-- 帧号恒为 0 = 新版不缓存路径（≈ 旧逻辑 + 一次比较），没给旧版目录时当「改前」参照
local nocache_env = build("mod/src")
nocache_env.tick = function() SIM_T = SIM_T + 0.008; if nocache_env.HellBoxFrame then nocache_env.HellBoxFrame.n = 0 end end
local nocache_r = measure_env(nocache_env)
local old_r, old_st = nil, nil
if OLD_DIR then
	local old_env
	old_env, old_st = build(OLD_DIR)
	old_r = measure_env(old_env)
end

for _, m in ipairs(MODS) do
	if new_st[m] ~= "ok" then print("WARN 新版 " .. m .. " 加载：" .. new_st[m]) end
	if old_st and old_st[m] ~= "ok" then print("WARN 旧版 " .. m .. " 加载：" .. old_st[m]) end
end

local function add_real(key, name)
	if old_r and old_r[key] then
		row(name, old_r[key], new_r[key], "HEAD → 当前（真实模块）")
	else -- 旧版没导出这个函数（如 is_off 以前是局部函数）：用新版「帧号恒 0 = 不缓存」路径当参照
		row(name, nocache_r[key], new_r[key], "不缓存 → 帧缓存（真实模块）")
	end
end
add_real("is_off", "custom_modifiers is_off()")
add_real("param", "custom_modifiers param('shark_sec')")
add_real("alive", "HellBoxAlive.on()")
add_real("hop", "HellBoxHop.config.long_text")

-- ------------------------------------------------------------------ 2) 结构复刻：name_font HdGui 画字包装
do
	local F = { n = 1 }
	local hop_cfg_proxy = setmetatable({}, { __index = function(_, k)
		-- 旧：每次读键都问一次 alive.off()（用未缓存的真实 alive）
		if nocache_env.HellBoxAlive.off() then return "0" end
		return k == "long_text" and "1" or nil
	end })
	local DATA = { glyphs = true }
	local function orig_text(self, text, font, size, material, pos, layer, color, a8, a9) return text end
	local gui_ok = setmetatable({}, { __mode = "k" })
	-- 旧：on() 每次走代理表 + alive；包装 function(self, ...) → args = {...}，select('#')，unpack
	local function on_old() return type(DATA) == "table" and hop_cfg_proxy.long_text == "1" end
	local function old_wrap(self, ...)
		if not on_old() then return orig_text(self, ...) end
		local args = { ... }
		local n = select("#", ...)
		if type(args[2]) == "string" then args[2] = "font_cn" end
		local ok, r = pcall(orig_text, self, unpack(args, 1, n))
		return r
	end
	-- 新：on() 帧缓存（普通表快照），定参 a1..a9，局部变量换字体，pcall 前置快速路径
	local snap = { long_text = "1" }
	local on_frame, on_val = -1, false
	local function on_new()
		local fn = F.n
		if fn > 0 and on_frame == fn then return on_val end
		on_frame = fn
		on_val = type(DATA) == "table" and snap.long_text == "1"
		return on_val
	end
	local function new_wrap(self, a1, a2, a3, a4, a5, a6, a7, a8, a9)
		local cached = on_new()
		if not cached then return orig_text(self, a1, a2, a3, a4, a5, a6, a7, a8, a9) end
		if type(a2) == "string" then a2 = "font_cn" end
		if gui_ok[self] == true then return orig_text(self, a1, a2, a3, a4, a5, a6, a7, a8, a9) end
		local ok, r = pcall(orig_text, self, a1, a2, a3, a4, a5, a6, a7, a8, a9)
		if ok then gui_ok[self] = true end
		return r
	end
	local gui = {}
	local N = 400000
	local b = bench("nf_old", N, function(n) for i = 1, n do old_wrap(gui, "文字", "font", 16, "mat", 1, 2, 3) end end)
	local a = bench("nf_new", N, function(n) for i = 1, n do if i % CALLS_PER_FRAME == 0 then F.n = F.n + 1 end new_wrap(gui, "文字", "font", 16, "mat", 1, 2, 3) end end)
	row("name_font HdGui 画字包装（每次画字）", b, a, "结构复刻")
end

-- ------------------------------------------------------------------ 3) 结构复刻：敌军移速总线（150 敌 × 8 贡献者，2 个生效）
do
	local ENEMIES, CONTRIB, ACTIVE = 150, 8, 2
	local units, states = {}, {}
	for i = 1, ENEMIES do units[i] = { id = i }; states[i] = {} end
	local items = {}
	for c = 1, CONTRIB do
		local on = c <= ACTIVE
		items[c] = {
			active = function() return on end,
			fn = function(state, unit) return 1.1 end,
		}
	end
	local function unit_alive(u) return u ~= nil end
	local function owned(u) return true end
	-- 旧：每帧逐敌 × 逐贡献者 active_fn + pcall，每帧建 restore 闭包
	local function old_frame()
		local restore = function(ok, ...) return ... end
		for i = 1, ENEMIES do
			local u = units[i]
			if unit_alive(u) and owned(u) then
				local m = 1
				for c = 1, CONTRIB do
					local it = items[c]
					if it.active() then
						local ok, v = pcall(it.fn, states[i], u)
						if ok and type(v) == "number" then m = m * v end
					end
				end
				states[i].mult = m
			end
		end
		restore(true)
	end
	-- 新：每帧筛一次生效贡献者；逐敌按 state 缓存，0.25 秒（≈30 帧）重算一次
	local act, act_n = {}, 0
	local cache = setmetatable({}, { __mode = "k" })
	local now = 0
	local function new_frame()
		now = now + 0.008
		act_n = 0
		for c = 1, CONTRIB do
			local it = items[c]
			if it.active() then act_n = act_n + 1; act[act_n] = it end
		end
		if act_n == 0 then return end
		for i = 1, ENEMIES do
			local u, st = units[i], states[i]
			local e = cache[st]
			if e and now - e.t < 0.25 then
				st.mult = e.m
			elseif unit_alive(u) and owned(u) then
				local m = 1
				for k = 1, act_n do
					local ok, v = pcall(act[k].fn, st, u)
					if ok and type(v) == "number" then m = m * v end
				end
				if e then e.m, e.t = m, now else cache[st] = { m = m, t = now } end
				st.mult = m
			end
		end
	end
	local F2 = 3000
	local b = bench("spd_old", F2, function(n) for _ = 1, n do old_frame() end end)
	local a = bench("spd_new", F2, function(n) for _ = 1, n do new_frame() end end)
	row("敌军移速总线（每帧，150 敌）", b, a, "结构复刻")
end

-- ------------------------------------------------------------------ 4) 结构复刻：netplay 常驻钩子（非回放时）
do
	local R = { active = false }
	local function orig_owned(u) return true end
	local hooked = function(u, a2) -- 旧：加载即常驻包装，每次判断 R.active
		if R.active then return true end
		return orig_owned(u, a2)
	end
	local EA_old = { owned = hooked }
	local EA_new = { owned = orig_owned } -- 新：非回放时就是原函数
	local N = 1000000
	local b = bench("np_old", N, function(n) local f = EA_old for i = 1, n do f.owned(i) end end)
	local a = bench("np_new", N, function(n) local f = EA_new for i = 1, n do f.owned(i) end end)
	row("EntityAux.owned（非回放，每次调用）", b, a, "结构复刻")
end

-- ------------------------------------------------------------------ 输出
print(string.format("jit: %s   每帧同一查询 %d 次", (jit and jit.status and tostring((jit.status()))) or "n/a", CALLS_PER_FRAME))
print(string.format("%-40s %12s %12s %8s  %s", "项目", "改前 µs", "改后 µs", "倍数", "说明"))
for _, r in ipairs(rows) do
	local b, a = r[2], r[3]
	local ratio = (b and a and a > 0) and string.format("%.1fx", b / a) or "-"
	print(string.format("%-40s %12s %12s %8s  %s", r[1],
		b and string.format("%.4f", b) or "n/a", a and string.format("%.4f", a) or "n/a", ratio, r[4]))
end
io.open, os.getenv = real_open, real_getenv
