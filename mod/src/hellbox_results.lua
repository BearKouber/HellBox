-- Local personal results from the game's own mission summary.
do
    local N = 16384 -- 13 人房间每人含战绩与 #L 装备串可达 3~4KB，扩容避免内存信箱截断
    local G = HellBoxResults or {rows = {}}
    HellBoxResults = G
    if not G.t then
        local t = {}
        for i = 1, N + 11 do t[i] = 0 end
        t[1], t[2], t[3], t[4], t[5] = 72187331.5, -141551.875, 4217.5625, 17179869184.875, 1
        G.t = t
    end

    local function flag(value)
        return value and 1 or 0
    end

    local function star_count(mask)
        local count = 0
        for i = 1, 3 do
            if BitAux.is_bit_set(mask or 0, i) then count = count + 1 end
        end
        return count
    end

    -- 2026-11-16 用户要：战绩卡片写出这局改了什么（高难的正好当战绩）。从 data_live.lua 最后套上的命令和
    -- spawn_rules 现在的设置抽一份短清单，存在这一行最后一格「#M 项;项;…」（老 HellBox 认不出这一格，会跳过）：
    --   P:god=heal|true   P:路径*倍数        潜兵
    --   E:路径*倍数       E:set=单只改了几项   怪物属性
    --   W:路径*倍数|=值   T:路径*倍数|=值       武器 / 战备（同一项多把武器、多类战备只记一次）
    --   S:g=mult*3|only|none|custom  S:a=…  S:p=…  S:v=only|none  S:spread=2   出怪
    local function split_list(text)
        local out = {}
        for item in string.gmatch(text or "", "[^,]+") do
            out[#out + 1] = item
        end
        return out
    end

    local function mod_items()
        local items, seen = {}, {}
        local function add(s)
            if not seen[s] then
                seen[s] = true
                items[#items + 1] = s
            end
        end
        local dl = rawget(_G, "HellBoxDataLive") or {}
        local pc = dl.player_cmd
        if type(pc) == "string" and pc ~= "reset" then
            local god = string.match(pc, "god=(%a+)")
            if god == "heal" or god == "true" then add("P:god=" .. god) end
            for _, e in ipairs(split_list(string.match(pc, "common=([^;]*)"))) do add("P:" .. e) end
        end
        local ec = dl.params_cmd
        if type(ec) == "string" and ec ~= "reset" then
            for _, e in ipairs(split_list(string.match(ec, "common=([^;]*)"))) do add("E:" .. e) end
            local n = #split_list(string.match(ec, "set=([^;]*)"))
            if n > 0 then add("E:set=" .. n) end
        end
        local function short(prefix, cmd)
            if type(cmd) ~= "string" or cmd == "reset" then return end
            for _, e in ipairs(split_list(string.match(cmd, "common=([^;]*)"))) do add(prefix .. e) end
            for _, e in ipairs(split_list(string.match(cmd, "set=([^;]*)"))) do
                -- 「武器短名.路径*倍数」去掉武器名，同一项只记一次
                local rest = string.match(e, "^[%w_]+%.(.+)$") or e
                add(prefix .. rest)
            end
        end
        short("W:", dl.weapon_cmd)
        for _, cmd in pairs(dl.strat_cmd or {}) do short("T:", cmd) end
        local sp = rawget(_G, "SpawnRulesMod")
        local cfg = sp and sp.cfg
        if type(cfg) == "table" then
            local maps = { g = sp.gmap, a = sp.amap, p = sp.pmap }
            local mults = { g = cfg.multg, a = cfg.mult, p = cfg.multp }
            for _, s in ipairs({ "g", "a", "p" }) do
                if cfg[s] == "mult" then
                    add("S:" .. s .. "=mult*" .. tostring(mults[s] or cfg.mult))
                elseif cfg[s] == "only" or cfg[s] == "none" then
                    add("S:" .. s .. "=" .. cfg[s])
                elseif next(maps[s] or {}) then
                    add("S:" .. s .. "=custom")
                end
            end
            if cfg.v == "only" or cfg.v == "none" then add("S:v=" .. cfg.v) end
            if cfg.v ~= "none" and (tonumber(cfg.vn) or 0) > 0 then add("S:vn=" .. tostring(cfg.vn)) end
            if (tonumber(cfg.spread) or 0) > 0 then add("S:spread=" .. tostring(cfg.spread)) end
            -- 2026-11-18 V0.96 场上上限：-1 = 破限，17～300 = 固定
            local cap = tonumber(cfg.cap) or 0
            if cap < 0 or cap > 16 then add("S:cap=" .. tostring(cap)) end
        end
        -- 玩法页 / 自定义修正参数 / 房主定配装：未受普通房锁定时记入 #M，方便战绩列表按颜色区分
        local gate = rawget(_G, "HellBoxRoomGate")
        local blocked = type(gate) == "table" and type(gate.play_blocked) == "function" and gate.play_blocked() == true
        if not blocked then
            local play = rawget(_G, "HellBoxPlay")
            if type(play) == "table" and type(play.hex_play) == "function" then
                local ok_p, hp = pcall(play.hex_play)
                if ok_p and hp == true then add("G:play") end
            end
            local cmod = rawget(_G, "CustomModifiersMod")
            local ccards = (type(dl) == "table" and type(dl.cmod_cards) == "string" and dl.cmod_cards ~= "" and dl.cmod_cards)
                or (type(cmod) == "table" and type(cmod.cards_str) == "string" and cmod.cards_str ~= "" and cmod.cards_str)
                or nil
            if ccards then
                local cleaned = ccards:gsub("[|;\t\r\n]", " ")
                add("G:cmod=" .. string.sub(cleaned, 1, 120))
            elseif type(cmod) == "table" and (next(cmod.mech or {}) or next(cmod.world or {}) or next(cmod.mods or {})
                    or next(cmod.bindings or {}) or next(cmod.rules or {})) then
                add("G:cmod")
            end
            local hl = rawget(_G, "HellBoxHostLoadout")
            if type(hl) == "table" and (hl.frozen ~= nil or hl.rule ~= nil) then
                add("G:limit")
            end
        end
        return items
    end

    local function log_err(msg)
        local fn = rawget(_G, "HellBoxLog")
        if type(fn) == "function" then
            pcall(fn, "hellbox_results", tostring(msg), "ERROR")
        end
    end

    local function clean_name(s)
        return (tostring(s or "?"):gsub("[|\t\r\n]", " "))
    end

    local function clean_tok(s)
        return (tostring(s or ""):gsub("[|%c;,=]", ""))
    end

    local STATIC_STRAT = {
        stratagem_reinforce = true,
        stratagem_hellbomb = true,
        stratagem_metaldetector = true,
        stratagem_emergency_beacon = true,
    }
    local PERK_GRENADE = {
        [5] = "grenade_incendiary",
        [6] = "grenade_stun",
        [7] = "grenade_smoke",
    }

    local function is_static_strat(sid)
        if type(sid) ~= "number" or sid <= 0 then return true end
        local ls = rawget(_G, "LoadoutSettings")
        local list = ls and ls.stratagems
        if type(list) == "table" and list[sid] then
            return STATIC_STRAT[list[sid].name] == true
        end
        return sid <= 4
    end

    local function get_host_peer(state)
        local ng = rawget(_G, "NetworkGlobal")
        local lobby = ng and ng.lobby
        if lobby and type(lobby.lobby_host) == "function" then
            local ok, h = pcall(lobby.lobby_host, lobby)
            if ok and type(h) == "string" and h ~= "" then return h end
        end
        if state and type(state.initial_host) == "string" and state.initial_host ~= "" then
            return state.initial_host
        end
        return nil
    end

    local function comp_state(unit, cname)
        local ea = rawget(_G, "EntityAux")
        if not ea or not unit then return nil end
        if type(ea.has_component_master) == "function" and type(ea.state_master) == "function" then
            local ok, has = pcall(ea.has_component_master, unit, cname)
            if ok and has then
                local ok2, st = pcall(ea.state_master, unit, cname)
                if ok2 and type(st) == "table" then return st end
            end
        end
        if type(ea.has_component) == "function" and type(ea.state) == "function" then
            local ok, has = pcall(ea.has_component, unit, cname)
            if ok and has then
                local ok2, st = pcall(ea.state, unit, cname)
                if ok2 and type(st) == "table" then return st end
            end
        end
        return nil
    end

    local function unit_short_path(unit, state)
        if not unit then return nil end
        local U = rawget(_G, "Unit")
        if not U or type(U.alive) ~= "function" then return nil end
        local ok_a, alive = pcall(U.alive, unit)
        if not ok_a or not alive then return nil end
        local p = nil
        if type(U.has_data) == "function" and type(U.get_data) == "function" then
            local ok_h, has = pcall(U.has_data, unit, "unit_path")
            if ok_h and has then
                local ok_d, val = pcall(U.get_data, unit, "unit_path")
                if ok_d and type(val) == "string" and val ~= "" then p = val end
            end
        end
        if not p and state then
            local es, ns = state.entity_storage, state.network_session
            local gs = rawget(_G, "GameSession")
            if es and ns and gs and type(es.go_id) == "function" and type(gs.game_object_field) == "function" then
                local ok_g, gid = pcall(es.go_id, es, unit)
                if ok_g and type(gid) == "number" and gid ~= 65535 then
                    local ok_ex, ex = true, true
                    if type(gs.game_object_exists) == "function" then
                        ok_ex, ex = pcall(gs.game_object_exists, ns, gid)
                    end
                    -- 仅在确认该 GameObject 类型确实包含 unit_path 字段时读取，避免 C++ 越界读违例（pcall 无法拦截）
                    local has_up = false
                    if ok_ex and ex and type(gs.game_object_type) == "function" then
                        if not G._go_types_loaded then
                            G._go_types_loaded = true
                            local ok1, nt = pcall(require, "lua/generated/network_object_types")
                            local ok2, fl = pcall(require, "lua/generated/game_object_fields_lookup")
                            G._go_types = ok1 and type(nt) == "table" and nt or nil
                            G._go_fields = ok2 and type(fl) == "table" and fl or nil
                        end
                        if G._go_types and G._go_fields then
                            local ok_t, tidx = pcall(gs.game_object_type, ns, gid)
                            local tname = ok_t and type(tidx) == "number" and G._go_types[tidx] or nil
                            local fmap = tname and G._go_fields[tname] or nil
                            has_up = type(fmap) == "table" and fmap.unit_path ~= nil
                        end
                    end
                    if has_up then
                        local ok_u, up_id = pcall(gs.game_object_field, ns, gid, "unit_path")
                        local ups = state.entity_spawner and state.entity_spawner.unit_paths
                        if ok_u and type(up_id) == "number" and type(ups) == "table" and type(ups[up_id]) == "string" then
                            p = ups[up_id]
                        end
                    end
                end
            end
        end
        if type(p) ~= "string" or p == "" then return nil end
        p = p:gsub("^equipment/", "")
        return clean_tok(p)
    end

    local function short_grenade(path)
        if type(path) ~= "string" or path == "" then return nil end
        local s = path:gsub("^equipment/", ""):gsub("^equipment_", "")
        s = clean_tok(s)
        return s ~= "" and s or nil
    end

    local function push_hist(list, val, limit)
        if not val or val == "" then return end
        if list[#list] ~= val and #list < limit then
            list[#list + 1] = val
        end
    end

    local function push_uniq(list, val, limit)
        if not val or val == "" then return end
        for i = 1, #list do
            if list[i] == val then return end
        end
        if #list < limit then list[#list + 1] = val end
    end

    local function same_id_list(a, b)
        if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
        for i = 1, #a do
            if a[i] ~= b[i] then return false end
        end
        return true
    end

    local function new_match(state)
        local seed = state and tonumber(state.mission_seed) or 0
        G.match = {
            seed = seed,
            start_epoch = os.time(),
            last_t = -99,
            last_snap_t = -99,
            host_peer = get_host_peer(state),
            recs = {},
            by_key = {},
            by_name = {},
            by_peer = {},
            by_slot = {},
            av_to_rec = {},
        }
    end

    local function get_or_make_rec(M, peer, name, slot)
        local cname = (name and name ~= "") and name or nil
        local pstr = (type(peer) == "string" and peer ~= "") and peer or nil
        local key = (pstr or "") .. "#" .. (cname or ("@" .. tostring(slot or 0)))
        local rec = M.by_key[key]
        if not rec and cname and M.by_name[cname] and (not pstr or not M.by_name[cname].peer or M.by_name[cname].peer == pstr) then
            rec = M.by_name[cname]
            M.by_key[key] = rec
        end
        if not rec then
            rec = {
                peer = pstr,
                name = cname,
                slot = slot,
                is_host = false,
                is_me = false,
                kills = 0,
                deaths = 0,
                teamkills = 0,
                shots = 0,
                hits = 0,
                samples = 0,
                has_stats = false,
                was_dead = false,
                primary_hist = {},
                sidearm_hist = {},
                support_hist = {},
                backpack_hist = {},
                calls = {},
            }
            M.recs[#M.recs + 1] = rec
            M.by_key[key] = rec
        end
        if pstr then
            rec.peer = pstr
            if M.by_peer[pstr] == nil then
                M.by_peer[pstr] = rec
            elseif M.by_peer[pstr] ~= rec then
                M.by_peer[pstr] = false  -- 同 peer 多名本地玩家，不可仅靠 peer 反查
            end
        end
        if cname then
            rec.name = cname
            M.by_name[cname] = rec
        end
        if type(slot) == "number" and slot > 0 then
            rec.slot = slot
            M.by_slot[slot] = rec
        end
        return rec
    end

    local function sample_game(state)
        if type(state) ~= "table" then return end
        local M = G.match
        if not M or (M.seed ~= 0 and state.mission_seed and M.seed ~= state.mission_seed) then
            new_match(state)
            M = G.match
        end
        local host_peer = get_host_peer(state)
        if host_peer then M.host_peer = host_peer end
        local players = state.players
        if type(players) ~= "table" then return end
        local U = rawget(_G, "Unit")
        for idx, entry in ipairs(players) do
            local go = type(entry) == "table" and entry.player_go
            if go and type(go.exists) == "function" and go:exists() then
                local raw_name = go:get("name")
                local name = (type(raw_name) == "string" and raw_name ~= "") and clean_name(raw_name) or nil
                local ok_o, peer = pcall(go.owner, go)
                peer = ok_o and peer or nil
                local slot = (type(entry.player_index) == "number" and entry.player_index > 0) and entry.player_index
                    or go:get("index") or idx
                local rec = get_or_make_rec(M, peer, name, slot)
                local owned = type(go.owned) == "function" and go:owned() == true
                if M.host_peer and peer and peer == M.host_peer then
                    rec.is_host = true
                elseif not M.host_peer and state.is_server and owned then
                    rec.is_host = true
                end
                if owned then
                    local gs = rawget(_G, "GameSettings")
                    local main_pad = (type(gs) == "table" and type(gs.get_main_pad_number) == "function") and gs.get_main_pad_number() or nil
                    if main_pad == nil or entry.pad_number == main_pad or not rec.is_me then
                        rec.is_me = (main_pad == nil or entry.pad_number == main_pad)
                    end
                    local st = type(entry.stats) == "table" and entry.stats or nil
                    if st then
                        rec.kills = math.floor(tonumber(st.kills) or 0)
                        rec.deaths = math.floor(tonumber(st.deaths) or 0)
                        rec.teamkills = math.floor(tonumber(st.team_kills) or 0)
                        rec.shots = math.floor(tonumber(st.shots) or 0)
                        rec.hits = math.floor(tonumber(st.hits) or 0)
                        local samp = tonumber(st.research_samples_picked_up)
                        if samp == nil then samp = tonumber(go:get("research_samples")) end
                        rec.samples = math.floor(samp or 0)
                        rec.has_stats = true
                    end
                else
                    local samp = tonumber(go:get("research_samples"))
                    if samp ~= nil and samp > (rec.samples or 0) then
                        rec.samples = math.floor(samp)
                    end
                end
                local avatar = go:get("avatar_unit")
                if avatar and U and type(U.alive) == "function" and U.alive(avatar) then
                    M.av_to_rec[avatar] = rec
                    if not owned then
                        local hst = comp_state(avatar, "health")
                        local dead = type(hst) == "table" and hst.is_dead == true
                        if dead and not rec.was_dead then
                            rec.deaths = (rec.deaths or 0) + 1
                            rec.has_stats = true
                        end
                        rec.was_dead = dead
                    end
                    local inv = comp_state(avatar, "inventory")
                    if inv then
                        local pri = unit_short_path(inv.primary_weapon, state)
                        if pri then
                            if not rec.init_primary then rec.init_primary = pri end
                            rec.primary = pri
                            push_hist(rec.primary_hist, pri, 8)
                        end
                        local side = unit_short_path(inv.sidearm_weapon, state)
                        if side then
                            if not rec.init_sidearm then rec.init_sidearm = side end
                            rec.sidearm = side
                            push_hist(rec.sidearm_hist, side, 6)
                        end
                        local sup = unit_short_path(inv.support_weapon, state)
                        if sup then push_uniq(rec.support_hist, sup, 6) end
                        local bp = unit_short_path(inv.backpack, state)
                        if bp then push_uniq(rec.backpack_hist, bp, 4) end
                        local pk = inv.perk
                        if type(pk) == "number" and pk > 0 then
                            pk = math.floor(pk)
                            if not rec.init_perk then rec.init_perk = pk end
                            rec.perk = pk
                        end
                        local gp = short_grenade(inv.grenade_unit_path)
                        if not gp and inv.held_grenade then
                            local hp = unit_short_path(inv.held_grenade, state)
                            if hp and string.find(hp, "grenade_", 1, true) then
                                gp = short_grenade(hp)
                            end
                        end
                        if gp then
                            rec.grenade = gp
                        elseif not rec.grenade and rec.perk and PERK_GRENADE[rec.perk] then
                            rec.grenade = PERK_GRENADE[rec.perk]
                        end
                        if type(inv.stratagems) == "table" then
                            local cur = {}
                            for si = 1, 12 do
                                local st_entry = inv.stratagems[si]
                                local sid = type(st_entry) == "table" and tonumber(st_entry.id) or nil
                                if sid and sid > 0 and not is_static_strat(sid) then
                                    cur[#cur + 1] = math.floor(sid)
                                end
                            end
                            if #cur > 0 then
                                if not rec.init_strats then rec.init_strats = cur end
                                rec.strats = cur
                            end
                        end
                    end
                    local cust = comp_state(avatar, "customization")
                    if cust then
                        if cust.heavy_armor == 2 then
                            rec.heavy_armor = true
                        elseif cust.heavy_armor == 1 then
                            rec.heavy_armor = false
                        end
                        if cust.all_terrain_boots == 2 then
                            rec.all_terrain_boots = true
                        elseif cust.all_terrain_boots == 1 then
                            rec.all_terrain_boots = false
                        end
                    end
                end
            end
        end
    end

    local function track_stratagem_call(sender, strat_id, owner_unit)
        local M = G.match
        if not M then return end
        local sid = tonumber(strat_id)
        if not sid or sid <= 0 then return end
        sid = math.floor(sid)
        local rec = owner_unit and M.av_to_rec[owner_unit] or nil
        if not rec and type(sender) == "string" and sender ~= "" then
            local by_p = M.by_peer[sender]
            if type(by_p) == "table" then rec = by_p end
        end
        if rec then
            rec.calls[sid] = (rec.calls[sid] or 0) + 1
        end
    end

    -- 2026-12-08：局内实时战绩快照（写到 hellbox/live-stats.txt，最多保留最近 16 局），
    -- 供掉线 / 退房 / 闪退等未进入结算画面的战绩在桌面端补齐本机（及房主视角下队友）杀敌/死亡/误杀/样本数据。
    local function flush_live_stats(state, force)
        local M = G.match
        if not M or (tonumber(M.seed) or 0) <= 0 or #(M.recs or {}) == 0 then return end
        if not (io and io.open and os and os.getenv) then return end
        local now_t = 0
        local app = rawget(_G, "Application")
        if app and type(app.time_since_launch) == "function" then
            local ok_t, tv = pcall(app.time_since_launch)
            if ok_t and type(tv) == "number" then now_t = tv end
        else
            now_t = os.clock()
        end
        if not force and (now_t - (M.last_snap_t or -99)) < 4.0 then return end
        M.last_snap_t = now_t

        local any_stat = false
        for _, rec in ipairs(M.recs) do
            if rec.has_stats then any_stat = true; break end
        end
        if not any_stat then return end

        local elapsed = math.max(0, math.floor(tonumber(state and state.time_in_game) or 0))
        local mm = state and state.mission_manager
        local total_obj, done_obj = 0, 0
        if type(mm) == "table" then
            if type(mm.get_objective_count) == "function" then
                local ok1, v1 = pcall(mm.get_objective_count, mm)
                if ok1 and type(v1) == "number" then total_obj = math.floor(v1) end
            end
            if type(mm.get_objectives_complete_count) == "function" then
                local ok2, v2 = pcall(mm.get_objectives_complete_count, mm)
                if ok2 and type(v2) == "number" then done_obj = math.floor(v2) end
            end
        end

        local snap_key = tostring(M.start_epoch or 0) .. "-" .. tostring(M.seed)
        local parts = {
            "LIVE1",
            snap_key,
            tostring(M.start_epoch or os.time()),
            tostring(os.time()),
            tostring(M.seed),
            tostring(elapsed),
            tostring(done_obj),
            tostring(total_obj),
        }
        for _, rec in ipairs(M.recs) do
            if rec.name and rec.name ~= "" then
                parts[#parts + 1] = table.concat({
                    clean_name(rec.name),
                    tostring(math.floor(rec.kills or 0)),
                    tostring(math.floor(rec.deaths or 0)),
                    tostring(math.floor(rec.teamkills or 0)),
                    tostring(math.floor(rec.shots or 0)),
                    tostring(math.floor(rec.hits or 0)),
                    tostring(math.floor(rec.samples or 0)),
                    rec.is_me and "1" or "0",
                    rec.has_stats and "1" or "0",
                }, "\t")
            end
        end
        local line = table.concat(parts, "|")
        -- 2026-12-10 性能：签名去掉两个时间字段（第 4 段写盘时刻 os.time、第 6 段 elapsed），
        -- 只有战绩 / 目标进度变了才写盘，另每 15 秒心跳一次（桌面端靠第 4 段判断新鲜度），force（退图）照写。
        local p4, p6 = parts[4], parts[6]
        parts[4], parts[6] = "", ""
        local sig = table.concat(parts, "|")
        parts[4], parts[6] = p4, p6
        local need_write = force or sig ~= M.live_sig or (now_t - (M.live_write_t or -99)) >= 15.0
        G.live_order = G.live_order or {}
        G.live_map = G.live_map or {}
        if not G.live_map[snap_key] then
            G.live_order[#G.live_order + 1] = snap_key
            while #G.live_order > 16 do
                local old_k = table.remove(G.live_order, 1)
                G.live_map[old_k] = nil
            end
        end
        G.live_map[snap_key] = line

        local data = os.getenv("APPDATA")
        if not data then return end
        local path = data .. "/Arrowhead/Helldivers/hellbox/live-stats.txt"
        -- 首次写入前保留磁盘上之前会话的旧条目（最多 16 条）
        if not G.live_loaded then
            G.live_loaded = true
            local rf = io.open(path, "r")
            if rf then
                local prev_order, prev_map = {}, {}
                for ln in rf:lines() do
                    local k = ln:match("^LIVE1|([^|]+)|")
                    if k and k ~= snap_key and not prev_map[k] then
                        prev_order[#prev_order + 1] = k
                        prev_map[k] = ln
                    end
                end
                rf:close()
                for _, k in ipairs(G.live_order) do
                    if not prev_map[k] then
                        prev_order[#prev_order + 1] = k
                    end
                    prev_map[k] = G.live_map[k]
                end
                while #prev_order > 16 do
                    local old_k = table.remove(prev_order, 1)
                    prev_map[old_k] = nil
                end
                G.live_order, G.live_map = prev_order, prev_map
            end
        end
        if not need_write then return end
        -- 回放（录像里不是本机这一局）不写盘
        local np = rawget(_G, "HellBoxNetPlayState")
        if type(np) == "table" and np.active == true then return end
        local out = {}
        for _, k in ipairs(G.live_order) do
            if G.live_map[k] then out[#out + 1] = G.live_map[k] end
        end
        -- tmp + rename 原子落盘：桌面端不会读到写了一半的文件
        local tmp = path .. ".tmp"
        local wf = io.open(tmp, "w")
        if wf then
            wf:write(table.concat(out, "\n"), "\n")
            wf:close()
            os.remove(path)
            if not os.rename(tmp, path) then
                os.remove(tmp)
            end
            M.live_sig = sig
            M.live_write_t = now_t
        end
    end

    local function track_remote_kill(victim_unit, ctx, killer_info)
        local M = G.match
        if not M or type(ctx) ~= "table" or type(ctx.state) ~= "table" or type(killer_info) ~= "table" then return end
        local st = ctx.state
        if (tonumber(st.hitpoints_real) or 1) > (tonumber(st.constitution) or 0) then return end
        local owner_u = killer_info.owner_unit
        if not owner_u then return end
        local rec = M.av_to_rec[owner_u]
        if not rec or rec.is_me then return end
        local ea = rawget(_G, "EntityAux")
        if type(ea) ~= "table" or type(ea.has_component) ~= "function" then return end
        local U = rawget(_G, "Unit")
        local owner_alive = (type(U) ~= "table" or type(U.alive) ~= "function") or U.alive(owner_u) == true
        if owner_alive and type(ea.owned) == "function" and ea.owned(owner_u) then return end  -- 本机玩家直接读 entry.stats，不重复记
        local victim_alive = victim_unit ~= nil and ((type(U) ~= "table" or type(U.alive) ~= "function") or U.alive(victim_unit) == true)
        if victim_alive and ea.has_component(victim_unit, "character") then
            rec.teamkills = (rec.teamkills or 0) + 1
        else
            rec.kills = (rec.kills or 0) + 1
        end
        rec.has_stats = true
    end

    local function find_rec_for_end(M, peer, name, slot)
        if not M then return nil end
        if peer and name then
            local r = M.by_key[peer .. "#" .. name]
            if r then return r end
        end
        if name and M.by_name[name] then return M.by_name[name] end
        if peer and type(M.by_peer[peer]) == "table" then return M.by_peer[peer] end
        if slot and M.by_slot[slot] then return M.by_slot[slot] end
        return nil
    end

    local function format_loadout_cell(pidx, rec, is_host)
        local parts = { "#L" .. tostring(pidx) }
        if is_host then parts[#parts + 1] = "h=1" end
        if rec then
            if rec.primary and rec.primary ~= "" then
                parts[#parts + 1] = "p=" .. clean_tok(rec.primary)
            end
            if rec.sidearm and rec.sidearm ~= "" then
                parts[#parts + 1] = "s=" .. clean_tok(rec.sidearm)
            end
            local gr = rec.grenade or (rec.perk and PERK_GRENADE[rec.perk])
            if gr and gr ~= "" then
                parts[#parts + 1] = "g=" .. clean_tok(gr)
            end
            if rec.perk and rec.perk > 0 then
                parts[#parts + 1] = "k=" .. tostring(rec.perk)
            end
            if rec.strats and #rec.strats > 0 then
                parts[#parts + 1] = "t=" .. table.concat(rec.strats, ",")
            end
            local armor = (rec.heavy_armor and "H" or "") .. (rec.all_terrain_boots and "B" or "")
            if armor ~= "" then
                parts[#parts + 1] = "a=" .. armor
            end
            if rec.init_primary and rec.primary and rec.init_primary ~= rec.primary then
                parts[#parts + 1] = "ip=" .. clean_tok(rec.init_primary)
            end
            if rec.init_sidearm and rec.sidearm and rec.init_sidearm ~= rec.sidearm then
                parts[#parts + 1] = "is=" .. clean_tok(rec.init_sidearm)
            end
            if rec.init_strats and rec.strats and not same_id_list(rec.init_strats, rec.strats) then
                parts[#parts + 1] = "it=" .. table.concat(rec.init_strats, ",")
            end
            if rec.primary_hist and #rec.primary_hist > 1 then
                parts[#parts + 1] = "wp=" .. table.concat(rec.primary_hist, ",")
            end
            if rec.support_hist and #rec.support_hist > 0 then
                parts[#parts + 1] = "sw=" .. table.concat(rec.support_hist, ",")
            end
            if rec.backpack_hist and #rec.backpack_hist > 0 then
                parts[#parts + 1] = "bp=" .. table.concat(rec.backpack_hist, ",")
            end
            if rec.calls and next(rec.calls) then
                local arr = {}
                for sid, cnt in pairs(rec.calls) do
                    if cnt > 0 then arr[#arr + 1] = { sid, cnt } end
                end
                table.sort(arr, function(x, y)
                    if x[2] ~= y[2] then return x[2] > y[2] end
                    return x[1] < y[1]
                end)
                local cstr = {}
                for i = 1, math.min(#arr, 10) do
                    cstr[#cstr + 1] = tostring(arr[i][1]) .. ":" .. tostring(arr[i][2])
                end
                if #cstr > 0 then parts[#parts + 1] = "c=" .. table.concat(cstr, ",") end
            end
        end
        if #parts <= 1 then return nil end
        return (table.concat(parts, ";"):gsub("[|\t\r\n]", " "))
    end

    local function record(state)
        -- 2026-11-28 修：StateMissionEnd 开机只建一个、每局都复用（game 启动脚本 mission_end = StateMissionEnd()），
        -- 以前记过一局就标 true，同一次开游戏后面的局全被当成记过了。改成记下是哪一局的统计对象（每局结算新建一个）。
        local stats = state.mission_stats_go
        if not stats or state.hellbox_result_recorded == stats then return end
        if not stats:exists() then return end
        local seed = stats:get("mission_seed") or 0
        if seed <= 0 then return end
        local player
        for _, entry in ipairs(state.players or {}) do
            -- 2026-11-14 修：结算画面的 players 表里没有 owned 字段（那是 active_players 才有的），
            -- 以前判 entry.owned 永远是空，一局都记不下来；改成问玩家对象自己是不是本机的。
            local go = entry.player_go
            if go and go:exists() and go:owned() then
                if not player or entry.pad_number == GameSettings.get_main_pad_number() then
                    player = entry.player_go
                end
            end
        end
        if not player then return end
        local deaths, kills = player:get("deaths"), player:get("kills")
        if type(deaths) ~= "number" or type(kills) ~= "number" then return end

        local drill = rawget(_G, "AIDrillMod")
        local wave = ARGUMENTS and tonumber(ARGUMENTS.start_wave)
        local enemies = rawget(_G, "EnemyParamsMod")
        local ok_items, items = pcall(mod_items)
        items = ok_items and items or {}
        if wave and wave > 1 then table.insert(items, 1, "D:wave=" .. math.floor(wave)) end
        -- 2026-11-16：武器、战备、潜兵（含无敌）改过也算自定义
        local modified = (drill and drill.cfg) or #items > 0
            or enemies and (next(enemies.common or {}) or next(enemies.ov or {}))
        local params = DifficultySettings.get_mission_params(seed)
        -- 2026-11-19「选图」设为下一局不再标训练（照常记经验），房主这边的战绩照样归到选图那两类（hellbox_start.lua played_seed）
        local start = rawget(_G, "HellBoxStart")
        local picked = state.is_training or (type(start) == "table" and start.played_seed == seed)
        local mode = picked and (modified and 2 or 1) or (modified and 3 or 0)
        local elapsed = math.max(0, math.floor(stats:get("mission_time") or 0))
        local objectives = state.objective_count or 0
        local done = state.objectives_complete_count or 0
        local epoch = os.time()
        local stamp = math.floor(Application.time_since_launch() * 1000)
        local fields = {
            epoch .. "-" .. stamp .. "-" .. seed, epoch, seed, params.enemy, params.difficulty, mode,
            flag(stats:get("mission_completed")), flag(player:get("has_extracted")), star_count(stats:get("mission_stars")),
            elapsed, done, objectives, kills, deaths, player:get("research_samples_picked_up") or 0,
            player:get("team_kills") or 0, state.total_players or 1,
        }
        -- 2026-11-13：每个玩家一格（第 17 格起），格内用 Tab 分：名字、杀敌、死亡、误杀、开枪、命中、样本、撤离、是不是自己
        local emitted = {}
        for i, entry in ipairs(state.players or {}) do
            local go = entry.player_go
            if go and go:exists() then
                local name = clean_name(go:get("name"))
                local function num(key)
                    local v = go:get(key)
                    return type(v) == "number" and math.floor(v) or 0
                end
                fields[#fields + 1] = table.concat({
                    name, num("kills"), num("deaths"), num("team_kills"), num("shots"), num("hits"),
                    num("research_samples_picked_up"), flag(go:get("has_extracted")), flag(go == player),
                }, "\t")
                local ok_o, peer = pcall(go.owner, go)
                emitted[#emitted + 1] = {
                    idx = #emitted,
                    name = name,
                    peer = ok_o and peer or nil,
                    slot = (type(entry.player_index) == "number" and entry.player_index > 0) and entry.player_index or i,
                    is_me = (go == player),
                }
            end
        end
        -- 2026-11-28 任务 H：每个玩家追加一格 #L<idx>;... 记装备（不含 Tab，老版 parse_line 自动跳过不出错）
        local ok_lo, err_lo = pcall(function()
            local M = G.match
            if M and M.seed ~= 0 and M.seed ~= seed then M = nil end
            local host_peer = get_host_peer(state) or (M and M.host_peer)
            for _, ep in ipairs(emitted) do
                local rec = find_rec_for_end(M, ep.peer, ep.name, ep.slot)
                local is_host = false
                if host_peer and ep.peer and ep.peer == host_peer then
                    is_host = true
                elseif rec and rec.is_host then
                    is_host = true
                elseif not host_peer and ep.is_me and (state.is_server or (state.total_players or 1) == 1) then
                    is_host = true
                end
                local cell = format_loadout_cell(ep.idx, rec, is_host)
                if cell then fields[#fields + 1] = cell end
            end
        end)
        if not ok_lo then log_err("loadout_write: " .. tostring(err_lo)) end
        if #items > 0 then
            local cell = "#M" .. (table.concat(items, ";"):gsub("[|%c]", " "))
            fields[#fields + 1] = string.sub(cell, 1, 700)
        end
        local row = table.concat(fields, "|")
        state.hellbox_result_recorded = stats
        G.rows[#G.rows + 1] = row
        if #G.rows > 24 then table.remove(G.rows, 1) end
        local text = table.concat(G.rows, "\n")
        while #text > N and #G.rows > 1 do  -- 信箱最多 N 字节：多人局一行更长，装不下就少留几局（桌面会存到本地文件）
            table.remove(G.rows, 1)
            text = table.concat(G.rows, "\n")
        end
        local nbytes = math.min(#text, N)
        for i = 1, nbytes do G.t[11 + i] = text:byte(i) end
        G.t[11] = nbytes
        G.t[10] = G.t[10] + 1
        -- Keep results even when the desktop was closed, where the engine permits local Lua file I/O.
        if io and io.open and os.getenv then
            local data = os.getenv("APPDATA")
            if data then
                local f = io.open(data .. "/Arrowhead/Helldivers/hellbox-results-feed.txt", "a")
                if f then f:write(row, "\n"); f:close() end
            end
        end
    end

    local function now_sec()
        local app = rawget(_G, "Application")
        if app and type(app.time_since_launch) == "function" then
            local ok, t = pcall(app.time_since_launch)
            if ok and type(t) == "number" then return t end
        end
        return os.clock()
    end

    local function hook()
        local cls = rawget(_G, "StateMissionEnd")
        if cls and type(cls.update) == "function" and cls.update ~= G.update then
            local original = cls.update
            G.update = function(self, ...)
                local result = original(self, ...)
                if self.mission_stats_go and self.hellbox_result_recorded ~= self.mission_stats_go and self.current_state
                        and self.current_state ~= MissionEndStateWaitingForData then
                    local ok, err = pcall(record, self)
                    if not ok then log_err("record: " .. tostring(err)) end
                end
                return result
            end
            cls.update = G.update
        end

        local sg = rawget(_G, "StateGame")
        if sg then
            if type(sg.on_enter) == "function" and sg.on_enter ~= G.game_enter then
                local orig_enter = sg.on_enter
                G.game_enter = function(self, ...)
                    local res = orig_enter(self, ...)
                    local ok, err = pcall(new_match, self)
                    if not ok then log_err("enter: " .. tostring(err)) end
                    return res
                end
                sg.on_enter = G.game_enter
            end
            if type(sg.update) == "function" and sg.update ~= G.game_update then
                local orig_upd = sg.update
                G.game_update = function(self, ...)
                    local res = orig_upd(self, ...)
                    local t = now_sec()
                    local M = G.match
                    if not M or (t - (M.last_t or -99)) >= 2.0 then
                        if M then M.last_t = t end
                        local ok, err = pcall(sample_game, self)
                        if not ok then log_err("sample: " .. tostring(err)) end
                        local ok2, err2 = pcall(flush_live_stats, self, false)
                        if not ok2 then log_err("live_stats: " .. tostring(err2)) end
                        if G.match then G.match.last_t = t end
                    end
                    return res
                end
                sg.update = G.game_update
            end
            if type(sg.on_exit) == "function" and sg.on_exit ~= G.game_exit then
                local orig_exit = sg.on_exit
                G.game_exit = function(self, ...)
                    local ok, err = pcall(sample_game, self)
                    if not ok then log_err("exit_sample: " .. tostring(err)) end
                    local ok2, err2 = pcall(flush_live_stats, self, true)
                    if not ok2 then log_err("exit_live_stats: " .. tostring(err2)) end
                    return orig_exit(self, ...)
                end
                sg.on_exit = G.game_exit
            end
        end

        local hc = rawget(_G, "HealthComponent")
        if hc and type(hc.update_stats) == "function" and hc.update_stats ~= G.hc_stats then
            local orig_us = hc.update_stats
            G.hc_stats = function(self, victim_unit, ctx, killer_info, ...)
                pcall(track_remote_kill, victim_unit, ctx, killer_info)
                return orig_us(self, victim_unit, ctx, killer_info, ...)
            end
            hc.update_stats = G.hc_stats
        end

        local sc = rawget(_G, "StratagemComponent")
        if sc and type(sc.rpc_activate_stratagem) == "function" and sc.rpc_activate_stratagem ~= G.strat_rpc then
            local orig_rpc = sc.rpc_activate_stratagem
            G.strat_rpc = function(self, sender, pos, strat_id, upgrade_value, owner_unit, ...)
                local ok, err = pcall(track_stratagem_call, sender, strat_id, owner_unit)
                if not ok then log_err("strat_rpc: " .. tostring(err)) end
                return orig_rpc(self, sender, pos, strat_id, upgrade_value, owner_unit, ...)
            end
            sc.rpc_activate_stratagem = G.strat_rpc
        end

        G.all_hooked = (G.update ~= nil and G.game_update ~= nil and G.strat_rpc ~= nil and G.hc_stats ~= nil)
    end
    pcall(hook)
    if not G.all_hooked and WorldManager and WorldManager.update then
        local original = WorldManager.update
        WorldManager.update = function(self, ...)
            if not G.all_hooked then pcall(hook) end
            return original(self, ...)
        end
    end
end
