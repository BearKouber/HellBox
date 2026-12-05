-- 离线校验：hellbox_alive.lua（2026-12-04 批次 0d：对局中途 HellBox 闪退 / 关掉，这一局照开着时的配置打完，回飞船才算关）
-- 用法：luajit.exe tools/hellbox_alive_check.lua（在仓库根目录跑，不碰游戏、不读写磁盘：心跳文件在内存里）
local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. tostring(msg))
	end
end

-- 假环境
local SIM_TIME = 10.0
local WALL = 1000000
local beat = nil -- 心跳文件内容：nil = 没有文件
local logs = {}
Application = { time_since_launch = function() return SIM_TIME end }
HellBoxLog = function(tag, msg) logs[#logs + 1] = tostring(tag) .. ":" .. tostring(msg) end
local real_getenv, real_open, real_time = os.getenv, io.open, os.time
os.getenv = function(k)
	if k == "APPDATA" then return "MEM_ALIVE" end
	return nil
end
io.open = function(path, mode)
	if type(path) == "string" and path:find("MEM_ALIVE", 1, true) then
		if mode == "rb" and beat ~= nil then
			return { read = function() return beat end, close = function() return true end }
		end
		return nil
	end
	return real_open(path, mode)
end
os.time = function() return WALL end

local SM = { current_state_name = "menu", state = {} }
SM.get_current_state_name = function() return SM.current_state_name end
SM.get_current_state = function() return SM.state end
Boot = { state_machine = SM }

local f = assert(real_open("mod/src/hellbox_alive.lua", "rb"))
local src = f:read("*a")
f:close()
check(not src:match("\nreturn[%s%(]") and not src:match("^return[%s%(]"), "no top-level return in hellbox_alive.lua")
assert(loadstring(src, "@mod/src/hellbox_alive.lua"))()
local A = HellBoxAlive

local function step(dt)
	SIM_TIME = SIM_TIME + (dt or 1.1)
	WALL = WALL + math.floor(dt or 1.1)
end
local function go(name, new_state)
	SM.current_state_name = name
	if new_state then
		SM.state = {}
	end
end
local function on_beat() beat = tostring(WALL) end
local function stale_beat() beat = tostring(WALL - 60) end
local function has_log(sub)
	for _, l in ipairs(logs) do
		if l:find(sub, 1, true) then return true end
	end
	return false
end

-- A：飞船上 = 心跳本身（开 / 关 / 写 0 / 没文件 / 过期）
go("menu")
on_beat()
check(A.on() == true and A.off() == false and A.live() == true, "A1 ship: heartbeat fresh -> on")
step()
beat = "0"
check(A.on() == false and A.live_off() == true, "A2 ship: HellBox closed normally (0) -> off right away")
step()
on_beat()
check(A.on() == true, "A3 ship: reopened -> on")
step()
beat = nil
check(A.on() == false, "A4 ship: no file -> off")
step()
on_beat()
A.on()
step(0.3)
beat = "0"
check(A.on() == true, "A5: cached within 1 s (checked at most once a second)")
step()
check(A.on() == false, "A5: after 1 s sees it closed")

-- B：开局开着，中途闪退（心跳过期）-> 这一局照开着；结算 / 过场也算；回飞船才关
on_beat()
step()
go("game", true)
step()
check(A.on() == true and A.held() == false, "B1: round starts with HellBox on")
stale_beat()
step()
check(A.on() == true and A.off() == false, "B2: heartbeat expired mid-round -> still on for this round")
check(A.live() == false and A.live_off() == true and A.held() == true, "B2: live() reports the real heartbeat (off), held() true")
check(has_log("这一局照开着时的配置打完"), "B2: logs the mid-round close")
step(30)
check(A.on() == true, "B3: 30 s later still on")
go("mission_end")
step()
check(A.on() == true, "B4: results screen still on")
go("transition")
step()
check(A.on() == true, "B5: transition still on")
go("menu")
step()
check(A.on() == false and A.held() == false, "B6: back on ship -> off")
check(has_log("回到飞船"), "B6: logs that the round ended with HellBox closed")

-- C：主动关（写 0）也一样
on_beat()
step()
go("game", true)
step()
check(A.on() == true, "C0: round starts with HellBox on")
beat = "0"
step()
check(A.on() == true and A.held() == true, "C1: closed normally mid-round -> still on for this round")
go("menu")
step()
check(A.on() == false, "C2: ship -> off")

-- D：开局时就关着 -> 这一局按原版；中途打开 -> 开；再关 -> 这一局照开着
beat = nil
step()
go("game", true)
step()
check(A.on() == false, "D1: round started with HellBox off -> off")
step(20)
check(A.on() == false, "D1: stays off")
on_beat()
step()
check(A.on() == true, "D2: opened mid-round -> on")
stale_beat()
step()
check(A.on() == true and A.held() == true, "D3: closed again mid-round -> still on (was on during this round)")
go("menu")
step()
check(A.on() == false, "D4: ship -> off")

-- E：不回飞船直接进下一关（新的关卡 state）-> 新的一局按开局那一刻
on_beat()
step()
go("game", true)
step()
check(A.on() == true, "E0: round 1 starts on")
stale_beat()
step()
check(A.on() == true, "E1: round 1 held after crash")
go("game", true)
step()
check(A.on() == false, "E2: next level without ship, HellBox still closed -> off")

-- F：Boot 拿不到（启动早期 / 离线）-> 只看心跳
Boot = nil
on_beat()
step()
check(A.on() == true, "F1: no Boot, fresh heartbeat -> on")
beat = "0"
step()
check(A.on() == false, "F2: no Boot, closed -> off (no round to hold)")
Boot = { state_machine = SM }

-- G：心跳时间在将来（电脑时间被调过）超过 15 秒也算过期；15 秒内算开着
go("menu")
beat = tostring(WALL + 10)
step()
check(A.on() == true, "G1: timestamp 10 s ahead -> on")
beat = tostring(WALL + 40)
step()
check(A.on() == false, "G2: timestamp 40 s ahead -> off")

os.getenv, io.open, os.time = real_getenv, real_open, real_time
print(string.format("HELLBOX_ALIVE_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
