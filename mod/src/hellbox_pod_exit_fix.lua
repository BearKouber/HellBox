-- [hellbox pod exit fix] 飞船出舱防卡（2026-12-02，来自 半糖（HalfSugar）的 HelldiversOptimization「飞船出舱防卡」，
--   原文件 bridge/pod_exit.lua；用户要求只移植这一项，他那个包里的其他功能不加）。
-- 由 build.py 追加到 character_state_machine 末尾，位于 hellbox_seat_exit_fix.lua 之后。
--
-- 原版毛病（开不开 MOD 都会卡，用户 2026-12-02 实测两人同时卡在舱门口，只能原地转、不能走，按 E 有提示没反应）：
--   飞船上从出发舱出来时，CharacterStateSeated.update 要等角色显示那一半（EntityAux.state(unit, "character")）
--   的出舱动画收尾（handle_seated 把 seat_info 清成 nil）才切回 Idle；那一半偶尔不再推进，seat_info 一直留着，
--   角色就永远停在「坐着」里。半糖在 2026-12-02 抓到现场，用原版字节码离线复现过。
-- 修法（照搬半糖，逻辑不改）：
--   1. CharacterComponent.command_master 收到 exit_seat 时，只认「本机、活着、在飞船（menu 状态）、坐的是出发舱
--      （seat 名 drop_pod、mover_must_fit=false）、出舱点数值正常、显示那一半就是这个舱」的那一次，记下来。
--   2. CharacterStateSeated.update 每帧数时间：超过出舱动画时长（exit_time）+ 3 秒显示那一半还没收尾，
--      就把剩余动画时间设成 0、调一次原版 handle_seated 让它自己收尾；收尾后清掉遗留的「出舱被挡」搜索状态，
--      剩下交给原版（原版自己切回 Idle）。任何条件对不上（换了状态、离开飞船、死了、换了舱…）就放弃，不动原版。
-- 开关：HellBoxOptions.pod_exit_fix（功能页 → Bug 修复，options.txt 热生效）；关着时两个挂钩直接走原版。
do
	local G = HellBoxPodExitFix or {}

	HellBoxPodExitFix = G
	G.pending = G.pending or setmetatable({}, { __mode = "k" })

	local pending = G.pending

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "pod_exit_fix", tostring(msg))
		end
	end

	local function enabled()
		local opts = rawget(_G, "HellBoxOptions")

		return type(opts) == "table" and opts.pod_exit_fix == true
	end

	local function menu()
		local boot = rawget(_G, "Boot")
		local machine = type(boot) == "table" and boot.state_machine

		return machine and machine.current_state_name == "menu" and machine.state or nil
	end

	local function finite(n)
		return type(n) == "number" and n == n and n > -math.huge and n < math.huge
	end

	local function local_alive(unit)
		if not Unit.alive(unit) or not EntityAux.owned(unit) then
			return false
		end

		local health = EntityAux.state(unit, "health")

		return health and health.is_dead == false and not health.is_downed
	end

	local function wrap_command_master(native)
		return function(self, unit, context, command, data, ...)
			if not enabled() then
				return native(self, unit, context, command, data, ...)
			end

			local state = context and context.state
			local record

			if state and (command == "enter_seat" or (command == "exit_seat" and state.current_seat_unit ~= nil)) then
				pending[state] = nil
			end

			if command == "exit_seat" and state and type(data) == "table"
					and menu() and local_alive(unit) and state.current_seat_unit
					and data.seat_unit == state.current_seat_unit and data.seat_index == state.current_seat_index
					and Unit.alive(data.seat_unit) and state.current_state == CharacterStateSeated and not state.new_state then
				local settings = SeatComponent.get_seat_settings(data.seat_unit, data.seat_index)
				local display = EntityAux.state(unit, "character")
				local position = data.exit_position

				if settings and settings.name == "drop_pod" and settings.mover_must_fit == false
						and finite(settings.exit_time) and settings.exit_time > 0 and settings.exit_time <= 10
						and position and finite(position.x) and finite(position.y) and finite(position.z)
						and display and (display.seat_info == nil or display.seat_info == settings)
						and (display.current_seat_unit == nil or display.current_seat_unit == data.seat_unit) then
					record = {
						scene = menu(),
						display = display,
						settings = settings,
						unit = unit,
						pod = data.seat_unit,
						elapsed = 0,
						timeout = settings.exit_time + 3
					}
				end
			end

			local function finish(...)
				if record and state.current_seat_unit == nil and state.seat_exit_position_set == true then
					pending[state] = record
				end

				return ...
			end

			return finish(native(self, unit, context, command, data, ...))
		end
	end

	local function wrap_seated_update(native)
		return function(unit, context, dt, component, ...)
			local state = context and context.state
			local record = state and pending[state]

			if record and not enabled() then
				pending[state] = nil
				record = nil
			end

			if record then
				local display = EntityAux.state(unit, "character")

				if record.unit ~= unit or not menu() or menu() ~= record.scene or not local_alive(unit)
						or state.current_state ~= CharacterStateSeated or state.new_state
						or state.current_seat_unit ~= nil or state.seat_exit_position_set ~= true
						or display ~= record.display
						or (display.current_seat_unit ~= nil and display.current_seat_unit ~= record.pod)
						or (display.seat_info ~= nil and display.seat_info ~= record.settings) then
					pending[state] = nil
				elseif finite(dt) and dt > 0 then
					record.elapsed = record.elapsed + math.min(dt, 0.25)

					if record.elapsed >= record.timeout and display.current_seat_unit == nil and display.is_seated == false
							and display.seat_info == record.settings
							and finite(display.exit_vehicle_interpolation)
							and display.mover_state and display.mover_state.position
							and finite(display.rotation_angle) then
						display.exit_vehicle_interpolation = 0
						component:handle_seated(unit, { state = display }, 0)

						if not record.logged then
							record.logged = true
							log(string.format("pod exit stalled %.1fs, finished exit animation", record.elapsed))
						end
					end

					if display.current_seat_unit == nil and display.is_seated == false
							and display.seat_info == nil and display.exit_vehicle_interpolation == nil
							and state.waiting_for_blocked_raycast_num == 0 then
						pending[state] = nil
						state.exit_seat_blocked = nil
						state.exit_blocked_exit_position = nil
						state.no_seat_unit_timer = math.max(1, dt + 1)
					end
				end
			end

			return native(unit, context, dt, component, ...)
		end
	end

	local function install()
		local cc = rawget(_G, "CharacterComponent")
		local seated = rawget(_G, "CharacterStateSeated")

		if type(cc) ~= "table" or type(cc.command_master) ~= "function" or type(cc.handle_seated) ~= "function"
				or type(seated) ~= "table" or type(seated.update) ~= "function" then
			return false
		end

		if not rawget(cc, "_hb_pod_exit_fix") then
			cc.command_master = wrap_command_master(cc.command_master)
			rawset(cc, "_hb_pod_exit_fix", true)
		end

		if not rawget(seated, "_hb_pod_exit_fix") then
			seated.update = wrap_seated_update(seated.update)
			rawset(seated, "_hb_pod_exit_fix", true)
		end

		return true
	end

	local ok_init, init_done = pcall(install)

	if not (ok_init and init_done) then
		local wm = rawget(_G, "WorldManager")

		if type(wm) == "table" and type(wm.update) == "function" and not G.waiting then
			G.waiting = true

			local orig_update = wm.update

			wm.update = function(self, ...)
				if G.waiting then
					local ok, done = pcall(install)

					if ok and done then
						G.waiting = false
					end
				end

				return orig_update(self, ...)
			end
		end
	end
end
