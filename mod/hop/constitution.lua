return function(env)
    local records = setmetatable({}, {__mode = "k"})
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
            local eligible = unit==env.own_unit() and env.alive(unit) and not character.seated
                and weapon and env.alive(weapon) and state and Unit.get_data(weapon,"unit_path")=="equipment/wep_bolt_action_01"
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
            -- 2026-11-28 用户改：不用按 R，打一发自动补一发，弹仓总是满的或只少一发（以前是按一下 R 才一发接一发装满）。
            --   按着开火时不装（游戏里单发装填开始后开枪打断不了，只能等这一发装完）；翻滚、冲刺、切枪照原版打断。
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
