return function(env)
    local records = setmetatable({}, {__mode = "k"})
    local SINGLE_ROUND_WEAPONS = {
        ["equipment/wep_bolt_action_01"] = true, -- M2016「建构」
        ["equipment/wep_shotgun_02"] = true,     -- SG-8「制裁者」
    }
    local normal = {
        CharacterStateSprint=true, CharacterStateCarry=true, CharacterStateIdle=true,
        CharacterStateWalk=true, CharacterStateAim=true, CharacterStateAimWalk=true,
        CharacterStateFire=true, CharacterStateWalkFire=true, CharacterStateAimFire=true,
        CharacterStateAimWalkFire=true, CharacterStateDownedIdle=true, CharacterStateDownedCrawl=true,
        CharacterStateDownedAim=true, CharacterStateDownedAimFire=true,
    }
    local function finite(value)
        return type(value)=="number" and value==value and value > -math.huge and value < math.huge
    end
    return function(native)
        return function(unit, ctx, dt, component)
            local character = ctx.state
            local weapon, state = env.weapon(unit, character)
            local input = character.input
            local current = character.current_state
            local name = current and current.name
            local supported = normal[name] or name=="CharacterStateReload" or name=="CharacterStateDownedReload"
            -- 注意：env.alive(u) 查的是 health 组件（武器没有 health），武器存活必须用 Unit.alive(weapon)（env.weapon 已校验，此处显式守卫）
            -- 仅对本机自己（unit == env.own_unit()）的两把单发装填武器（M2016「建构」/ SG-8「制裁者」）生效
            local eligible = unit==env.own_unit() and env.alive(unit) and not character.seated
                and weapon and Unit.alive(weapon) and state
                and SINGLE_ROUND_WEAPONS[Unit.get_data(weapon,"unit_path")] == true
                and state.attributes and state.attributes.add_single_rounds==true and type(input)=="table"
            if not eligible then
                records[character] = nil
                return native(unit,ctx,dt,component)
            end
            local record = records[character]
            if not finite(state.rounds) or not finite(state.magazine_capacity) or not finite(state.num_mags) then
                records[character]=nil
                return native(unit,ctx,dt,component)
            end
            local game = env.game()
            if not record or record.weapon~=weapon or record.game~=game then
                record={weapon=weapon,game=game}; records[character]=record
            end
            local blocked = not supported or character.new_state or input.switch_weapon or input.interact
                or input.throw or input.dodge or input.melee or input.stratagems or input.map
                or (name=="CharacterStateCarry" and (character.is_dropping or character.carry_is_switching_weapon or character.carry_is_map))
                or (name and name:find("Downed",1,true) and input.interact_button==1)
            -- 2026-11-28 & 2026-12-14：适配两把单发装填武器（M2016「建构」/ SG-8「制裁者」），仅自己生效：
            --   不用按 R，打一发、松开开火就自动补一发（冲刺/瞄准走位照常自动补弹）；按着开火时不装，翻滚/近战/切枪打断后立刻续装。
            local fill = finite(state.rounds) and finite(state.magazine_capacity) and finite(state.num_mags)
                and state.rounds<state.magazine_capacity and state.num_mags>0
            local holding_fire = input.fire or input.fire_auto
            if blocked or not fill or not normal[name] or holding_fire or state.reloadable~=true
                or state.is_reloading or state.reload_abort
                or (name=="CharacterStateCarry" and character.carry_is_reloading) then
                return native(unit,ctx,dt,component)
            end
            local fire, auto, reload = input.fire,input.fire_auto,input.reload
            input.fire,input.fire_auto,input.reload=false,false,true
            local ok,result=pcall(native,unit,ctx,dt,component)
            input.fire,input.fire_auto,input.reload=fire,auto,reload
            if not ok then error(result) end
            return result
        end
    end
end
