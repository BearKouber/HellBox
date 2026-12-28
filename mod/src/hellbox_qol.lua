-- HellBox own hooks. Settings are compiled from the desktop configuration.
-- 2026-11-21 HD1-038（用户定）：来自 QoL Mod 的六项（手柄改键保护、禁用求救信标、显示延迟数字、军械库降级退点、过场加速、
--   暂停星球进度）删了：QoL 作者希望各自独立、能一起装，想用就装正版 QoL（HellBox 能和它共存）。
-- 2026-11-14 V0.91 用户要求所有开关热生效：装 MOD 时编进来的只是初始值；游戏每秒读 HellBox 写的
--   %APPDATA%/Arrowhead/Helldivers/hellbox/options.txt（HBOPT1，一行一个 键=值），读到就改 cfg。
--   所有挂钩一直装着，每次用的时候看开关（关着就照原版走）。带箱子上车也在这个文件里（carry=true/false，
--   carry_vehicle.lua 看全局 HellBoxCarryOn）。
do
    local cfg = "@HELLBOX_OPTIONS@"
    local DEV_BUILD = "@HELLBOX_DEV_BUILD@" == "1"
    HellBoxOptions = cfg
    if HellBoxCarryOn == nil then HellBoxCarryOn = true end

    local BOOL_KEYS = {refresh = true, voice = true, drop = true, noslide = true,
                       dh_ping = true, dh_hidden = true, dh_friends = true, dh_qol_fix = true,  -- 2026-11-21 Dive Harder 四项（hellbox_dh.lua）
                       supply = true, hide_samples = true, ime_fix = true,
                       speed = true,  -- 2026-11-23 过场加速回来（借鉴 QoL Mod）
                       strat_nostep = true,  -- 2026-11-26 战备输入优化
                       spawn_inside = true,  -- 2026-11-26 出生地优化（刷怪和复活不出图）
                       seat_exit_fix = true,  -- 2026-11-30 下车防穿地（hellbox_seat_exit_fix.lua）
                       pod_exit_fix = true,  -- 2026-12-02 飞船出舱防卡（hellbox_pod_exit_fix.lua，HalfSugar）
                       xp_freeze = true,  -- 2026-11-25 经验冻结（profile_tool.lua）
                       commend_friends = true,  -- 2026-11-30 热切换：好友点赞（profile_tool.lua）
                       eight_players = true,  -- 2026-11-30 热切换：13 人房间（hellbox_8p.lua）
                       cursor_on = true,  -- 2026-11-30 热切换：软光标指针改色（cursor_color.lua）
                       cursor_outline = true,
                       block_join = true,  -- 2026-12-03 Steam 屏蔽：拒接加入（hellbox_block.lua）
                       block_hide_rooms = true,  -- 2026-12-03 Steam 屏蔽：选房隐藏（hellbox_block.lua）
                       allow_plain_join = true}  -- 2026-12-28 全数据版隐藏开关：关闭无 MOD 玩家进房检测（公开版编译态锁死 false）
    -- 2026-11-19 补给热键 / 样本描边（Lhgrzr）、输入法防闪退（HalfSugar）
    local ACTION_OK = {reload = true, switch_weapon = true, [""] = true}
    local DROP_KEY_OK = {x = true, z = true, c = true, b = true, h = true, t = true}
    -- 补给热键可选的键：主键盘 4～9（原版键盘只用了 1～3；小键盘是另外的键名，不受影响）
    local SUPPLY_KEY_OK = {["4"] = true, ["5"] = true, ["6"] = true, ["7"] = true, ["8"] = true, ["9"] = true}
    local DROP_FIRST_OK = {weapon = true, backpack = true, [""] = true}
    local FRONT_OK = {[""] = true, ["1"] = true, home = true, se1 = true, se2 = true, se3 = true}
    local GENOCIDE_OK = {[""] = true, ["0"] = true, ["33"] = true, ["66"] = true, ["100"] = true}

    -- 2026-11-30：raw 存真实配置，HellBoxAlive.off() 时把对外暴露的 HellBoxOptions / HellBoxCarryOn 全置关（退回原版）
    local raw = {}
    for k, v in pairs(cfg) do raw[k] = v end
    if not DEV_BUILD then
        cfg.allow_plain_join = false
        raw.allow_plain_join = false
    end
    raw.commend_friends = false
    raw.eight_players = false
    raw.cursor_on = false
    raw.cursor_outline = false
    raw.cursor_color = ""
    raw.front_mode = ""
    raw.genocide = ""
    local raw_carry = HellBoxCarryOn

    local function sync_alive()
        local a = rawget(_G, "HellBoxAlive")
        local off = type(a) == "table" and type(a.off) == "function" and a.off() or false
        if off then
            for k in pairs(BOOL_KEYS) do cfg[k] = false end
            cfg.front_mode = ""
            cfg.genocide = ""
            cfg.cursor_color = ""
            HellBoxCarryOn = false
        else
            for k, v in pairs(raw) do cfg[k] = v end
            HellBoxCarryOn = raw_carry
        end
    end

    local function read_options()
        local appdata = os.getenv and os.getenv("APPDATA")
        local f = appdata and io and io.open and io.open(appdata .. "/Arrowhead/Helldivers/hellbox/options.txt", "rb")
        if f then
            local text = f:read("*a") or ""
            f:close()
            if text ~= cfg.options_text and text:match("^HBOPT1") then
                cfg.options_text = text
                for line in text:gmatch("[^\r\n]+") do
                    local k, v = line:match("^([%w_]+)=(.*)$")
                    if k and BOOL_KEYS[k] then
                        if k == "allow_plain_join" and not DEV_BUILD then
                            raw[k] = false
                        else
                            raw[k] = v == "true"
                        end
                    elseif k == "carry" then
                        raw_carry = v ~= "false"
                    elseif k == "action" and ACTION_OK[v] then
                        raw.action = v
                    elseif k == "drop_key" and DROP_KEY_OK[v] then
                        raw.drop_key = v
                    elseif k == "drop_first" and DROP_FIRST_OK[v] then
                        raw.drop_first = v
                    elseif k == "supply_key" and SUPPLY_KEY_OK[v] then
                        raw.supply_key = v
                    elseif k == "ping_window" and (v == "3" or v == "5" or v == "10") then
                        raw.ping_window = tonumber(v)
                    elseif k == "speed_factor" and tonumber(v) and tonumber(v) >= 2 and tonumber(v) <= 5 then
                        raw.speed_factor = math.floor(tonumber(v))
                    elseif k == "front_mode" and FRONT_OK[v] then
                        raw.front_mode = v
                    elseif k == "genocide" and GENOCIDE_OK[v] then
                        raw.genocide = v
                    elseif k == "cursor_color" then
                        raw.cursor_color = v
                    elseif k and k:match("^voice[5-8]$") and v:match("^[%w_]+$") then
                        raw[k] = v
                    end
                end
            end
        end
        sync_alive()
    end

    local actions = {
        reload = {"reload_pressed", "reload_button"},
        switch_weapon = {"switch_weapon_down"},
    }
    local navigation = {
        "left_shoulder", "right_shoulder", "left_trigger", "right_trigger",
        "select", "back", "_esc", "_back", "options", "options_mouse",
        "select_mouse", "select_mouse_down", "cross", "circle", "up", "down", "left", "right",
        "d_up", "d_down", "d_left", "d_right", "enter",
    }
    local function indexed(bindings)
        local out = {}
        for _, binding in ipairs(bindings or {}) do
            out[binding.output_name] = binding
        end
        return out
    end

    local function key_for(binding, value)
        if binding and binding.func ~= "filter" then
            local key = value or binding.key or binding.scan_code
            if key then return (binding.controller_type or "") .. ":" .. tostring(key) end
        end
    end

    local function reserve(output, binding)
        local key = key_for(binding)
        if key then
            output[key] = true
            if binding.alt_key then output[key_for(binding, binding.alt_key)] = true end
        end
    end

    -- 2026-11-16 改：以前要求「键盘和所有手柄都不冲突」才算能用——插着手柄时换弹（手柄 RB = 菜单翻页）
    -- 连键盘的 R 也一起灰掉；切换武器键盘上根本没有单独的键，玩键盘时永远是灰的。
    -- 现在每个设备分开判：哪个设备上这个键不冲突，就只听那个设备上的这个键（直接读设备，不走合并后的 input）。
    local function device_keys(action)
        local out = {}
        if not InputRebinder or not InputRebinder.keybindings then
            return out
        end
        local active_pads = {}
        if PadManager and PadManager.get_active_pads then
            for _, pad in ipairs(PadManager:get_active_pads() or {}) do
                active_pads["pad" .. pad.pad_number] = true
            end
        end
        for device, current in pairs(InputRebinder.keybindings) do
            if device == "keyboard_mouse" or active_pads[device] then
                local bindings = indexed(current)
                local reserved = {}
                for _, name in ipairs(navigation) do
                    reserve(reserved, bindings[name])
                end
                local valid, keys = true, {}
                for _, output in ipairs(actions[action] or {}) do
                    local binding = bindings[output]
                    local button = key_for(binding)
                    if button then
                        valid = valid and not reserved[button]
                            and (not binding.alt_key or not reserved[key_for(binding, binding.alt_key)])
                        keys[#keys + 1] = {binding.controller_type, binding.key or binding.scan_code}
                        if binding.alt_key then keys[#keys + 1] = {binding.controller_type, binding.alt_key} end
                    end
                end
                if valid and #keys > 0 then
                    out[#out + 1] = {device = device, keys = keys}
                end
            end
        end
        return out
    end

    function cfg.refresh_choices()
        local available = {}
        for action in pairs(actions) do
            available[action] = #device_keys(action) > 0
        end
        return available
    end

    local function raw_pressed(device, ctype, key)
        local ok, hit = pcall(function()
            if ctype == "keyboard" and Keyboard then
                local i = Keyboard.button_index(key)
                return i and Keyboard.pressed(i)
            elseif ctype == "mouse" and Mouse then
                local i = Mouse.button_index(key)
                return i and Mouse.pressed(i)
            elseif ctype == "pad" then
                local pad = rawget(_G, "Pad" .. (string.match(device, "^pad(%d)$") or ""))
                local i = pad and pad.button_index(key)
                return i and pad.pressed(i)
            end
        end)
        return ok and hit and true or false
    end

    -- 这一帧有没有在「不冲突的设备」上按下刷新键
    function cfg.refresh_pressed(action)
        for _, d in ipairs(device_keys(action)) do
            for _, k in ipairs(d.keys) do
                if raw_pressed(d.device, k[1], k[2]) then
                    return true
                end
            end
        end
        return false
    end

    -- 2026-11-13：没有「QoL 增强」总开关了，MOD 装着就按各自的开关
    -- 2026-11-23 V1.07 联机限制：这几项当客机时只在有 MOD 的房间生效（hellbox_room_gate.lua）
    -- 2026-12-03 跟随房主：drop（只跟随开/关，按键和顺序仍由客机自选）与 supply 跟随房主的 hellbox_follow
    local FOLLOWED = {drop = true, supply = true}
    local GATED = {drop = true, supply = true, spawn_inside = true}  -- 2026-11-26 出生地优化也一样
    local function enabled(key)
        if FOLLOWED[key] then
            local fl = rawget(_G, "HellBoxFollow")
            if type(fl) == "table" and type(fl.get) == "function" then
                local v, from_host = fl.get(key, cfg[key] == true)
                if from_host then
                    return v == true
                end
            end
        end
        if GATED[key] and cfg[key] then
            local gate = rawget(_G, "HellBoxRoomGate")
            return not (type(gate) == "table" and type(gate.ok) == "function") or gate.ok()
        end
        return cfg[key]
    end

    local hooks = {}
    local function wrap(class_name, method, callback)
        local class = rawget(_G, class_name)
        if type(class) ~= "table" or type(class[method]) ~= "function" then
            return
        end
        local key = class_name .. "." .. method
        -- 每个类只包一次（2026-11-14）：原来按"现在的函数是不是我包的"判断，别的脚本（training_loadout.lua）
        -- 再包一层后这里会以为没包上，每 0.5 秒又包一层，越叠越多（比如加速被乘好几次）。
        if hooks[key] == class then return end
        local original = class[method]
        class[method] = function(...) return callback(original, ...) end
        hooks[key] = class
    end

    local function install_hooks()
        -- 2026-11-19 出发倒计时闪退保护（用户实测：出关回飞船、进舱门就闪退，崩溃报告 state_menu.lua update_client
        --   「bad argument #1 to 'min' (number expected, got nil)」）。原版只在 menu_state 刚变成倒计时那一帧给
        --   predicted_countdown_timer 设初值（30），选装备阶段设 20；这台电脑在倒计时 / 选装备进行中从房主那条路切到客机这条路
        --   （或刚进来时状态就已经是倒计时）就跳过了那一帧，空值传进 math.min / math.max 直接报错退出。
        --   这里只在它是空的时候补上原版那两个初值，别的不动。
        do
            wrap("StateMenu", "update_client", function(original, self, dt, ...)
                pcall(function()
                    if type(self.predicted_countdown_timer) ~= "number" then
                        if self.menu_state == self.MENU_STATE_COUNTDOWN then
                            self.predicted_countdown_timer = type(self.countdown_timer) == "number" and self.countdown_timer or 30
                        elseif self.menu_state == self.MENU_STATE_LOADOUT then
                            self.predicted_countdown_timer = 20
                        end
                    end
                end)
                return original(self, dt, ...)
            end)
        end

        do
            -- 快捷语音：键鼠按 F5～F8；手柄长按十字键 上 / 下 / 左 / 右（对应 F5 / F6 / F7 / F8）。
            -- 原版手柄十字键一按下就喊 是 / 否 / 留守 / 移动。这里改成松手时再决定：
            --   按住不到 HOLD 秒就松开 = 原版那句（只是从"按下时"挪到"松开时"）；按满 HOLD 秒 = 喊这里设的语音，松开后不再喊原版那句。
            local HOLD = 0.45
            local dpad = {
                {"communication_yes", "d_up", 5}, {"communication_no", "d_down", 6},
                {"communication_stay", "d_left", 7}, {"communication_move", "d_right", 8},
            }
            local holding = {} -- unit -> {event = 原版那句, button = 十字键, slot = 5~8, t0 = 按下时刻, fired = 是否已喊}

            local function now()
                return Application.time_since_launch()
            end

            local function say(unit, event, ignore_animation)
                EntityAux.queue_command_master(unit, "customization", "communication_event",
                    TempTableFactory:get_map("event", event, "ignore_animation", ignore_animation))
            end

            local function pad_of(unit)
                local current = Boot.state_machine:get_current_state()
                if not current or current.paused or current.text_chat and current.text_chat.active then
                    return nil
                end
                for _, player in pairs(current.players or {}) do
                    if player.player_go and player.player_go:exists() and player.player_go:get("avatar_unit") == unit then
                        return player.pad_number
                    end
                end
            end

            local function held(pad, button)
                local controller = PadManager:get_pad(pad)
                if not controller or not controller.button_index or not controller.button then
                    return false
                end
                local ok, value = pcall(function() return controller.button(controller.button_index(button)) end)
                return ok and type(value) == "number" and value > 0.5
            end

            -- 2026-11-16 V0.95 丢战备（用户要求：原版没有把支援武器 / 背包丢地上的操作）。
            -- 用游戏自己的指令 inventory drop（人死时掉东西、捡新武器换下旧的都是它），丢下的东西全队同步、谁都能捡。
            -- 顺序：手里拿着支援武器 → 丢它；不然有背包 → 丢背包；再不然丢背着的支援武器。
            -- 键盘：按选的键（X/Z/C/B/H/T，原版都没用；被玩家改键占了就不响应）。
            -- 手柄：没有空键，按住交互键（一般是 A）满 DROP_HOLD 秒。按下那一刻身边有能交互的东西就不算；
            --   只在站着 / 走 / 跑 / 瞄准时数（这几个状态才走到这里），倒地、搬箱子、坐车、正在交互都不触发，
            --   中途换了状态（比如开始救人）这次长按作废，松手重来。
            local DROP_HOLD = 0.6
            local DROP_STATES = {CharacterStateIdle = true, CharacterStateWalk = true, CharacterStateAim = true,
                                 CharacterStateAimWalk = true, CharacterStateSprint = true}
            local drop_hold = {} -- unit -> {t0 = 按下时刻, last = 上次看到按着, blocked = 这次不算, fired = 已丢}

            local function drop_now(unit, data)
                local inv = data.state.inventory_state
                if not inv then return false end
                local cur, sup, bp = inv.current_weapon, inv.support_weapon, inv.backpack
                local what
                -- 2026-11-19 发行抢先版 用户要求：能选先丢武器（weapon）还是先丢背包（backpack）；空 = 原来的看手上
                local first = cfg.drop_first
                local has_sup, has_bp = sup and Unit.alive(sup), bp and Unit.alive(bp)
                if first == "weapon" and (has_sup or has_bp) then
                    what = has_sup and "support_weapon" or "backpack"
                elseif first == "backpack" and (has_sup or has_bp) then
                    what = has_bp and "backpack" or "support_weapon"
                elseif sup and cur == sup and Unit.alive(sup) then
                    what = "support_weapon"
                elseif bp and Unit.alive(bp) then
                    what = "backpack"
                elseif sup and Unit.alive(sup) then
                    what = "support_weapon"
                end
                if not what then return false end
                EntityAux.queue_command_master(unit, "inventory", "drop", what)
                return true
            end

            local function keyboard_free(key)
                local binds = InputRebinder and InputRebinder.keybindings and InputRebinder.keybindings.keyboard_mouse
                for _, b in ipairs(binds or {}) do
                    if b.func ~= "filter" and b.controller_type == "keyboard" and (b.key == key or b.alt_key == key) then
                        return false
                    end
                end
                return true
            end

            local function interact_button(pad)
                local binds = InputRebinder and InputRebinder.keybindings and InputRebinder.keybindings["pad" .. tostring(pad)]
                for _, b in ipairs(binds or {}) do
                    if b.output_name == "interact" and b.key then return b.key end
                end
                return "a"
            end

            local function drop_tick(unit, data, pad)
                local st = data.state
                local name = st.current_state and st.current_state.name
                if not DROP_STATES[name] or st.current_carry_unit or (st.health_state and st.health_state.is_downed) then
                    drop_hold[unit] = nil
                    return
                end
                if pad == KEYBOARD_MOUSE_PAD_NUMBER then
                    drop_hold[unit] = nil
                    local key = cfg.drop_key or "x"
                    if Window.has_focus() then
                        local i = Keyboard.button_index(key)
                        if i and Keyboard.pressed(i) and keyboard_free(key) then
                            drop_now(unit, data)
                        end
                    end
                    return
                end
                if not held(pad, interact_button(pad)) then
                    drop_hold[unit] = nil
                    return
                end
                local t = now()
                local h = drop_hold[unit]
                if not h or t - h.last > 0.15 then
                    -- 这一帧才按下（input.interact）才算新的一次；按着从别的状态回来的不算
                    local near = st.interactor_state and Unit.alive(st.interactor_state.interactable_unit)
                    h = {t0 = t, blocked = not st.input.interact or near or false, fired = false}
                    drop_hold[unit] = h
                end
                h.last = t
                if not h.blocked and not h.fired and t - h.t0 >= DROP_HOLD then
                    h.fired = true
                    drop_now(unit, data)
                end
            end

            -- 2026-11-19 补给背包热键（Lhgrzr 写的 backpack_hotkey.lua，用户要求收进 HellBox，手柄加「长按换弹」）。
            -- 背着补给背包时给自己补一次弹药、背包扣一格；弹药满了 / 背包空了不扣。用的是原版"从队友背包拿补给"那两条指令
            -- （背包 backpack_used + 自己 ammo_pickup，来源填这个背包，原版就不会拿它给它自己补满）。
            -- 背包不归这台电脑管（has_component_master 不成立，比如当客机时）就什么都不做，不会出错。
            -- 键盘：按选的键（默认主键盘 5，被玩家改键占了就不响应；小键盘是另外的键名，不受影响）。
            -- 手柄：按住换弹键满 SUPPLY_HOLD 秒（换弹照常换，到时间再补给）。站着 / 走 / 跑 / 瞄准时才数，和丢支援装备一样。
            local SUPPLY_PACK = "equipment/wep_ammo_backpack_01"
            local SUPPLY_HOLD = 0.6
            local supply_hold = {} -- unit -> {t0 = 按下时刻, last = 上次看到按着, fired = 已补}

            local function supply_now(unit, st)
                local inv = st.inventory_state
                local pack = inv and inv.backpack
                if not pack or not Unit.alive(pack) or not Unit.is_a(pack, SUPPLY_PACK) then return false end
                if not EntityAux.has_component_master(pack, "ammo_backpack") then return false end
                local uses = EntityAux.state_master_interface(pack, "backpack")
                if not uses or not uses.num_uses or uses.num_uses < 1 then return false end
                if InventoryComponent.has_full_ammo(inv, true, SUPPLY_PACK) then return false end
                local function give()
                    -- 动作开始时再看一次（按下到进动作中间，队友可能拿走了最后一格）
                    if not Unit.alive(pack) or inv.backpack ~= pack then return end
                    local left = EntityAux.state_master_interface(pack, "backpack")
                    if not left or not left.num_uses or left.num_uses < 1 then return end
                    if InventoryComponent.has_full_ammo(inv, true, SUPPLY_PACK) then return end
                    EntityAux.queue_command_master(pack, "ammo_backpack", "backpack_used")
                    EntityAux.queue_command_master(unit, "inventory", "ammo_pickup", pack)
                end
                -- 2026-11-19 用户要求带原本的动作：照队友从补给背包拿弹药那一下（interactable_character_component
                -- self_service_reload）：动作和时长取背包设置 interact_info（原版 help_up、0.9 秒），收枪，进 CharacterStateInteract；
                -- 补给在动作开始时给（原版 interact_action 也是进状态第一帧就跑）。拿不到交互状态就照旧直接补。
                local is = EntityAux.state_master(unit, "interactor")
                if type(is) ~= "table" then give(); return true end
                if is.busy then return false end
                local info = LuaSettingsManager and LuaSettingsManager:get_settings_by_unit(pack)
                info = info and info.interact_info or {}
                is.interact_event = info.interact_event or "help_up"
                is.interact_time = info.interact_time or 0.9
                is.interact_direction = nil
                is.interact_holster = true
                is.interact_speed = 1
                is.interact_collision_enabled = true
                is.interact_angle = 0
                is.interact_target_state = nil
                is.interact_action = give
                EntityAux.queue_command_master(unit, "character", "interact")
                return true
            end

            local function reload_button(pad)
                local binds = InputRebinder and InputRebinder.keybindings and InputRebinder.keybindings["pad" .. tostring(pad)]
                for _, b in ipairs(binds or {}) do
                    if b.output_name == "reload_button" and b.key then return b.key end
                end
                return "right_shoulder" -- 原版默认 RB（controller_settings.lua）
            end

            local function supply_tick(unit, data, pad)
                local st = data.state
                local name = st.current_state and st.current_state.name
                if not DROP_STATES[name] or st.current_carry_unit or (st.health_state and st.health_state.is_downed) then
                    supply_hold[unit] = nil
                    return
                end
                if pad == KEYBOARD_MOUSE_PAD_NUMBER then
                    supply_hold[unit] = nil
                    local key = cfg.supply_key or "5"
                    if Window.has_focus() then
                        local i = Keyboard.button_index(key)
                        if i and Keyboard.pressed(i) and keyboard_free(key) then
                            supply_now(unit, st)
                        end
                    end
                    return
                end
                if not held(pad, reload_button(pad)) then
                    supply_hold[unit] = nil
                    return
                end
                local t = now()
                local h = supply_hold[unit]
                if not h or t - h.last > 0.15 then
                    h = {t0 = t, fired = false}
                    supply_hold[unit] = h
                end
                h.last = t
                if not h.fired and t - h.t0 >= SUPPLY_HOLD then
                    h.fired = true -- 一次长按只补一次，松手再按才补下一次
                    supply_now(unit, st)
                end
            end

            wrap("CharacterComponent", "handle_communication", function(original, self, unit, data, ignore_animation)
                if enabled("supply") then
                    local ok = pcall(function()
                        if EntityAux.owned(unit) then
                            local pad = pad_of(unit)
                            if pad == nil then
                                supply_hold[unit] = nil
                            else
                                supply_tick(unit, data, pad)
                            end
                        end
                    end)
                    if not ok then
                        cfg.supply_errors = (cfg.supply_errors or 0) + 1
                        supply_hold[unit] = nil
                    end
                else
                    supply_hold[unit] = nil
                end
                if enabled("drop") then
                    local ok = pcall(function()
                        if EntityAux.owned(unit) then
                            local pad = pad_of(unit)
                            if pad == nil then
                                drop_hold[unit] = nil
                            else
                                drop_tick(unit, data, pad)
                            end
                        end
                    end)
                    if not ok then
                        cfg.drop_errors = (cfg.drop_errors or 0) + 1
                        drop_hold[unit] = nil
                    end
                else
                    drop_hold[unit] = nil
                end
                if not enabled("voice") then
                    holding[unit] = nil
                    return original(self, unit, data, ignore_animation)
                end
                local ok, skip = pcall(function()
                    if not EntityAux.owned(unit) or not EntityAux.has_component(unit, "customization") then
                        return false
                    end
                    local pad = pad_of(unit)
                    if pad == nil then
                        holding[unit] = nil
                        return false
                    end
                    if pad == KEYBOARD_MOUSE_PAD_NUMBER then
                        if Window.has_focus() then
                            for i = 5, 8 do
                                if Keyboard.pressed(Keyboard.button_index("f" .. i)) then
                                    say(unit, cfg["voice" .. i], ignore_animation)
                                    break
                                end
                            end
                        end
                        return false
                    end
                    -- 手柄
                    local input = data.state.input
                    local h = holding[unit]
                    if h then
                        if held(pad, h.button) then
                            if not h.fired and now() - h.t0 >= HOLD then
                                h.fired = true
                                say(unit, cfg["voice" .. h.slot], ignore_animation)
                            end
                        else
                            holding[unit] = nil
                            if not h.fired then
                                say(unit, h.event, ignore_animation)
                            end
                        end
                        return true -- 按着的这段时间原版不再喊
                    end
                    for _, d in ipairs(dpad) do
                        if input[d[1]] then
                            holding[unit] = {event = d[1]:sub(15), button = d[2], slot = d[3], t0 = now()}
                            return true
                        end
                    end
                    return false
                end)
                if not ok then
                    cfg.voice_errors = (cfg.voice_errors or 0) + 1
                    holding[unit] = nil
                    skip = false
                end
                if not skip then
                    original(self, unit, data, ignore_animation)
                end
            end)
        end




        do
            -- 2026-11-23 用户要回来：过场加速（借鉴 QoL Mod 的做法，照 V1.02 那版写回来）。
            -- 和 QoL Mod 一起装也行：都是在原方法外面包一层（不换文件），QoL 自己的「按冲刺键加速结算」「跳片头」设置照常；
            --   两边都开时结算会更快一点，不会出错。
            local function speed()
                return enabled("speed") and (cfg.speed_factor or 3) or 1
            end
            -- 2026-11-19 发行抢先版修：原版 show_planet_scanning 第一行是 dt = REAL_TIME_DT or dt，传进去的 dt 被全局
            --   REAL_TIME_DT 盖掉，以前只乘传入的 dt 等于没加速（用户实测「检测威胁 / 侦测到重大威胁」动画没变快）。
            --   改成调用期间把全局 REAL_TIME_DT 也乘上倍数，调完马上改回，同一帧别处读到的还是原值。
            wrap("MenuScreenCampaignPlanet", "show_planet_scanning", function(original, self, gui, layer, alpha, dt)
                local k = speed()
                if k == 1 then
                    return original(self, gui, layer, alpha, dt)
                end
                local real = rawget(_G, "REAL_TIME_DT")
                if type(real) == "number" then
                    rawset(_G, "REAL_TIME_DT", real * k)
                end
                local ok, err = pcall(original, self, gui, layer, alpha, dt * k)
                if type(real) == "number" then
                    rawset(_G, "REAL_TIME_DT", real)
                end
                if not ok then
                    error(err, 0)
                end
            end)
            wrap("StateMissionStart", "on_enter", function(original, self, ...)
                original(self, ...)
                local k = speed()
                if k ~= 1 then
                    if self.start_timer then self.start_timer = self.start_timer / k end
                    if self.camera_move_timer then self.camera_move_timer = self.camera_move_timer / k end
                end
            end)
            for _, name in ipairs({"MissionEndStateMissionResult", "MissionEndStateMissionScore",
                    "MissionEndStateIndividualStats", "MissionEndStateExperienceDistribution",
                    "MissionEndStateTeamEfforts", "MissionEndStatePlanetCompletedScore",
                    "MissionEndStateEventCompletedScore"}) do
                wrap(name, "update", function(original, self, dt)
                    return original(self, dt * speed())
                end)
            end
            -- 开了过场加速就跳过开游戏时的片头动画（视频没法快放，只能跳）。
            -- 照 QoL Mod / HalfSugar 的做法：原版 state_cutscene.lua 的 update 里，启动参数 skip_splash 为真时
            --   等存档读完就直接进主菜单。这里只在调 update 的那一下临时把它设成真，调完马上改回，别处读不到。
            --   QoL 自己的「跳片头」设置开着时它本来就跳，这里不碍事。
            wrap("StateCutscene", "update", function(original, self, ...)
                local args = rawget(_G, "Boot") and Boot.arguments
                if not enabled("speed") or type(args) ~= "table" or args.skip_splash then
                    return original(self, ...)
                end
                local old = args.skip_splash
                args.skip_splash = true
                local ok, err = pcall(original, self, ...)
                args.skip_splash = old
                if not ok then
                    error(err, 0)
                end
            end)
        end

        do
            -- 2026-11-19 隐藏样本描边（Lhgrzr 写的 sample_highlight.lua，用户要求收进 HellBox）。
            -- 三个阵营的地面样本外面那圈发光轮廓是单独一块网格（只有一个材质 m_outline），只藏这一块：
            --   样本本身照样看得见、捡得起，侦察装备在战术地图上标样本照常。只改本机画面。
            -- 样本在生成时（setup_slave）记下来；开关改了以后每 0.5 秒对还在场上的样本补一次，不用等下一关。
            -- 组件脚本先 require 一次（Lhgrzr 原版的做法），保证关卡生成样本之前已经包上。
            if not cfg.samples_required then
                cfg.samples_required = true
                pcall(require, "lua/components/research_sample_pickup_component")
            end
            local samples = cfg.sample_units or {}
            cfg.sample_units = samples
            local function set_outline(unit, s, hidden)
                for _, index in ipairs(s.list) do
                    Unit.set_mesh_visibility(unit, index, not hidden)
                end
                s.hidden = hidden
            end
            wrap("ResearchSamplePickupComponent", "setup_slave", function(original, self, unit, ...)
                local function finish(...)
                    pcall(function()
                        local list = {}
                        for index = 0, Unit.num_meshes(unit) - 1 do
                            local mesh = Unit.mesh(unit, index)
                            if Mesh.num_materials(mesh) == 1 and Mesh.has_material(mesh, "m_outline") then
                                list[#list + 1] = index
                            end
                        end
                        if #list > 0 then
                            local s = {list = list, hidden = false}
                            samples[unit] = s
                            if enabled("hide_samples") then set_outline(unit, s, true) end
                        end
                    end)
                    return ...
                end
                return finish(original(self, unit, ...))
            end)
            local want = enabled("hide_samples") and true or false
            for unit, s in pairs(samples) do
                if not Unit.alive(unit) then
                    samples[unit] = nil
                elseif s.hidden ~= want then
                    set_outline(unit, s, want)
                end
            end
        end

        do
            -- 2026-11-19 聊天输入法防闪退（HalfSugar 写的 HelldiversOptimization「输入法防卡」ime_focus.lua，移植进 HellBox）。
            -- 闪退原因（2026-11-19 用户在飞船聊天时闪退，崩溃在 unicode_aux insert_text_at「compare nil with number」）：
            --   换房间 / 换场景会新建聊天框，光标记录 id_state.marker 是空的；原版 TextChat.update 先把输入法上屏的字
            --   塞进输入框（add_characters），后面的 do_input 才给光标设初值，第一下是中文输入法上屏就拿空光标比大小。
            -- 修法照 HalfSugar：开始打字时光标设到开头；每帧打字前光标是空的就照原版的初值补上；关聊天 / 聊天框销毁时
            --   关掉输入法并清掉残留的上屏结果（有的输入法关掉时会把没打完的字提交出来，不能留给下一个聊天框）；
            --   销毁时原版不调 stop_typing，键盘焦点也一起还回去（不然输入法会卡住键盘）。
            -- 不改系统输入法、不拦键盘；游戏原来的开始 / 结束打字照常管中文聊天。
            local CHAT_IF = "chat_dummy_interface"
            local chat_owner
            local chat_prepared = setmetatable({}, {__mode = "k"})
            local function ime_ok()
                return enabled("ime_fix") and type(Window) == "table" and type(Window.set_ime_enabled) == "function"
                    and type(Window.has_ime_result) == "function" and type(Window.pop_ime_result) == "function"
            end
            local function kb_user()
                return InputManager and InputManager.users and InputManager.users[KEYBOARD_MOUSE_USER_NAME]
            end
            local function release_chat_focus()
                local input = kb_user()
                if not input or not input.controller_interfaces or not input.controller_interfaces[CHAT_IF] then return end
                for _, name in ipairs(input.interface_stack or {}) do
                    if name == CHAT_IF then
                        InputManager:release_focus(KEYBOARD_MOUSE_USER_NAME, CHAT_IF)
                        return
                    end
                end
            end
            local function close_ime()
                Window.set_ime_enabled(false)
                for _ = 1, 64 do
                    if not Window.has_ime_result() then break end
                    Window.pop_ime_result()
                end
            end
            local function chat_cursor(self)
                self.id_state = self.id_state or {}
                -- 和原版 InputField.do_input 的初值一样（文字末尾）
                if self.id_state.marker == nil and type(self.text) == "string" then
                    self.id_state.marker = #self.text + 1
                end
            end
            local function chat_reset(self)
                self.has_candidates = false
                self.previous_has_candidates = false
                self.ime_panel_alpha = 0
                self.ime_candidate_stopped_time = nil
            end
            local function chat_prepare(self)
                chat_owner = self
                chat_prepared[self] = true
                if self.active then
                    chat_cursor(self)
                    local input = kb_user()
                    if input and input.controller_interfaces and input.controller_interfaces[CHAT_IF] then
                        InputManager:take_focus(KEYBOARD_MOUSE_USER_NAME, CHAT_IF)
                    end
                    Window.set_ime_enabled(true)
                else
                    release_chat_focus()
                    close_ime()
                    chat_reset(self)
                end
            end
            wrap("TextChat", "init", function(original, self, ...)
                local function finish(...)
                    if ime_ok() then pcall(chat_prepare, self) end
                    return ...
                end
                return finish(original(self, ...))
            end)
            wrap("TextChat", "start_typing", function(original, self, ...)
                if ime_ok() then
                    pcall(function()
                        chat_owner = self
                        chat_prepared[self] = true
                        close_ime()
                        self.id_state = {marker = 1} -- 新打一句从空串开始，不带上一次的光标 / 连按状态
                        chat_reset(self)
                    end)
                end
                return original(self, ...)
            end)
            wrap("TextChat", "stop_typing", function(original, self, ...)
                local function finish(...)
                    if ime_ok() then
                        pcall(function()
                            if not chat_owner or chat_owner == self then close_ime() end
                            chat_reset(self)
                        end)
                    end
                    return ...
                end
                return finish(original(self, ...))
            end)
            wrap("TextChat", "destroy", function(original, self, ...)
                if ime_ok() then
                    pcall(function()
                        if not chat_owner or chat_owner == self then
                            release_chat_focus()
                            close_ime()
                            self.active = false
                            self.text = nil
                            self.typing_player = nil
                            chat_reset(self)
                            chat_owner = nil
                        end
                    end)
                end
                chat_prepared[self] = nil
                return original(self, ...)
            end)
            wrap("TextChat", "update", function(original, self, ...)
                if ime_ok() then
                    pcall(function()
                        if not chat_prepared[self] then chat_prepare(self) end
                        if self.active then chat_cursor(self) end
                    end)
                end
                return original(self, ...)
            end)
        end

        -- 2026-11-18 V0.96 & 2026-12-14 换弹不滑（用户要求：冲刺里换弹会往前滑走，做成开关）。
        -- 原因：
        --   1) character_substate_sprint.lua on_enter 给 mover 开 lock_direction（只能朝脸跑）和 constant_movement（不推杆也往前走），
        --      且退出冲刺进入 sprint_out 后仍按高移速惯性滑行 0.11s；
        --   2) 原版 character_state_reload.lua update 判断 `input.sprint and movement>0` 重进 CharacterSubstateSprint 时漏查 input.aim！
        --      玩家按住 瞄准(RMB)+Shift+移动 换弹（或单发自动装填）时，进冲刺 0.11s 后立刻被 update_sprint 检测到 input.aim>0
        --      触发 sprint_stop(anim 395) + sprint_out 滑行，0.11s 后刚退出下一帧又被强制拉回冲刺，每 0.22s 反复前滑一次！
        -- 2026-12-14 修复：
        --   1) 挂 CharacterStateReload.on_enter/update/on_exit 与 CharacterSubstateSprint.on_enter/update，全程清掉 lock_direction/constant_movement；
        --   2) 换弹期间按住瞄准（input.aim>0）或松开方向键时，拦截原版 CharacterStateReload.update 切入 CharacterSubstateSprint，
        --      并立即中止 sprint_in / sprint_out（不播 sprint_stop、不惯性前滑），平滑切回 Walk / Idle / Jog；
        --   3) on_exit 仅在真正切回 CharacterStateSprint、未瞄准、非 done/sprint_out 且仍按方向键时恢复锁方向/常移。
        do
            local released = setmetatable({}, {__mode = "k"}) -- unit -> true：这次换弹里我们关过
            local function clear_slide(unit, st)
                if not (unit and Unit.alive(unit) and EntityAux.owned(unit)) then return end
                local ms = type(st) == "table" and st.mover_state or nil
                if type(ms) == "table" then
                    ms.lock_direction = false
                    ms.constant_movement = false
                end
                EntityAux.queue_command_master(unit, "mover", "lock_direction", false)
                EntityAux.queue_command_master(unit, "mover", "constant_movement", false)
                released[unit] = true
            end
            local function has_vec_input(vec)
                if not vec then return false end
                local v = Vector3Aux and Vector3Aux.unbox and Vector3Aux.unbox(vec) or vec
                if type(v) == "table" then
                    local vx, vy = tonumber(v.x) or 0, tonumber(v.y) or 0
                    return (vx * vx + vy * vy) > 0.0001
                end
                return Vector3 and Vector3.length_squared and Vector3.length_squared(v) > 0.0001
            end
            local function has_move_input(st)
                local inp = type(st) == "table" and st.input or nil
                return type(inp) == "table" and has_vec_input(inp.movement) or false
            end
            local function has_aim_input(st)
                local inp = type(st) == "table" and st.input or nil
                return type(inp) == "table" and has_vec_input(inp.aim) or false
            end
            local function abort_sprint_substate(unit, data, st, mode)
                clear_slide(unit, st)
                st.sprint_state = "done"
                local ci = type(data) == "table" and type(data.settings) == "table" and data.settings.character_info or nil
                local target_sub = nil
                if mode == "walk" then
                    st.wanted_move_speed = (type(ci) == "table" and tonumber(ci.move_speed_aim)) or 1.4
                    target_sub = rawget(_G, "CharacterSubstateWalk")
                elseif mode == "jog" then
                    st.wanted_move_speed = (type(ci) == "table" and tonumber(ci.move_speed_jog)) or 3.5
                    target_sub = rawget(_G, "CharacterSubstateJog")
                else
                    st.wanted_move_speed = 0
                    target_sub = rawget(_G, "CharacterSubstateIdle")
                end
                if target_sub and st.new_substate == nil and st.current_substate ~= target_sub
                        and CharacterSubstateMachine and type(CharacterSubstateMachine.change_state) == "function" then
                    CharacterSubstateMachine.change_state(unit, data, target_sub)
                end
            end
            wrap("CharacterStateReload", "on_enter", function(original, unit, data, ...)
                local res = {original(unit, data, ...)}
                if enabled("noslide") then
                    pcall(function()
                        local st = type(data) == "table" and data.state or nil
                        if type(st) == "table" and st.current_substate == CharacterSubstateSprint and EntityAux.owned(unit) then
                            if has_aim_input(st) then
                                abort_sprint_substate(unit, data, st, "walk")
                            elseif not has_move_input(st) then
                                abort_sprint_substate(unit, data, st, "idle")
                            else
                                clear_slide(unit, st)
                            end
                        end
                    end)
                end
                return unpack(res)
            end)
            wrap("CharacterSubstateSprint", "on_enter", function(original, unit, data, ...)
                local res = {original(unit, data, ...)}
                if enabled("noslide") then
                    pcall(function()
                        local st = type(data) == "table" and data.state or nil
                        if type(st) == "table" and (st.current_state == CharacterStateReload or st.new_state == CharacterStateReload)
                                and EntityAux.owned(unit) then
                            if has_aim_input(st) then
                                abort_sprint_substate(unit, data, st, "walk")
                            elseif not has_move_input(st) then
                                abort_sprint_substate(unit, data, st, "idle")
                            else
                                clear_slide(unit, st)
                            end
                        end
                    end)
                end
                return unpack(res)
            end)
            wrap("CharacterSubstateSprint", "update", function(original, unit, data, ...)
                if enabled("noslide") then
                    local st = type(data) == "table" and data.state or nil
                    if type(st) == "table" and st.current_state == CharacterStateReload and EntityAux.owned(unit) then
                        local stopped = false
                        pcall(function()
                            if has_aim_input(st) then
                                abort_sprint_substate(unit, data, st, "walk")
                                stopped = true
                            elseif not has_move_input(st) then
                                abort_sprint_substate(unit, data, st, "idle")
                                stopped = true
                            elseif st.sprint_state == "sprint_out" or not (type(st.input) == "table" and st.input.sprint) then
                                abort_sprint_substate(unit, data, st, "jog")
                                stopped = true
                            end
                        end)
                        if stopped then return end
                        local res = {original(unit, data, ...)}
                        pcall(function()
                            if st.sprint_state == "sprint_out" then
                                abort_sprint_substate(unit, data, st, has_move_input(st) and "jog" or "idle")
                            end
                        end)
                        return unpack(res)
                    end
                end
                return original(unit, data, ...)
            end)
            wrap("CharacterStateReload", "update", function(original, unit, data, ...)
                local st = type(data) == "table" and data.state or nil
                local inp = type(st) == "table" and st.input or nil
                local hide_sprint = false
                local orig_sprint = nil
                if enabled("noslide") and type(st) == "table" and type(inp) == "table" and inp.sprint
                        and EntityAux.owned(unit) and (has_aim_input(st) or not has_move_input(st)) then
                    -- 原版 CharacterStateReload.update 切 CharacterSubstateSprint 时漏查 input.aim，
                    -- 按住瞄准+Shift+移动换弹会每 0.22s 反复冲刺→sprint_stop 滑行；临时屏蔽 input.sprint 拦截切入。
                    hide_sprint = true
                    orig_sprint = inp.sprint
                    inp.sprint = false
                end
                local ok_r, r1, r2, r3 = pcall(original, unit, data, ...)
                if hide_sprint then inp.sprint = orig_sprint end
                if not ok_r then error(r1, 0) end
                if enabled("noslide") then
                    pcall(function()
                        local ms = type(st) == "table" and st.mover_state or nil
                        if type(st) == "table" and st.new_state == nil and st.current_substate == CharacterSubstateSprint
                                and EntityAux.owned(unit) then
                            if type(ms) == "table" and (ms.lock_direction or ms.constant_movement) then
                                clear_slide(unit, st)
                            end
                            if has_aim_input(st) then
                                abort_sprint_substate(unit, data, st, "walk")
                            elseif not has_move_input(st) then
                                abort_sprint_substate(unit, data, st, "idle")
                            elseif st.sprint_state == "sprint_out" then
                                abort_sprint_substate(unit, data, st, "jog")
                            end
                        end
                    end)
                end
                return r1, r2, r3
            end)
            wrap("CharacterStateReload", "on_exit", function(original, unit, data, new_state, ...)
                if released[unit] then
                    released[unit] = nil
                    pcall(function()
                        local st = type(data) == "table" and data.state or nil
                        if type(st) == "table" and new_state == CharacterStateSprint
                                and st.current_substate == CharacterSubstateSprint
                                and st.sprint_state ~= "done" and st.sprint_state ~= "sprint_out"
                                and has_move_input(st) and not has_aim_input(st) then
                            EntityAux.queue_command_master(unit, "mover", "lock_direction", true)
                            EntityAux.queue_command_master(unit, "mover", "constant_movement", true)
                        end
                    end)
                end
                return original(unit, data, new_state, ...)
            end)
        end

        -- 2026-11-26 战备输入优化（用户要：「每次按战备输入指令，在最后一下操作之后比如是右，则会朝右走一下……希望这个可以关闭，
        --   就跟游戏里面的输入任务指令一样，输入到最后一个之后不会再触发一次走动，而是需要重新按」，默认关 = 原版）。
        -- 原因：键盘的战备方向和走路是同一组 W/A/S/D（controller_settings.lua）。输完最后一下，CharacterStateStratagems 马上换成
        --   CharacterStateStratagemsThrow（拿着信标能走），这时最后那个键还按着，就被当成走路走了一下。手柄战备在十字键上，没有这事。
        -- 做法（照原版输任务指令 character_state_interact_objective.lua 的写法：键盘时 change_controls set_static move = 0）：
        --   进战备输入就把走路定成 0（原版这时本来也不走）；没输完就退出（松开 Ctrl、倒地等）马上放开；输完了，
        --   记下这时按着的方向键，那几个键先拦一小会儿（HOLD_SECS，到点就放开照走；中途松开也放开），
        --   别的方向照常走（每帧把没被拦的方向算成 move 定进去），全松开就放开。
        --   只动自己键盘控制的人；关掉开关时立刻放开。
        do
            local pending = setmetatable({}, {__mode = "k"}) -- unit -> {held = {方向 = true}, sent = "x,y"}
            local DIRS = {up = "move_forward", down = "move_back", left = "move_left", right = "move_right"}
            -- 2026-11-26 晚 用户：原版输任务指令最后一下按着不放，「不会立刻动而是等一下就开始动了」，
            --   以前这里是不松开就一直锁着，不对。改成最多拦 HOLD_SECS 秒，到点照常走（原版任务那边是 aborted_timer 0.2 秒再切回待机）。
            local HOLD_SECS = 0.2 -- 用户定：和原版任务一样 0.2 秒
            local function keyboard_owned(unit, data)
                local st = data.state
                return st and st.input_state and st.input_state.pad_number == _G.KEYBOARD_MOUSE_PAD_NUMBER
                    and EntityAux.owned(unit) and EntityAux.has_component(unit, "input")
            end
            local function set_move(unit, x, y)
                EntityAux.queue_command_master(unit, "input", "change_controls", {set_static = {move = {x, y, 0}}})
            end
            local function release(unit)
                pending[unit] = nil
                EntityAux.queue_command_master(unit, "input", "change_controls", {remove_static = {"move"}})
            end
            local function pressed(input, dir)
                local v = input and input[DIRS[dir]]
                return v == true or (type(v) == "number" and v > 0.5)
            end
            local function cmod_move_strat()
                local cm = rawget(_G, "CustomModifiersMod")
                return type(cm) == "table" and type(cm.param_on) == "function" and cm.param_on("strat_move_input") == true
            end
            wrap("CharacterStateStratagems", "on_enter", function(original, unit, data, ...)
                local res = {original(unit, data, ...)}
                if enabled("strat_nostep") and not cmod_move_strat() then
                    pcall(function()
                        if keyboard_owned(unit, data) then
                            pending[unit] = {held = nil, sent = "0,0"}
                            set_move(unit, 0, 0)
                        end
                    end)
                end
                return unpack(res)
            end)
            wrap("CharacterStateStratagems", "on_exit", function(original, unit, data, new_state, ...)
                pcall(function()
                    local p = pending[unit]
                    if not p then return end
                    if new_state ~= CharacterStateStratagemsThrow or not enabled("strat_nostep") then
                        release(unit)
                        return
                    end
                    local held, any = {}, false
                    for dir in pairs(DIRS) do
                        if pressed(data.state.input, dir) then held[dir], any = true, true end
                    end
                    if any then
                        p.held = held
                        p.until_t = Application.time_since_launch() + HOLD_SECS
                    else
                        release(unit)
                    end
                end)
                return original(unit, data, new_state, ...)
            end)
            wrap("CharacterStateMachine", "update", function(original, unit, data, ...)
                local p = pending[unit]
                if p and p.held then
                    pcall(function()
                        if not enabled("strat_nostep") or not Unit.alive(unit)
                            or Application.time_since_launch() >= (p.until_t or 0) then
                            release(unit)
                            return
                        end
                        local input = data.state.input
                        local any = false
                        for dir in pairs(p.held) do
                            if pressed(input, dir) then any = true else p.held[dir] = nil end
                        end
                        if not any then
                            release(unit)
                            return
                        end
                        local function free(dir) return not p.held[dir] and pressed(input, dir) and 1 or 0 end
                        local x, y = free("right") - free("left"), free("up") - free("down")
                        local key = x .. "," .. y
                        if key ~= p.sent then
                            p.sent = key
                            set_move(unit, x, y)
                        end
                    end)
                end
                return original(unit, data, ...)
            end)
        end

        -- 2026-11-26 出生地优化（用户要：「圈外的不要吧,贴边的保留看看效果.然后这个因为原版也会出现,所以给加到功能里面吧」；
        --   「复活也会复活到报复图外面一般报复图是一个包围圈…叫作出生地优化吧…跟刷怪在图里面一个控件」），
        --   开关 spawn_inside，默认关 = 原版；当客机时只在有 MOD 的房间生效。
        -- 原因：原版刷一捆怪 = 中心周围一圈点从天上往下射线，只要打到的是地面（高度 -0.2～1）就算合格，不看在不在图里
        --   （spawn_manager.lua queue_group_spawn / get_spawn_points）；图外那圈平地、墙后面的平地也合格。复活 = 信标落点
        --   或者死的地方随机挪 8 米（state_game.lua on_player_death / on_stratagem_pre_activated），也不看。
        -- 做法（只去掉不合格的点，原版怎么摆点、什么时候刷、刷几只都不动）：
        --   刷怪：点落在地图格子外面（collision_map 和 edge_map 都没有这一格），或者从这一捆原来的中心到这个点中间
        --     隔着墙（水平射线 mover_blocker，原版 objective_fortify_object_component 判断隔没隔墙也这么射），这个点不要；
        --     贴着墙但在墙这边的照留。点不够原版自己会挪中心再找（最多 10 次）。中心本身就在格子外时，拿离它最近的图里位置当参照。
        --   复活：落点在格子外，先拉回最近的图里再往里推 5 米；再看从扔信标的人（自动复活 = 死的地方）到落点隔没隔墙、
        --     或者离墙不到 5 米，是就拉到墙这边 5 米（11-26 晚从 1.5 米改大，贴边会卡墙）；
        --     放人时原版再随机挪 1～5 米，挪过了墙或挪完离墙不到 2 米就不挪（报复关围墙）。
        do
            local stats = {groups = 0, dropped = 0, respawn = 0}
            local WALL_GAP = 5 -- 复活落点离墙 / 图边至少留几米（2026-11-26 晚，原来 1.5 米贴边会卡墙）
            HellBoxSpawnInside = stats
            local note_count, note_last_t = 0, -100
            local function note(text)
                if not rawget(_G, "HellBoxLog") then return end
                local app = rawget(_G, "Application")
                local t = (type(app) == "table" and type(app.time_since_launch) == "function" and app.time_since_launch()) or 0
                note_count = note_count + 1
                if note_count <= 3 or (t - note_last_t) >= 15 then
                    note_last_t = t
                    HellBoxLog("spawn_inside", text)
                end
            end
            local function level()
                local sm = rawget(_G, "Boot") and Boot.state_machine
                local s = sm and sm:get_current_state_name() == "game" and sm:get_current_state()
                local lv = type(s) == "table" and s.generated_level
                return type(lv) == "table" and type(lv.collision_map) == "table" and lv or nil
            end
            local function no_tile(lv, x, y) -- 地图格子外面（generated_level.lua var_0_3 的格子编号）
                local key = math.floor(x / 24) + 1000 + (math.floor(y / 24) + 1000) * 2000
                return lv.collision_map[key] == nil and not (type(lv.edge_map) == "table" and lv.edge_map[key])
            end
            local function inward(lv, pos)
                if lv and no_tile(lv, pos.x, pos.y) then
                    local ok, q = pcall(lv.get_closest_position_on_level, lv, Vector3(pos.x, pos.y, 0))
                    if ok and q then return Vector3(q.x, q.y, pos.z) end
                end
                return pos
            end
            -- from / to 同一高度；中间有墙就返回墙的位置和方向。打到的是人 / 怪（有血量）不算墙，从它后面接着射（最多 4 次）。
            local function wall(pw, from, to)
                local d = to - from
                local len = Vector3.length(d)
                if len < 0.5 then return nil end
                local dir = Vector3.normalize(d)
                for _ = 1, 4 do
                    local hit, pos, _, _, actor = PhysicsWorld.immediate_raycast(pw, from, dir, len, "closest", "collision_filter", "mover_blocker")
                    if not hit then return nil end
                    local u = actor and Actor.unit(actor)
                    if not (u and Unit.alive(u) and EntityAux.has_component(u, "health")) then return pos, dir end
                    from = pos + dir * 0.5
                    len = Vector3.length(to - from)
                    if Vector3.length(to - pos) <= 0.5 then return nil end
                end
                return nil
            end

            wrap("SpawnManager", "queue_group_spawn", function(original, self, pos, ...)
                local res = {original(self, pos, ...)}
                pcall(function()
                    local g = self.queued_groups and self.queued_groups[#self.queued_groups]
                    if type(g) == "table" and not g._hb_ref and pos then
                        local ref = inward(level(), Vector3(pos.x, pos.y, pos.z))
                        g._hb_ref = {x = ref.x, y = ref.y}
                        g._hb_checked = 0
                    end
                end)
                return unpack(res)
            end)
            local last_drop_log_t = -999
            local function check_group_points(self, g, pts)
                local lv, pw = level(), self.physics_world
                local removed = 0
                -- 只看新来的点；从后往前删，前面已经分给成员的点位置不变（原版第 i 只用第 i 个点）
                for i = #pts, g._hb_checked + 1, -1 do
                    local p = pts[i]
                    local bad = lv and no_tile(lv, p.x, p.y)
                    if not bad and pw then
                        local h = (tonumber(p.z) or 0) + 1.2
                        bad = wall(pw, Vector3(g._hb_ref.x, g._hb_ref.y, h), Vector3(p.x, p.y, h)) ~= nil
                    end
                    if bad then
                        table.remove(pts, i)
                        removed = removed + 1
                    end
                end
                g._hb_checked = #pts
                if removed > 0 then
                    if not g._hb_noted then stats.groups = stats.groups + 1 end
                    g._hb_noted = true
                    stats.dropped = stats.dropped + removed
                    local now_t = os.clock()
                    if now_t - last_drop_log_t >= 30 then
                        last_drop_log_t = now_t
                        note(string.format("group: dropped %d outside points (total %d in %d groups)", removed, stats.dropped, stats.groups))
                    end
                end
            end
            wrap("SpawnManager", "update", function(original, self, ...)
                if enabled("spawn_inside") then
                    local qg = self.queued_groups
                    local g = qg and qg[1]
                    local pts = type(g) == "table" and g._hb_ref and g.spawn_points
                    if type(pts) == "table" and #pts > g._hb_checked then
                        local ok, err = pcall(check_group_points, self, g, pts)
                        if not ok then note(tostring(err)) end
                    end
                end
                return original(self, ...)
            end)
            -- 2026-12-14 多人/单人复活防卡死修复（实测 021001 录像卡 46.5s；联机复活球进 CD 人下不来）：
            --   1) 竞态兜底：原版 StateGame:rpc_on_respawn 对本机 owned 玩家要求 has_sent_respawn_request==true，
            --      联机同帧死亡或提前丢复活球时 rpc_on_respawn 早于 StateGame:update 到达会被静默丢弃；
            --      前置补置 has_sent_respawn_request=true 并保存 stratagems，保证原版可靠写入 spawn_timer。
            --   2) 落点死循环与丢单兜底：原版 spawn_local_player 传 keep_inside_screen=true（内缩 -0.25 视锥）+ perform_overlap=true，
            --      遇到怪堆/载具残骸/高坡或分屏观战视角偏离时 200 次重试失败会反复 0.1s 死循环（且漏减 num_respawning_players），
            --      走入 on_entity_spawn_failed 时 StateGame 甚至没有该回调导致玩家永久卡死不落舱。
            --      第 1 次失败即放宽屏内限制（改借活队友坐标兜底），第 2 次失败放宽重叠校验让空投仓正常砸下，绝不卡死。
            local respawn_fails = setmetatable({}, {__mode = "k"}) -- state -> { [player_index] = fail_count }
            local function fail_map(sg)
                local m = respawn_fails[sg]
                if not m then m = {}; respawn_fails[sg] = m end
                return m
            end
            local function is_avatar_dead(av)
                if not (av and Unit.alive(av)) then return true end
                local hs = EntityAux and EntityAux.state and EntityAux.state(av, "health") or nil
                if type(hs) ~= "table" then return false end
                if hs.is_dead == true then return true end
                if type(hs.hitpoints) == "number" and type(hs.constitution) == "number" and hs.hitpoints <= hs.constitution then
                    return true
                end
                return false
            end
            local function fallback_alive_pos(sg, pos)
                local em = type(sg) == "table" and sg.entity_manager or nil
                if type(em) == "table" and type(em.get_slave_entities) == "function" then
                    local ok_e, chars = pcall(em.get_slave_entities, em, "character")
                    if ok_e and type(chars) == "table" then
                        for cu in pairs(chars) do
                            if Unit.alive(cu) and not is_avatar_dead(cu) then
                                local ok_p, cp = pcall(Unit.world_position, cu, 0)
                                if ok_p and cp then return cp end
                            end
                        end
                    end
                end
                return pos
            end
            local function handle_respawn_spawn_fail(sg, param)
                if type(sg) ~= "table" or type(param) ~= "table" then return end
                local pidx = param.player_index
                if type(pidx) ~= "number" then return end
                local fm = fail_map(sg)
                fm[pidx] = (fm[pidx] or 0) + 1
                if type(sg.num_respawning_players) == "number" and sg.num_respawning_players > 0 then
                    sg.num_respawning_players = sg.num_respawning_players - 1
                    if type(sg.mission_manager) == "table" and type(sg.mission_manager.set_respawning_players) == "function" then
                        pcall(sg.mission_manager.set_respawning_players, sg.mission_manager, sg.num_respawning_players)
                    end
                end
                for i, p in ipairs(sg.players or {}) do
                    if i == pidx then
                        p.spawn_timer = 0.1
                        break
                    end
                end
            end

            wrap("StateGame", "rpc_on_respawn", function(original, self, sender, pos, owner, strat_unit, indices, ...)
                -- 联机竞态修补：本机已死但 has_sent_respawn_request 尚未在 update 里置 true 时提前补齐，防原版静默吞掉复活
                local hb_alive = rawget(_G, "HellBoxAlive")
                local alive_on = not (type(hb_alive) == "table" and type(hb_alive.off) == "function" and hb_alive.off())
                if alive_on and type(self) == "table" and type(self.players) == "table" and type(indices) == "table" then
                    pcall(function()
                        local idx_set = {}
                        for _, iv in ipairs(indices) do idx_set[iv] = true end
                        for i, p in ipairs(self.players) do
                            local go = type(p) == "table" and p.player_go or nil
                            if go and go:exists() and go:owned() then
                                local pidx = go:get("index")
                                if idx_set[pidx] and not go:get("has_extracted") then
                                    local av = go:get("avatar_unit")
                                    if is_avatar_dead(av) then
                                        if not p.has_sent_respawn_request then
                                            p.has_sent_respawn_request = true
                                            if av and Unit.alive(av) and EntityAux and EntityAux.state_master then
                                                local ok_inv, inv = pcall(EntityAux.state_master, av, "inventory")
                                                if ok_inv and type(inv) == "table" and inv.stratagems then
                                                    p.stratagems = inv.stratagems
                                                end
                                            end
                                        end
                                        fail_map(self)[i] = 0
                                    end
                                end
                            end
                        end
                    end)
                end
                if enabled("spawn_inside") and pos then
                    local ok, err = pcall(function()
                        local lv = level()
                        local q = inward(lv, pos)
                        -- 2026-11-26 晚 用户：「落地不能是边界还是需要有一段距离」。拉回图里的点是格子边上，再往里推 WALL_GAP 米
                        local pulled = Vector3(q.x - pos.x, q.y - pos.y, 0)
                        if Vector3.length(pulled) > 0.1 then
                            local deeper = q + Vector3.normalize(pulled) * WALL_GAP
                            if lv and not no_tile(lv, deeper.x, deeper.y) then q = Vector3(deeper.x, deeper.y, q.z) end
                        end
                        local wp = WorldManager:get_world_proxy("game_world") -- 和 spawn_manager.lua init 一样取
                        local pw = wp and wp:get_physics_world()
                        if pw and owner and Unit.alive(owner) then
                            local o = Unit.world_position(owner, 0)
                            local h = math.max(o.z, q.z) + 1.2
                            -- 射线多射 WALL_GAP 米：隔着墙、或者落点离墙不到 WALL_GAP 米，都拉到墙这边 WALL_GAP 米（不超过扔信标的人身后）
                            local flat = Vector3(q.x - o.x, q.y - o.y, 0)
                            local far = Vector3.length(flat) > 0.1 and (q + Vector3.normalize(flat) * WALL_GAP) or q
                            local hit, dir = wall(pw, Vector3(o.x, o.y, h), Vector3(far.x, far.y, h))
                            if hit then
                                local room = Vector3.length(Vector3(hit.x - o.x, hit.y - o.y, 0))
                                local back = Vector3(hit.x, hit.y, o.z) - dir * math.min(WALL_GAP, math.max(room - 0.5, 0))
                                q = Vector3(back.x, back.y, o.z)
                            end
                        end
                        local moved = Vector3.length(Vector3(q.x - pos.x, q.y - pos.y, 0))
                        if moved > 0.1 then
                            stats.respawn = stats.respawn + 1
                            note(string.format("respawn: pulled %.1f m back inside", moved))
                            pos = q
                        end
                    end)
                    if not ok then note(tostring(err)) end
                end
                return original(self, sender, pos, owner, strat_unit, indices, ...)
            end)
            wrap("StateGame", "on_entity_spawn_inside_screen_failed", function(original, self, param, ...)
                local hb_alive = rawget(_G, "HellBoxAlive")
                if not (type(hb_alive) == "table" and type(hb_alive.off) == "function" and hb_alive.off()) then
                    pcall(handle_respawn_spawn_fail, self, param)
                    return
                end
                return original(self, param, ...)
            end)
            do
                local sg_cls = rawget(_G, "StateGame")
                if type(sg_cls) == "table" and sg_cls.on_entity_spawn_failed == nil then
                    sg_cls.on_entity_spawn_failed = function(self, param)
                        local hb_alive = rawget(_G, "HellBoxAlive")
                        if not (type(hb_alive) == "table" and type(hb_alive.off) == "function" and hb_alive.off()) then
                            pcall(handle_respawn_spawn_fail, self, param)
                        end
                    end
                end
            end
            wrap("StateGame", "on_entity_spawned", function(original, self, unit, path, pos, rot, param, ...)
                if type(param) == "table" and type(param.player_index) == "number" then
                    fail_map(self)[param.player_index] = nil
                end
                return original(self, unit, path, pos, rot, param, ...)
            end)
            -- 原版真正放人时还会在复活点上随机挪 1～5 米（state_game.lua update 里 spawn_local_player 之前，按第几个人挪），
            --   复活点贴着报复关的围墙时这一下可能挪到墙外：隔着墙就不挪，直接用复活点。
            --   另外若上一次 queue_spawn(keep_inside_screen=true) 已 200 次失败，自动放宽屏内与重叠限制防卡 46 秒/永久不落舱。
            wrap("StateGame", "spawn_local_player", function(original, self, pos, player_index, pad_number, ...)
                if enabled("spawn_inside") and pos and self.respawn_position then
                    local ok, err = pcall(function()
                        local r = Vector3Aux.unbox(self.respawn_position)
                        local wp = WorldManager:get_world_proxy("game_world")
                        local pw = wp and wp:get_physics_world()
                        local h = math.max(r.z, pos.z) + 1.2
                        -- 挪完离墙不到 2 米也算（2026-11-26 晚：落地要和墙留距离）
                        local flat = Vector3(pos.x - r.x, pos.y - r.y, 0)
                        local far = Vector3.length(flat) > 0.1 and (pos + Vector3.normalize(flat) * 2) or pos
                        if pw and wall(pw, Vector3(r.x, r.y, h), Vector3(far.x, far.y, h)) then
                            stats.respawn = stats.respawn + 1
                            note(string.format("respawn: offset crossed a wall, using the respawn point"))
                            pos = Vector3(r.x, r.y, pos.z)
                        end
                    end)
                    if not ok then note(tostring(err)) end
                end
                local hb_alive = rawget(_G, "HellBoxAlive")
                local alive_on = not (type(hb_alive) == "table" and type(hb_alive.off) == "function" and hb_alive.off())
                local fails = (alive_on and type(player_index) == "number") and (fail_map(self)[player_index] or 0) or 0
                if fails >= 1 and type(self) == "table" then
                    local use_pos = (fails >= 2) and fallback_alive_pos(self, pos) or pos
                    local sm = type(self.spawn_manager) == "table" and self.spawn_manager or nil
                    local q = sm and type(sm.queued_spawns) == "table" and sm.queued_spawns or nil
                    local prev_n = q and #q or 0
                    local res = {original(self, use_pos, player_index, pad_number, ...)}
                    -- 原版 SpawnManager:queue_spawn 对 arg10 用 `arg10 or spawn_info.perform_overlap`，
                    -- 传 false 无法关闭重叠校验；必须在入队后直接改 queued_spawns[#q] 条目字段。
                    if q and #q > prev_n then
                        local entry = q[#q]
                        if type(entry) == "table" and type(entry.callback_param) == "table"
                                and entry.callback_param.player_index == player_index then
                            entry.keep_inside_screen = false -- 去掉 -0.25 屏内强约束（防边缘/分屏视角偏离无限重试）
                            if fails == 1 then
                                entry.retries = 140 -- 留 60 帧（~1.0s）找干净点，不再干等 3.3s
                            elseif fails == 2 then
                                entry.perform_overlap = false -- 放开敌人/残骸重叠约束让空投仓直接砸下
                                entry.overlap_callback = nil
                                entry.retries = 160 -- 留 40 帧（~0.67s）贴活队友附近射线落点
                            else
                                -- 连续 >=3 次失败（例如整片高坡 z>1.0 / 缺 surface_properties）：下一帧直接按原生流程落舱
                                entry.perform_overlap = false
                                entry.overlap_callback = nil
                                if use_pos and Vector3Aux and Vector3Aux.box then
                                    entry.position = Vector3Aux.box({}, use_pos)
                                    entry.has_spawned = true
                                end
                            end
                        end
                    end
                    return unpack(res)
                end
                return original(self, pos, player_index, pad_number, ...)
            end)
        end

        -- 2026-12-08：右上角按 Tab 显示任务列表时，在第一条任务上方一层绘制开局至今计时器（MM:SS）。
        -- 与原版 MissionManager.draw_objective_list 共享显示条件、淡入淡出透明度与右上角 UI 缩放锚点。
        do
            wrap("MissionManager", "draw_objective_list", function(original, self, hd_gui, dt, ...)
                local res = original(self, hd_gui, dt, ...)
                pcall(function()
                    local a = rawget(_G, "HellBoxAlive")
                    if type(a) == "table" and type(a.off) == "function" and a.off() then
                        return
                    end
                    if type(self) ~= "table" or type(hd_gui) ~= "table" then return end
                    if (self.objectives_done_info and #self.objectives_done_info > 0) or self.extraction_done then return end
                    if not self.display_objectives or (tonumber(self.display_objectives_timer) or 0) <= 0 then return end
                    local boot = rawget(_G, "Boot")
                    local sm = type(boot) == "table" and boot.state_machine
                    if type(sm) ~= "table" or sm.current_state_name ~= "game" then return end
                    local st = sm.state
                    local elapsed = type(st) == "table" and tonumber(st.time_in_game) or nil
                    if not elapsed or elapsed < 0 then return end

                    local tw = rawget(_G, "Tweener")
                    local smooth = (type(tw) == "table" and type(tw.smootherstep_x3) == "function") and tw.smootherstep_x3 or function(x) return x end
                    local t_rem = tonumber(self.display_objectives_timer) or 0
                    local a0 = t_rem < 1 and smooth(math.max(0, t_rem)) or 1
                    local hid = math.max(0, math.min(1, tonumber(self.objectives_list_hidden_amount) or 0))
                    local alpha = a0 * smooth(1 - hid)
                    if alpha <= 0.01 then return end

                    local hs = rawget(_G, "HudSettings")
                    local ol = type(hs) == "table" and type(hs.settings) == "table" and hs.settings.objective_list
                    if type(ol) ~= "table" then return end
                    local v3a = rawget(_G, "Vector3Aux")
                    local v2a = rawget(_G, "Vector2Aux")
                    if type(v3a) ~= "table" or type(v2a) ~= "table" then return end

                    local margin = v3a.unbox(ol.margin)
                    local name_pos = v2a.unbox(ol.objective_name_text.position)
                    local spacing = tonumber(ol.spacing) or 32
                    local ui_scale = tonumber(hd_gui.ui_scale_user) or 1
                    local dr = hd_gui.design_resolution
                    if type(dr) ~= "table" then return end

                    local origin = Vector3(
                        dr.width + 800 * (1 - ui_scale),
                        dr.height + 800 * (1 - ui_scale),
                        0
                    ) + margin
                    local total_sec = math.floor(elapsed)
                    local mins = math.floor(total_sec / 60)
                    local secs = total_sec % 60
                    local label = string.format("TIME  %02d:%02d", mins, secs)

                    hd_gui:set_ignore_position_scale(false)
                    hd_gui:move(origin)
                    hd_gui:set_current_font("body")
                    hd_gui:text(label, Vector3(name_pos.x, name_pos.y + spacing, 1), Color(math.floor(255 * alpha), 240, 210, 140))
                    hd_gui:set_ignore_position_scale(false)
                    hd_gui:move(Vector3.zero())
                end)
                return res
            end)
        end


    end

    local function safe_install()
        local ok, err = pcall(install_hooks)
        if not ok and rawget(_G, "HellBoxLog") then HellBoxLog("hellbox_qol", err) end
    end
    pcall(read_options)
    safe_install()
    if WorldManager and WorldManager.update then
        local original = WorldManager.update
        local next_check = 0
        -- 每帧一次（原版 WorldManager:update(dt) 只传 dt，定参多留两个占位）
        WorldManager.update = function(self, dt, a1, a2)
            local now = Application and Application.time_since_launch and Application.time_since_launch() or os.clock()
            -- 读盘错峰：这一帧 IO 名额被别的模块占了就下一帧再读（HellBoxFrame.io_claim，hellbox_alive.lua）
            local F = rawget(_G, "HellBoxFrame")
            if now >= next_check and (not (type(F) == "table" and type(F.io_claim) == "function") or F.io_claim()) then
                local boot = rawget(_G, "Boot")
                local sm = type(boot) == "table" and boot.state_machine
                local in_game = type(sm) == "table" and sm.current_state_name == "game"
                next_check = now + (in_game and 1.5 or 0.5)
                pcall(read_options)
                safe_install()
            end
            return original(self, dt, a1, a2)
        end
    end
end
