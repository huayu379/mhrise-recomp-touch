local PARTS = {
    {"hp", {"hud"}, "pnl_Hud/pnl_Gauge"},
    {"name", {"hud"}, "pnl_Hud/pnl_PlayerName"},
    {"party", {"hud"}, "pnl_Hud/scrL_BuddyName"},
    {"clock", {"hud"}, "pnl_Hud/pnl_Timer"},
    {"sharpness", {"hud_Sharpness"}, "pnl_Sharpness"},
    {"minimap", {"hud_mapwindow_*"}, ""},
    {"shortcuts", {"hud_circleshortcut"}, "pnl_Customshortcut"},
    {"buffs", {"hud_LevelBuff"}, "pnl_LevelBuffList"},
    {"frost", {"hud_Frost_MR"}, "pnl_Frost_MR"},
}
local found = {}    -- {part id, gui, view, panel, key} for each part's panel in the scene now
local states = {}   -- by the panel's address: the game's position and scale, and what was written over them
local frame = 0
local bases = {}    -- each part's last box measured with the game's transforms up to date (see report)

local function call(obj, method, ...)
    local args = {...}
    local ok, v = pcall(function() return obj:call(method, table.unpack(args)) end)
    if ok then return v end
    return nil
end

local function matches(name, patterns)
    for _, p in ipairs(patterns) do
        if p == name then return true end
        if p:sub(-1) == "*" and name:sub(1, #p - 1) == p:sub(1, -2) then return true end
    end
    return false
end

local function child(obj, name)
    local c, guard = obj and call(obj, "get_Child"), 0
    while c and guard < 256 do
        if call(c, "get_Name") == name then return c end
        c = call(c, "get_Next")
        guard = guard + 1
    end
    return nil
end

local function discover()
    found = {}
    local sm = sdk.get_native_singleton("via.SceneManager")
    local smt = sdk.find_type_definition("via.SceneManager")
    local scene = sm and smt and sdk.call_native_func(sm, smt, "get_CurrentScene")
    local comps = scene and scene:call("findComponents(System.Type)", sdk.typeof("via.gui.GUI"))
    if not comps then return end
    for _, gui in ipairs(comps:get_elements()) do
        local go = call(gui, "get_GameObject")
        local name = go and call(go, "get_Name")
        if type(name) == "string" then
            for _, part in ipairs(PARTS) do
                if matches(name, part[2]) then
                    local view = call(gui, "get_View")
                    local panel = view
                    if part[3] ~= "" then
                        for step in part[3]:gmatch("[^/]+") do panel = child(panel, step) end
                    end
                    local key = panel and call(panel, "get_address")
                    if panel and key then
                        found[#found + 1] = {id = part[1], gui = gui, view = view, panel = panel, key = key}
                    end
                end
            end
        end
    end
end

local function differs(a, b) return math.abs(a - b) > 0.01 end

-- The part's place over the game's: the game's own position and scale kept apart from what's written over them
local function apply(e, p)
    local st = states[e.key]
    if not p and not st then return end
    local pos = call(e.panel, "get_Position")
    if not pos then return end
    if not p then  -- (back to the game's place)
        if st then
            if st.wx and not differs(pos.x, st.wx) and not differs(pos.y, st.wy) then
                pcall(function() e.panel:call("set_Position", Vector3f.new(st.bx, st.by, pos.z)) end)
            end
            local sc = st.wsx and call(e.panel, "get_Scale")
            if sc and not differs(sc.x, st.wsx) and not differs(sc.y, st.wsy) then
                pcall(function() e.panel:call("set_Scale", Vector3f.new(st.bsx, st.bsy, sc.z)) end)
            end
            states[e.key] = nil
        end
        return
    end
    if not st then
        st = {}
        states[e.key] = st
    end
    if not st.wx or differs(pos.x, st.wx) or differs(pos.y, st.wy) then st.bx, st.by = pos.x, pos.y end
    local tx, ty = st.bx + p[1], st.by + p[2]
    if differs(pos.x, tx) or differs(pos.y, ty) then
        pcall(function() e.panel:call("set_Position", Vector3f.new(tx, ty, pos.z)) end)
        st.changed = frame
    end
    st.wx, st.wy = tx, ty
    if p[3] ~= 100 or p[4] ~= 100 or st.wsx then
        local sc = call(e.panel, "get_Scale")
        if sc then
            if not st.wsx or differs(sc.x, st.wsx) or differs(sc.y, st.wsy) then st.bsx, st.bsy = sc.x, sc.y end
            local kx, ky = st.bsx * p[3] / 100, st.bsy * p[4] / 100
            if differs(sc.x, kx) or differs(sc.y, ky) then
                pcall(function() e.panel:call("set_Scale", Vector3f.new(kx, ky, sc.z)) end)
                st.changed = frame
            end
            st.wsx, st.wsy = kx, ky
        end
    end
end

-- What a panel shows: the boxes of its visible pictures and texts (each placed by its control point, via.gui.ControlPoint:
-- left/centre/right in the low two bits, top/centre/bottom above them), in the canvas. The panels themselves are left
-- out: they're only frames for what's in them, often far bigger (the HP gauge's ran to the screen's left edge), and so
-- is what's see-through.
local function type_name(obj)
    local ok, v = pcall(function() return obj:get_type_definition():get_full_name() end)
    return ok and v or nil
end

local function see_through(obj)
    local cs = call(obj, "get_ColorScale")
    if cs and cs.w ~= nil and cs.w <= 0.01 then return true end
    local c = call(obj, "get_Color")
    local ok, a = pcall(function() return c.a end)
    return ok and type(a) == "number" and a == 0
end

local function bounds(obj, depth, box)
    if depth > 8 or call(obj, "get_Visible") == false then return end
    local kind = type_name(obj)
    local gp = kind ~= "via.gui.Panel" and kind ~= "via.gui.View" and call(obj, "get_GlobalPosition")
    if gp and not see_through(obj) then
        local size = call(obj, "get_Size")
        local w, h = size and size.w or 0, size and size.h or 0
        local gs = call(obj, "get_GlobalScale")
        local sx, sy = gs and gs.x or 1, gs and gs.y or 1
        local cp = tonumber(call(obj, "get_ControlPoint")) or 0
        local x0 = gp.x - (cp % 4) * 0.5 * w * sx
        local y0 = gp.y - math.floor(cp / 4) * 0.5 * h * sy
        local x1, y1 = x0 + w * sx, y0 + h * sy
        if w > 0 and h > 0 then
            box[1], box[2] = math.min(box[1], x0), math.min(box[2], y0)
            box[3], box[4] = math.max(box[3], x1), math.max(box[4], y1)
            box.pictures = true
        end
    end
    local c, guard = call(obj, "get_Child"), 0
    while c and guard < 128 do
        bounds(c, depth + 1, box)
        c = call(c, "get_Next")
        guard = guard + 1
    end
end

-- Use the actual controllers: the target camera and the quest text are separate HUDs.
local function field(o,n)
    local f=o:get_type_definition():get_field(n)
    return f and f:get_data(o)
end
local function entries(scene,cls,fn)
    local list=scene:call("findComponents(System.Type)",sdk.typeof("snow.gui."..cls))
    for _,o in ipairs(list:get_elements()) do pcall(fn,o) end
end
local function add(id,panel)
    local key=panel and call(panel,"get_address")
    if not key then return end
    for _,e in ipairs(found) do if e.key==key then return e end end
    local e={id=id,panel=panel,key=key}
    found[#found+1]=e
    return e
end
-- Weapon views can also own world-space aiming controls. Translate only
-- the status branch. Unknown weapons and missing panels stay native.
local weaponStatus={
    Bowgun={"_BowgunBulletPanel","_BowgunSpecialPosPanel"},
    I_Glaive={"pnl_I_Gla_Top"},
    C_Axe={"<C_Axe>k__BackingField"},
    D_Bld={"_pnl_D_Blade_Top"},
    G_Lan={"_G_LanPanel"},
    Ham={"_HamPanel"},
    Horn={"_pnl_Horn"},
    L_Swd={"_pnl_L_Swd"},
    S_Axe={"_pnl_S_Axe"}
}
local function bindWeaponStatus(scene)
    for weapon,names in pairs(weaponStatus) do
        pcall(entries,scene,"GuiHud_Weapon_"..weapon,function(o)
            local panels={}
            for _,name in ipairs(names) do
                local panel=field(o,name)
                local key=call(panel,"get_address")
                if key then panels[key]=panel end
            end
            -- Nested status panels inherit the outer translation.
            for _,panel in pairs(panels) do
                local parent=call(panel,"get_Parent")
                for depth=1,16 do
                    if not parent then add("weapon_gauge",panel);break end
                    if panels[call(parent,"get_address")] then break end
                    parent=call(parent,"get_Parent")
                end
            end
        end)
    end
end
local function children(p)
    local out={}
    local c=call(p,"get_Child")
    while c and #out<12 do
        out[#out+1]=c
        c=call(c,"get_Next")
    end
    return out
end
local function targets(o)
    local list=field(o,"_tgCameraUIIconList")
    if not list then return end
    local items=children(list)
    for i=1,3 do
        if #items~=1 or type_name(items[1])~="via.gui.Panel" then break end
        local sub=children(items[1])
        if #sub<2 or #sub>4 then break end
        local a,b=call(sub[1],"get_Position"),call(sub[2],"get_Position")
        if not a or not b or math.abs(a.x-b.x)<55 then break end
        items=sub
    end
    for i=1,math.min(#items,4) do
        local e=add("monster",items[i])
        if e then e.slot=i end
    end
    add("button",field(o,"_tgCameraIconButtonPanel"))
end
local function visible(e)
    return (not e.gui or call(e.gui,"get_Enabled")~=false)
       and (not e.view or call(e.view,"get_Visible")~=false)
       and call(e.panel,"get_Visible")~=false
end
local function measure(e)
    local box={math.huge,math.huge,-math.huge,-math.huge}
    bounds(e.panel,0,box)
    if box.pictures then return (box[1]+box[3])/2,(box[2]+box[4])/2,box[3]-box[1],box[4]-box[2] end
end
-- As with the monster icons, measure the visible artwork and correct the residual.
-- Track the vertical axis separately: a slide-in along X must never add the Y delta twice.
local function restore(e)
    local t=e.track
    if not t or not t.last then return end
    local p=call(e.panel,"get_Position")
    if p and math.abs(p.y-t.last)<12 then
        call(e.panel,"set_Position",Vector3f.new(p.x,t.base,p.z))
    end
    t.last=nil
end
local function follow(e)
    local t=e.track or {due=frame}
    e.track=t
    if t.disabled then return end
    if not visible(e) then
        restore(e)
        t.delta=nil
        return
    end
    local p=call(e.panel,"get_Position")
    if not p then return end
    local rebuilt=t.last and math.abs(p.y-t.last)>math.abs(p.y-t.base)
    if frame>=t.due then
        t.due=frame+5
        local ok,x,y,w,h=pcall(measure,e)
        local valid=ok and x and y>=0 and y<=1080 and
          x>1000 and x<2130 and w>=20 and w<=850 and h>=12 and h<=210
        if not valid then
            if t.last then restore(e); t.disabled=true end
            return
        end
        local goal=(e.single and 188 or (e.slot==1 and 150 or 235))
        local dy=goal-y
        if math.abs(dy)>4 then
            -- On a reset the measured box may already be back at the native anchor.
            local nextY=(rebuilt and 0 or t.delta or 0)+dy
            if nextY < -730 or nextY>90 then
                restore(e); t.disabled=true; return
            end
            t.delta=nextY
        end
    end
    if not t.delta then return end
    if not t.last then t.base=p.y
    elseif rebuilt then
        -- The engine rebuilt the local position from its unmodified animation.
        t.base=p.y
    end
    local y=t.base+t.delta
    if differs(p.y,y) then call(e.panel,"set_Position",Vector3f.new(p.x,y,p.z)) end
    t.last=y
end

-- Only move live acquisition rows. The same pool is also used for chat and quest notices.
local chat, active = nil, {}
local pickups = {[4]=true,[5]=true,[12]=true,Item=true,AutoMixItem=true,NewItem=true}
local function itemRow(row, nextRows)
    local info=row:get_field("info")
    local kind=info and info:get_field("type")
    if kind and type(kind)~="number" and type(kind)~="string" then kind=kind:get_field("value__") end
    if not pickups[kind] then return end
    local panel=row:get_field("pnl_ChatInfoPanel")
    local key=panel and call(panel,"get_address")
    if key and nextRows.count<2 and call(panel,"get_Visible")~=false then
        nextRows.count=nextRows.count+1
        nextRows[key]={panel=panel,key=key,slot=nextRows.count,track=active[key] and active[key].track}
    end
end
local function noticeTick()
    if not chat then return end
    local list=chat:get_field("GuiChatInfoList")
    if not list then return end
    local count=call(list,"get_Count") or list:get_field("_size")
    if type(count)~="number" or count<0 or count>64 then return end
    if count==0 and not next(active) then return end
    local nextRows={count=0}
    local array
    for i=0,count-1 do
        local row=call(list,"get_Item",i)
        if not row then
            array=array or list:get_field("_items"):get_elements()
            row=array[i+1]
        end
        if row then pcall(itemRow,row,nextRows) end
    end
    local single=nextRows.count==1
    nextRows.count=nil
    for _,e in pairs(nextRows) do e.single=single end
    for key,e in pairs(active) do
        if not nextRows[key] then
            pcall(restore,e)
            states[key]=nil
        end
    end
    active=nextRows
    for _,e in pairs(active) do pcall(follow,e) end
end

local function bind()
    local sm=sdk.get_native_singleton("via.SceneManager")
    local scene=sdk.call_native_func(sm,sdk.find_type_definition("via.SceneManager"),"get_CurrentScene")
    pcall(entries,scene,"GuiQuestHudMapWindow",function(o)
        add("minimap",field(o,"_view"))
    end)
    chat=nil
    pcall(entries,scene,"GuiChatInfoWindow",function(o) chat=o end)
    if not chat then
        local ok,gm=pcall(sdk.get_managed_singleton,"snow.gui.GuiManager")
        chat=ok and gm and call(gm,"get_refGuiChatInfoWindow")
    end
    pcall(entries,scene,"GuiQuestHudCustomShortCircle",function(o)
        local palette=field(o,"_CustomShortPalette")
        local pe=add("palette",palette)
        local p=field(o,"_CustomShortCirclePanel")
        local e=add("circle",p)
        if e and e.id=="circle" then
            e.center=field(o,"_CustomShortCircleButton")
            for _,v in ipairs(found) do if v.id=="shortcuts" then v.split=true; if pe then pe.root=v.key end end end
        end
    end)
    pcall(entries,scene,"GuiHud_TgCamera",targets)
    bindWeaponStatus(scene)
end
local function icons(e)
    if not visible(e) then return end
    if frame%12==5 then
        local x,y,w,h=measure(e)
        if x and w>20 and w<205 and h<230 and x>0 and x<2100 then
            local wantX,wantY=460,219+96*(e.slot-1)
            local dx,dy=wantX-x,wantY-y
            if math.abs(dx)>5 or math.abs(dy)>5 then
                local old=e.place or {0,0}
                local nx,ny=old[1]+dx,old[2]+dy
                if nx>=-1560 and nx<=80 and ny>=-100 and ny<530 then
                    e.place={nx,ny,100,100}
                end
            end
        end
    end
    if e.place then apply(e,e.place) end
end
-- The Android overlay exports physical centers and radii in HUD canvas units.
-- Baseline anchors measured on the 1920x1080 game canvas, before moving its parent.
local layout={x=240,y=-289,px=-715,py=491,wheel=1.74,pad=1,cx=960,cy=716}
local previous
local function readGeometry()
    local raw=fs.read("shortcut_geometry.txt")
    if not raw or raw==previous then return end
    local a={}
    for word in raw:gmatch("%S+") do
        local n=tonumber(word)
        if not n or not (math.abs(n)<20000) then return end
        a[#a+1]=n
    end
    if #a~=9 or a[1]~=1 then return end
    local _,w,h,lx,ly,r,dx,dy,p=table.unpack(a)
    if w<1900 or h<1070 or r<=0 or p<=0 then return end
    local function clamp(v,limit) return math.min(limit,math.max(0,v)) end
    local cx,cy=w/2,h-364
    local x,y=clamp(lx,w)-(cx+258),clamp(ly,h)-(cy+193)
    layout={x=x,y=y,px=clamp(dx,w)-cx-x,py=clamp(dy,h)-cy-y,
            wheel=1.74*r/259.2,pad=p/140.4,cx=cx,cy=cy}
    previous=raw
end
local function wheel(e)
    local l=layout
    if e.id=="shortcuts" and e.split then
        apply(e,{l.x,l.y,100,100})
        return
    end
    local palette=e.id=="palette"
    local k=palette and l.pad or l.wheel
    if not e.pivot then
        local g=call(e.panel,"get_GlobalPosition")
        local c=e.center and call(e.center,"get_GlobalPosition")
        local x,y=0,0
        if palette and g then
            local root=e.root and states[e.root]
            local ax,ay=l.cx,l.cy
            if root and root.wx and root.changed and frame-root.changed>2 then
                ax,ay=ax+root.wx-root.bx,ay+root.wy-root.by
            end
            if math.abs(g.x-ax)<420 and math.abs(g.y-ay)<220 then x,y=g.x-ax,g.y-ay end
        elseif g and c and math.abs(g.x-c.x)<500 and math.abs(g.y-c.y)<500 then
            x,y=g.x-c.x,g.y-c.y
        elseif g and e.id=="shortcuts" then
            x,y=g.x-(l.cx+258),g.y-(l.cy+193)
        end
        e.pivot={x,y}
    end
    local x,y=0,0
    if palette then x,y=l.px,l.py
    elseif e.id=="shortcuts" then x,y=l.x,l.y end
    apply(e,{x+(k-1)*e.pivot[1],y+(k-1)*e.pivot[2],100*k,100*k})
end
-- Keep the original GUI transforms. 0=normal, 1=hidden, 2=zoom in QuestMapState.
local zoom,seq,release=false,0,false
local manager,window,checkUntil=nil,nil,0
local function enforce(m)
    if not m or not (zoom or release) then return end
    local state=m:get_field("QuestMapState")
    if state~=0 and state~=2 then return end
    local target=zoom and 2 or 0
    if state~=target then m:set_field("QuestMapState",target) end
    release=false
end
local function updateState()
    local m=manager or sdk.get_managed_singleton("snow.gui.QuestUIManager")
    enforce(m)
end
local function managerHook(name)
    local t=sdk.find_type_definition("snow.gui.QuestUIManager")
    sdk.hook(t:get_method(name),function(args)
        if zoom or release then manager=sdk.to_managed_object(args[2]) end
    end,function(r)
        if zoom or release then pcall(updateState) end
        return r
    end)
end
local function windowHook(name)
    local t=sdk.find_type_definition("snow.gui.GuiQuestHudMapWindow")
    sdk.hook(t:get_method(name),function(args)
        if zoom or release or frame<checkUntil then
            window=sdk.to_managed_object(args[2])
            pcall(updateState)
        end
    end,function(r)
        if zoom or release then pcall(updateState) end
        return r
    end)
end
local function optionHook()
    local t=sdk.find_type_definition("snow.gui.OptionManager")
    sdk.hook(t:get_method("getHudMapTypeState"),function() end,function(r)
        if zoom and (sdk.to_int64(r) & 0xffffffff)==0 then return sdk.to_ptr(1) end
        return r
    end)
end
local function install(fn,arg)
    local ok,why=pcall(fn,arg)
    if not ok then log.info("[map614] "..tostring(why)) end
end
install(managerHook,"update")
install(managerHook,"lateUpdate")
install(windowHook,"lateUpdate")
install(windowHook,"updateInput")
install(optionHook)
local lastAck=""
local function mapTap()
    local n=tonumber(fs.read("ab62_tap614.json"))
    if not n then return end
    if n~=seq then
        seq=n
        checkUntil=frame+150
        release=zoom and n%2==0
        zoom=n%2==1
    end
    if zoom or release then pcall(updateState) end
    if seq==0 or frame>=checkUntil then return end
    local status="OK"
    local ok,actual=pcall(function()
        local w=window or (manager and manager:get_field("refMapBehavior"))
        return w and w:get_field("oldQuestMapState")
    end)
    if ok and actual==(zoom and 2 or 0) then status="MATCH" end
    local ack=tostring(seq)..":"..status
    if ack~=lastAck then fs.write("ab62_ack614.txt",ack); lastAck=ack end
end

local function tick(e)
    -- Child of the translated shortcut HUD. Move its D-pad only, in 1080p canvas units.
    if e.id=="minimap" then return
    elseif e.id=="palette" then wheel(e)
    elseif e.id=="shortcuts" or e.id=="circle" then wheel(e)
    elseif e.id=="party" then apply(e,{1570,-190,100,100})
    elseif e.id=="monster" then icons(e)
    elseif e.id=="button" then apply(e,{-1350,50,100,100})
    else apply(e,{410,0,100,100}) end
end
-- Observe the player's attack-name action, before the training HUD consumes it.
-- Only numbers survive the callback. No writes to the live player or HUD.
local bladeLast,bladeErrors,serial=0,0,0
local owner,event,lastToken,stage,idle,reported=nil,nil,nil,0,0,0
local decoded,learned={},{}
local inTraining=false
local function positive(v) return v==true or v==1 end
local function num(v)
    if type(v)=="table" or type(v)=="userdata" then v=v:get_field("value__") end
    return tonumber(v)
end
local function bladeEvent(args)
    if not owner then return end
    local a=sdk.to_managed_object(args[2])
    local arg=sdk.to_managed_object(args[3])
    if not a or not arg then return end
    local id=num(a:get_field("_AttackNameID"))
    if not id or not ((id>=294 and id<=329) or (id>=457 and id<=461)) then return end
    local player=call(a,"getPlayerQuestBase",arg)
    if not player or call(player,"get_address")~=owner then return end
    event={id=id,cmd=num(a:get_field("_CommandNameID")),at=frame}
end
pcall(function()
    local t=sdk.find_type_definition("snow.player.fsm.PlayerFsm2ActionAttackNameUI")
    sdk.hook(t:get_method("start"),function(args) pcall(bladeEvent,args) end,function(r) return r end)
end)
-- Training-only backup when the player callback cannot be resolved.
pcall(function()
    local t=sdk.find_type_definition("snow.gui.GuiHud_TrainingInfo")
    sdk.hook(t:get_method("requestComboDisplay"),function(args)
        if not owner or not inTraining or event then return end
        pcall(function()
            local id=sdk.to_int64(args[4]) & 0xffffffff
            if (id>=294 and id<=329) or (id>=457 and id<=461) then
                event={id=id,cmd=sdk.to_int64(args[3]) & 0xffffffff,at=frame,hud=true}
            end
        end)
    end,function(r) return r end)
end)
local function identify(s)
    s=s:lower():gsub("<.->",""):gsub("%s+","")
    local function has(...)
        for _,k in ipairs({...}) do if s:find(k,1,true) then return true end end
    end
    if has("高压","高壓","高圧","condensed") then return 11 end
    if has("高出力","高輸出","高输出","ampedelement") then return 9 end
    if has("盾突","shieldthrust") then return 4 end
    if has("属性解放斩","屬性解放斬","属性解放斬","elementdischarge") then
        if has("Ⅱ","ii","２","2","二") then return 8 end
        return 7
    end
    if has("充能","装瓶","装填","裝填","チャージ") or s=="charge" or s=="充填" then return 10 end
    if has("回旋","回転","roundslash") then return 3 end
    if has("反击斩","反擊斬","回斩","回斬","二连","二連","斬り返し","returnstroke","doubleslash") then return 2 end
    if has("牵制","牽制","突进","突進","weakslash","forwardslash") then return 1 end
    if has("上捞","上撈","斬り上げ","risingslash") then
        if has("剑","劍","剣","sword") then return 2 end
        return 5
    end
    if has("纵斩","縱斬","縦斬","overheadslash") then return 6 end
end
local function resolve(e)
    if decoded[e.id]~=nil then return decoded[e.id] end
    -- Use an isolated display record for the game's own ID -> Guid conversion.
    local combo=sdk.create_instance("snow.gui.AttackCombo")
    combo:call("setAttackCombo",e.cmd or -1,e.id)
    local guid=combo:call("get_AttackMessageId")
    if not guid then return end
    local text=sdk.find_type_definition("snow.gui.SnowGuiCommonUtility"):get_method("getMessage"):call(nil,guid)
    if type(text)~="string" or text=="" then return end
    decoded[e.id]=identify(text) or 0
    return decoded[e.id]
end
local attacks={}
-- snow.player.ActionNoAttack.Attack000..045 (unsigned tag)
for _,tag in ipairs({-1259664404,-756993018,1468085018,360160671,-1859583705,-1673733005,-290409973,-691229108,-347641478,1850447521,637200324,1212846968,676979015,547593381,-2032458158,-291441440,1011930515,592341121,-1549872984,1012440933,-1626308808,-459032183,1316649860,-1863546201,-961581913,1888719657,1530819915,59409504,-459811321,-632248982,1571790381,1913773987,-1600232010,-1654251672,1252448452,-77024886,350894390,-180631000,356493771,1867152377,174893603,1472771448,2057835936,1125503992,395091722,-402429593}) do attacks[tag & 0xffffffff]=true end
local function clearBlade()
    inTraining=false
    owner,event,lastToken,stage,idle,reported=nil,nil,nil,0,0,0
end
-- Stay in title mode through logos, save prompts and character selection.
-- Loading screens may clear the player temporarily after play has begun.
local startup88=true
local function startupState(v)
    if v==startup88 then return end
    fs.write("startup88.txt",v and "1" or "0")
    startup88=v
end
local function readBlade()
    local pm=sdk.get_managed_singleton("snow.player.PlayerManager")
    local p=pm and call(pm,"findMasterPlayer")
    if not p then return 0 end
    startupState(false)
    local t=p:get_type_definition():get_full_name()
    -- Bit 7 denotes a noncombat lobby. A sheathed hunter in a quest is still a quest player.
    local areaNow=positive(call(p,"get_IsInTrainingArea"))
    if not areaNow and (positive(call(p,"get_IsLobbyPlayer")) or t:match("PlayerLobby") or t:match("LobbyPlayer")) then
        if owner or inTraining then clearBlade() end
        return 0x80
    end
    if t~="snow.player.ChargeAxe" and not t:match("ChargeAxe$") then
        if num(p:get_field("_playerWeaponType"))~=11 then return 0 end
    end
    local address=call(p,"get_address")
    if owner~=address then clearBlade(); owner=address end
    if areaNow~=inTraining then
        event,lastToken,stage,idle,reported=nil,nil,0,0,0
        inTraining=areaNow
    end
    local drawn=call(p,"isWeaponOn")
    if drawn==false or drawn==0 then
        event,lastToken,stage,idle=nil,nil,0,0
        return 3+reported
    end
    local mode=call(p,"get_Mode")
    local v
    if mode=="Sword" or num(mode)==0 then v=1
    elseif mode=="Axe" or num(mode)==1 then v=2
    else return nil end
    if positive(call(p,"isShieldBuff")) then v=v+4 end
    local raw=num(call(p,"getActionNoAttackTag"))
    local tag=raw and (raw & 0xffffffff)
    local action=tag and attacks[tag]
    local resting=tag==2193905145 or tag==265445400 or tag==2415321807
    local interrupt=tag==1281376749 or positive(call(p,"isActionStatusTag",2010177820)) or positive(call(p,"isActionStatusTag",-483779794))
    local motion=num(call(p,"getMotionID_Layer",0))
    local track=action and tag or motion
    if track==4294967295 then track=nil end
    if track then v=v+8 end
    local e=event
    event=nil
    if interrupt then
        stage=0; idle=0; v=v+16
    elseif e and frame-e.at<=5 then
        local ok,k=pcall(resolve,e)
        stage=ok and k or 0
        serial=(serial+1)%256
        idle=0
        local training=call(p,"get_IsInTrainingArea")
        local area=positive(training) and 1 or ((training==false or training==0) and 2 or 3)
        reported=(area*4+(stage>0 and 1 or 2))*0x100000
        if e.hud then reported=(stage>0 and 7 or 8)*0x100000 end
        if stage>0 and action and tag~=lastToken then
            if learned[tag] and learned[tag]~=stage then learned[tag]=0 else learned[tag]=stage end
        end
    elseif resting then
        idle=idle+1
        if idle>=3 then stage=0; v=v+32 end
    else
        idle=0
        if track and track~=lastToken then
            local known=action and learned[tag] or 0
            if known>0 then stage=known; reported=0x300000
            else stage=0 end
            serial=(serial+1)%256
        end
    end
    lastToken=track
    return reported+serial*4096+stage*256+v
end
local function syncBlade()
    local ok,v=pcall(readBlade)
    if not ok or not v or v==0 then
        bladeErrors=bladeErrors+1
        if bladeErrors<4 then return end
        clearBlade()
        v=0
    else bladeErrors=0 end
    if v~=bladeLast then
        fs.write("blade73.txt",string.format("%06X",v))
        bladeLast=v
    end
end


-- V8: live menu controllers, in 1080p UI coordinates. A tap is valid for one menu generation only.
local menu80=(function()
    local names={
        q="snow.gui.fsm.questcounter.GuiQuestCounterMenu",
        s="snow.gui.fsm.smithy.GuiSmithy",
        c="snow.gui.GuiCommonSelectWindow"}
    local live,discovered,opened,once,reverse={},{},{},{},{}
    local function remember(k,obj)
        if obj then
            if once[k] or not live[k] or frame-live[k].at>5 then opened[k]=frame end
            live[k]={o=obj,at=frame}
        end
    end
    local function installMenu(k,method)
        local t=sdk.find_type_definition(names[k])
        sdk.hook(t:get_method(method),function(a)
            local ok,o=pcall(sdk.to_managed_object,a[2])
            if ok then remember(k,o) end
        end,function(r) return r end)
    end
    for k in pairs(names) do pcall(installMenu,k,k=="c" and "updateInput" or "lateUpdate") end

    local extra={
        {"GuiCommonDialogWindow","snow.gui.GuiCommonDialogWindow","_DialogList","doOpen",120},
        {"c","snow.gui.GuiCommonSelectWindow","_ScrollListCtrl._scrL_List _scrL_ChoiceList","doOpen",120},
        {"GuiSmithyCategoryWindow","snow.gui.fsm.smithy.GuiSmithyCategoryWindow","<CategoryMaterialCursor>k__BackingField._scrL_List _ScrLCategoryMaterial","lateUpdate",110},
        {"GuiChatMenu","snow.gui.GuiChatMenu","+_MainWindowCtrl._ScrollGridFixedPhraseCtrl._scrL_Grid +_MainWindowCtrl._ScrollGridStampCtrl._scrL_Grid +_MainWindowCtrl._ScrollGridActionCtrl._scrL_Grid +_MainWindowCtrl._ScrollGridFixedPhraseEdit._scrL_Grid +_MainWindowCtrl._ScrollGridFixedPhraseAuto._scrL_Grid _MainWindowCtrl._MenuListSpeechTarget._scrL_List _MainWindowCtrl._MenuListActionSelect._scrL_List","lateUpdate",100},
        {"GuiMixMenu","snow.gui.fsm.mix.GuiMixMenu","ListSubSelectWindow._ScrLSubSelectList guiListSubWindowList_scrL SubSelectWindow._ScrLSubSelectList guiSubWindowList_scrL <itemMixListWindow>k__BackingField._ScrollListMixItemList guiMixMenuList_ItemList_scrL <itemMixListWindow>k__BackingField._ScrollListMixCatTab guiMixMenuList_CatTab_scrL","lateUpdate",95},
        {"GuiItemBoxEquipChangeWindow","snow.gui.fsm.equipchange.GuiItemBoxEquipChangeWindow","+_WeaponTypeSelectSubMenu._TopMenuGridList +_PlayerEquipBoxCtrl._EquipBoxGridCursorCtrl._scrL_Grid +@equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell._PlayerEquipBoxCtrl._EquipBoxGridCursorCtrl._scrL_Grid +_SameEquipListGrid _MyEquipScrList _PlayerEquipList._scrollList _EquipChangeArmorList +_EquipSearch._SearchElementTypeListGrid +_EquipSearch._SearchSortTypeListGrid +_EquipSearch._SearchWeaponTypeListGrid _EquipSearch._SearchBonusList _EquipSearch._SearchSlotLvList _EquipSearch._SearchHyakuryuSlotLvList _EquipSearch._SearchLockList _EquipSearch._SearchMysteryTalismanList _EquipSearch._SearchSlotList _EquipSearch._SearchSkillList +_PlayerEquipBoxCtrl._ScrGEquipBoxList @equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._BodyPartsScrList._scrollList @equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._OverWearScrList +@equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._OverIconGridList +@equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchElementTypeListGrid +@equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchSortTypeListGrid +@equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchWeaponTypeListGrid @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchBonusList @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchSlotLvList @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchHyakuryuSlotLvList @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchLockList @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchMysteryTalismanList @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchSlotList @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchSkillList +@equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell._EquipChangeWeaponListGrid +@equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell._PlayerEquipBoxCtrl._ScrGEquipBoxList _EquipChangeArmorTabList _EquipChangeArmorTabListMR _EquipChangeArmorTabListOrg _EquipSearch._SearchTabList @equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._OverWearScrListTabList @equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._OverWearScrListTabList_MR @equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._OverWearScrListTabList2_MR @equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell.equipSearch._SearchTabList","lateUpdate",80},
        {"q","snow.gui.fsm.questcounter.GuiQuestCounterMenu","_SortSearchListWindow._ScrLSortSearchList _SortSearchListWindow._SubScrLSortSearchList _scrL_SubWindow_List _scrL_QuestList _scrL_QuestTypeList _scrL_QuestTypeList2 _ArenaPrepareCounter._ScrArenaCounterList _ArenaPrepareCounter._ScrMemberList _ArenaPrepareCounter._ScrEquipList _ArenaPrepareCounter.CommonEquipList._scrollList _scrL_ConditionSetting _ArenaPrepareCounter._ScrWeaponIconList","doOpen",20},
        {"s","snow.gui.fsm.smithy.GuiSmithy","_FacilityCommonMenu._TopSubMenuList +_WeaponSubMenu._TopMenuGridList _SubSelectWindow._ScrLSubSelectList _scr_SubArmorCreateSubMenuList _SortSearchListWindow._ScrLSortSearchList _SortSearchListWindow._SubScrLSortSearchList _BuyInsectMenu._ListCtrl._scrL_List <PlayerArmorSeriesListCtrl>k__BackingField._scrL_List +<SameWeaponBoxSelectCtrl>k__BackingField._scrL_Grid _SmithyWeaponListCtrl._scrL_List +_scrG_SameEquipList _scrL_MaterialList _scrL_EquipTypeList _scrL_ArmorList _scrL_WeaponList +_ColorWindow._Panel_colorPreset +_ColorWindow._Panel_colorPresetShort _scrL_TabList _ScrLArmorRecipeSkillList _FacilityCommonMenu._TopMenuList","doOpen",20},
        {"GuiArenaCounter","snow.gui.GuiArenaCounter","_ArenaCounter._ScrArenaCounterList _ArenaCounter._ScrMemberList _ArenaCounter._ScrEquipList _ArenaCounter.CommonEquipList._scrollList _ArenaCounter._ScrWeaponIconList","doOpen",0},
        {"GuiBasicControls","snow.gui.GuiBasicControls","_parts.<ScrLLeft>k__BackingField._scrlList _parts.<ScrLRight>k__BackingField._scrlList","doOpen",0},
        {"GuiBulletDetail","snow.gui.GuiBulletDetail","+_BulletDetailTypeIconList _BulletDetailList","doOpen",0},
        {"GuiChatLog","snow.gui.GuiChatLog","_ColorOptionCtrl._SettingListCtrl._scrL_List +_ColorOptionCtrl._ColorSelectGridCtrl._scrL_Grid _ColorOptionCtrl._scrL_ColorOption +_ColorOptionCtrl._scrG_ColorBtn _scrL_Filter _scrL_Tab","doOpen",0},
        {"GuiCommonTutorialWindow","snow.gui.GuiCommonTutorialWindow","_HunterTipsListCtrl._scrL_List _PanelListCtrl._Scr_List","doOpen",0},
        {"GuiConnectList","snow.gui.GuiConnectList","_SubSelectWindow._ScrLSubSelectList +_ConnectListCtrl._scrL_Grid _InvitationSelectCtrl._scrL_List _ConnectInviteListCtrl._scrL_List _ConnectDescSelectCtrl._scrL_List _ConnectAutoInviteSelectCtrl._scrL_List","doOpen",0},
        {"GuiDLCInfo","snow.gui.GuiDLCInfo","_DlcListWindow._SortWindow._scrL_List _DlcListWindow._scrL_List _scrL_DLC_OpenList _InfoWindow._scrL_List _GetInfoWindow._scrL_List","doOpen",0},
        {"GuiDangoLog","snow.gui.GuiDangoLog","_ScrLStatusList _ScrLSkillList","doOpen",0},
        {"GuiDecoConfirmSell","snow.gui.GuiDecoConfirmSell","_GuiDecoMakeSearch._DecoSearchWindow._ScrLDecoSearchRareList _GuiDecoMakeSearch._DecoSearchWindow._ScrLDecoSearchDecoLevelList _GuiDecoMakeSearch._DecoSearchWindow._ScrLDecoSearchWishList _GuiDecoMakeSearch._DecoSearchWindow._ScrLDecoSearchWindowTabList +_GuiDecoMakeSearch._SkillListWindow._SkillListGridCursor._scrL_Grid +_EquipBoxGridList +_GuiDecoMakeSearch._SkillListWindow._ScrGSkillList","doOpen",0},
        {"GuiDecoMake","snow.gui.GuiDecoMake","_SubSelectWindow._ScrLSubSelectList _DecoSearch._DecoSearchWindow._ScrLDecoSearchRareList _DecoSearch._DecoSearchWindow._ScrLDecoSearchDecoLevelList _DecoSearch._DecoSearchWindow._ScrLDecoSearchWishList _DecoSearch._DecoSearchWindow._ScrLDecoSearchWindowTabList _DecoListWindow._CursorCtrl._scrL_List +_DecoSearch._SkillListWindow._SkillListGridCursor._scrL_Grid _ScrLMaterialList _ScrLDecoList _DecoListWindow._ScrLDecoListWindowList _ScrLCategoryList +_ScrGCategorySkillList +_DecoSearch._SkillListWindow._ScrGSkillList","doOpen",0},
        {"GuiEquipColorChange","snow.gui.GuiEquipColorChange","_EquipScrList _SubEquipScrList +_EquipColorPanel_colorPresetGrid +SetAllColorWindow._Panel_colorPreset +SetAllColorWindow._Panel_colorPresetShort +SetColorWindow1._Panel_colorPreset +SetColorWindow1._Panel_colorPresetShort +SetColorWindow2._Panel_colorPreset +SetColorWindow2._Panel_colorPresetShort +HeadAllColorWindow._Panel_colorPreset +HeadAllColorWindow._Panel_colorPresetShort +HeadColorWindow1._Panel_colorPreset +HeadColorWindow1._Panel_colorPresetShort +HeadColorWindow2._Panel_colorPreset +HeadColorWindow2._Panel_colorPresetShort +ChestAllColorWindow._Panel_colorPreset +ChestAllColorWindow._Panel_colorPresetShort +ChestColorWindow1._Panel_colorPreset +ChestColorWindow1._Panel_colorPresetShort +ChestColorWindow2._Panel_colorPreset +ChestColorWindow2._Panel_colorPresetShort +ArmAllColorWindow._Panel_colorPreset +ArmAllColorWindow._Panel_colorPresetShort +ArmColorWindow1._Panel_colorPreset +ArmColorWindow1._Panel_colorPresetShort +ArmColorWindow2._Panel_colorPreset +ArmColorWindow2._Panel_colorPresetShort +WaistAllColorWindow._Panel_colorPreset +WaistAllColorWindow._Panel_colorPresetShort +WaistColorWindow1._Panel_colorPreset +WaistColorWindow1._Panel_colorPresetShort +WaistColorWindow2._Panel_colorPreset +WaistColorWindow2._Panel_colorPresetShort +LegAllColorWindow._Panel_colorPreset +LegAllColorWindow._Panel_colorPresetShort +LegColorWindow1._Panel_colorPreset +LegColorWindow1._Panel_colorPresetShort +LegColorWindow2._Panel_colorPreset +LegColorWindow2._Panel_colorPresetShort +HSVColorWindowList[]._Panel_colorPreset +HSVColorWindowList[]._Panel_colorPresetShort","doOpen",0},
        {"GuiFreeSideList","snow.gui.GuiFreeSideList","_FreeSideListScroll _QuesrTypeScroll","doOpen",0},
        {"GuiFriendList","snow.gui.GuiFriendList","_SubMenuCtrl._ScrLSubSelectList +_ScrollGridCtrl._scrL_Grid","doOpen",0},
        {"GuiGoodList","snow.gui.GuiGoodList","_SubMenuCtrl._ScrLSubSelectList _ScrollListCtrl._scrL_List _HallSearchResultListCtrl._scrL_SearchList_MR _HallSearchResultListCtrl._scrL_SearchListLocal_MR _HallSearchResultListCtrl._scrL_CurrentSearchList","doOpen",0},
        {"GuiGuildCard","snow.gui.GuiGuildCard","_GuildCardEditCtrl._Page1._SelectWindow._SelectListCtrl._scrL_List _GuildCardEditCtrl._Page1._SelectWindow._StarListCtrl._scrL_List _GuildCardEditCtrl._Page2._SelectWindow._SelectListCtrl._scrL_List _GuildCardEditCtrl._Page2._SelectWindow._StarListCtrl._scrL_List _GuildCardEditCtrl._Page3._SelectWindow._SelectListCtrl._scrL_List _GuildCardEditCtrl._Page3._SelectWindow._StarListCtrl._scrL_List _GuildCardEditCtrl._SelectWindow._SelectListCtrl._scrL_List _GuildCardEditCtrl._SelectWindow._StarListCtrl._scrL_List _GuildCardEditCtrl._Page1._AchievementCtrl._scrL_List +_GuildCardEditCtrl._Page1._BestWeaponCtrl._scrL_Grid _GuildCardEditCtrl._Page1._PlayTimeCtrl._scrL_List _GuildCardEditCtrl._Page1._PlayStyleCtrl._scrL_List _GuildCardEditCtrl._Page1._CommentCtrl._scrL_List _GuildCardEditCtrl._Page2._PhotoCtrl._scrL_List _GuildCardEditCtrl._Page2._EquipLockCtrl._scrL_List +_GuildCardEditCtrl._Page3._PlayerEquipBoxCtrl._EquipBoxGridCursorCtrl._scrL_Grid _GuildCardViewCtrl._pageEquip._scrL_EquipList _GuildCardViewCtrl._pageEndContents._scrL_EquipmentList_EndContents _GuildCardViewCtrl._pageWeaponUseCount.graphScrollList _GuildCardViewCtrl._pageWeaponUseCount.iconScrollList +_GuildCardViewCtrl._pageAward.awardGrid _GuildCardViewCtrl._pageArenaRecord._scr_ArenaList _GuildCardViewCtrl._pageArenaRecord._scr_ArenaRecordList _GuildCardViewCtrl._pageHuntingRecord.HuntingRecordList _GuildCardEditCtrl._Page2._EquipCtrl._scrL_EquipList _GuildCardEditCtrl._Page3._scrL_EquipmentList_EndContents +_GuildCardEditCtrl._Page3._PlayerEquipBoxCtrl._ScrGEquipBoxList _GuildCardViewCtrl._pageWeaponUseCount.categoryTabScrollList _GuildCardViewCtrl._pageWeaponUseCount.graphTabScrollList _GuildCardViewCtrl._pageOtomoInfo.OtomoTabList _GuildCardViewCtrl._pageOtomoInfo.OtomoEquipList _GuildCardViewCtrl._pageOtomoInfo.AttackStatusList _GuildCardViewCtrl._pageOtomoInfo.DefenceStatusList _GuildCardViewCtrl._pageOtomoInfo.SupportActionList _GuildCardViewCtrl._pageOtomoInfo.OtomoSkillList _GuildCardViewCtrl._pageOtomoInfo.MemorySkillList _GuildCardViewCtrl._pageOtomoInfo._scrLLine _GuildCardViewCtrl._pageOtomoInfo._scrLSupport _GuildCardViewCtrl._pageOtomoInfo._scrLLineSupport","doOpen",0},
        {"GuiGuildCardSubMenu","snow.gui.GuiGuildCardSubMenu","_RecvSubMenuCtrl._ScrLSubSelectList _ViewSubMenuCtrl._ScrLSubSelectList _SendListCtrl._scrL_List _RecvListCtrl._scrL_List _ViewListCtrl._scrL_List","doOpen",0},
        {"GuiHoldBoxChange","snow.gui.GuiHoldBoxChange","+_HoldItemListGrid","doOpen",0},
        {"GuiHyakuryuAdaptor","snow.gui.GuiHyakuryuAdaptor","_scrL_Adaptor _scrL_TabList","doOpen",0},
        {"GuiItemMyset","snow.gui.GuiItemMyset","_SubSelectWindow._ScrLSubSelectList _ItemMySetMenuWindow._ItemMySetMenuListCursor._scrL_List _ItemMySetMenuWindow._ScrLActionList +_NormalItemListGrid +_BulletItemListGrid","doOpen",0},
        {"GuiItemShopLotMenu","snow.gui.GuiItemShopLotMenu","+_scrG_LotItemListGrid","doOpen",0},
        {"GuiKitchen_BBQ","snow.gui.GuiKitchen_BBQ","_scrL_Item _scrL_BonusItem _scrL_Tab","doOpen",0},
        {"GuiLiteModeWindow","snow.gui.GuiLiteModeWindow","_PanelListCtrl._Scr_List","doOpen",0},
        {"GuiMarkMenu","snow.gui.GuiMarkMenu","scrL_SubSelectWindow ListSubSelectWindow._ScrLSubSelectList scrL_MarkMenu_List scrL_Hit_Right scrL_IconMenu","doOpen",0},
        {"GuiMemberList","snow.gui.GuiMemberList","_SubSelectWindowCtrl._ScrLSubSelectList _ScrollListMemberListCtrl._scrL_List scrL_Member","doOpen",0},
        {"GuiMonsterList","snow.gui.GuiMonsterList","_MonsterListScrollCtrl._scrL_List _MonsterPartListlCtrl._scrL_List _MonsterStatusListlCtrl._scrL_List _MonsterMaterialListlCtrl._scrL_List +_PanelMonsterListCtrl._Pnl_HabitatCtrl._ScrG_Seisoku_Icon _PanelMonsterListCtrl._ScrL_Tab _MonsterMaterialDetailListlCtrl._scrL_List","doOpen",0},
        {"GuiOptionWindow","snow.gui.GuiOptionWindow","<_TopMenu>k__BackingField._TopSubMenuList <OperationOption>k__BackingField._scrL_Option _scrL_MainOption _scrL_InitOption <_TopMenu>k__BackingField._TopMenuList","doOpen",0},
        {"GuiOtomoDetail","snow.gui.GuiOtomoDetail","_ScrLPartnerOtomoList _ScrLDescriptionWindowSupport _ScrLDescriptionWindowArmorElementList _ScrLDescriptionWindowWeaponShortRangeList _ScrLDescriptionWindowWeaponLongRangeList <OtomoDetailWindowController>k__BackingField[]._ScrLAttackList <OtomoDetailWindowController>k__BackingField[]._ScrLDefenseList <OtomoDetailWindowController>k__BackingField[]._ScrLSupportActionList <OtomoDetailWindowController>k__BackingField[]._ScrLSecretSupportAction <OtomoDetailWindowController>k__BackingField[]._ScrLMemorySlotList <OtomoDetailWindowController>k__BackingField[]._ScrLOtomoSkillList <OtomoDetailWindowController>k__BackingField[]._ScrLAirouArmsList <OtomoDetailWindowController>k__BackingField[]._ScrLOverwearList <OtomoDetailWindowController>k__BackingField[]._ScrLDogArmsToolList <OtomoDetailWindowController>k__BackingField[]._ScrLDogArmsBookDogToolList <OtomoDetailWindowController>k__BackingField[]._ScrLDogArmsOrderList <OtomoDetailWindowController>k__BackingField[]._ScrLBehaviorList <OtomoDetailWindowController>k__BackingField[]._ScrLWeaponShortAttackList <OtomoDetailWindowController>k__BackingField[]._ScrLWeaponLongAttackList <OtomoDetailWindowController>k__BackingField[]._ScrLArmorDataList","doOpen",0},
        {"GuiOtomoEquipColorChange","snow.gui.GuiOtomoEquipColorChange","_OtomoEquipListCtrl._scrL_List _ScrColorList _ScrEquipList +_OtomoEquipColorPanel_colorPreset _OtomoEquipListCtrl._ScrLColorList _OtomoEquipListCtrl._ScrLVisibilityList +InnerColorWindow._Panel_colorPreset +InnerColorWindow._Panel_colorPresetShort +SetAllColorWindow._Panel_colorPreset +SetAllColorWindow._Panel_colorPresetShort +SetHeadColorWindow._Panel_colorPreset +SetHeadColorWindow._Panel_colorPresetShort +SetChestColorWindow._Panel_colorPreset +SetChestColorWindow._Panel_colorPresetShort +EquipHSVColorWindowList[]._Panel_colorPreset +EquipHSVColorWindowList[]._Panel_colorPresetShort","doOpen",0},
        {"GuiOtomoEquipMySet","snow.gui.GuiOtomoEquipMySet","_subMenuList._scrL_List _mysetSelectList._scrL_List _equipShowList._scrL_List _equipShowListColor._scrL_List _equipSwap_SelectedOtomoList._scrL_List _equipSwap_SwapTargetEquipList._scrL_List _equipSwap_SwapTargetOtomoList._scrL_List","doOpen",0},
        {"GuiOtomoListSelect","snow.gui.GuiOtomoListSelect","_OtomoListSelectRoutineCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoListSelectRoutineCtrl._SortSearchListWindow._SubScrLSortSearchList _OtomoListSelectRoutineCtrl.<OtomoListCtrl>k__BackingField._scrL_List _OtomoListSelectRoutineCtrl._ScrLOtomoList _OtomoListSelectRoutineCtrl._ScrLOtomoEquipList _OtomoListSelectRoutineCtrl._ScrLOtomoDogToolList _OtomoListSelectRoutineCtrl._ScrLOtomoColorList","doOpen",0},
        {"GuiOtomoOverWearChange","snow.gui.GuiOtomoOverWearChange","_OtomoListSelectRoutineCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoListSelectRoutineCtrl._SortSearchListWindow._SubScrLSortSearchList _OtomoEquipListCtrl._scrL_List _OtomoListSelectRoutineCtrl.<OtomoListCtrl>k__BackingField._scrL_List _ScrOtomoEquipList _ScreOverWearSelectList _OtomoEquipListCtrl._ScrLColorList _OtomoEquipListCtrl._ScrLVisibilityList _OtomoOverWearScrList +_OtomoOverWearBoxList _OtomoListSelectRoutineCtrl._ScrLOtomoList _OtomoListSelectRoutineCtrl._ScrLOtomoEquipList _OtomoListSelectRoutineCtrl._ScrLOtomoDogToolList _OtomoListSelectRoutineCtrl._ScrLOtomoColorList _OtomoScrTab _OtomoScrTab2","doOpen",0},
        {"GuiOtomoParkGuide","snow.gui.GuiOtomoParkGuide","_FacilityCommonMenu._TopSubMenuList _OtomoDojo.scrL_SubSelectWindowOtType _OtomoDojo.scrL_SubSelectWindowOtLevel _OtomoDojo._OtomoListSelectRoutineCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoDojo._OtomoListSelectRoutineCtrl._SortSearchListWindow._SubScrLSortSearchList _OtomoDojo._OtomoListSelectRoutineCtrl.<OtomoListCtrl>k__BackingField._scrL_List _OtomoDojo.scrL_ResultText _OtomoDojo.scrL_OtomoListView _OtomoDojo._OtomoListSelectRoutineCtrl._ScrLOtomoList _OtomoDojo._OtomoListSelectRoutineCtrl._ScrLOtomoEquipList _OtomoDojo._OtomoListSelectRoutineCtrl._ScrLOtomoDogToolList _OtomoDojo._OtomoListSelectRoutineCtrl._ScrLOtomoColorList _FacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiOtomoRecon","snow.gui.GuiOtomoRecon","_OtomoListSelectRoutineCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoListSelectRoutineCtrl._SortSearchListWindow._SubScrLSortSearchList _OtomoListSelectRoutineCtrl.<OtomoListCtrl>k__BackingField._scrL_List _MapListScroll _ReconStatusScroll _OtomoListSelectRoutineCtrl._ScrLOtomoList _OtomoListSelectRoutineCtrl._ScrLOtomoEquipList _OtomoListSelectRoutineCtrl._ScrLOtomoDogToolList _OtomoListSelectRoutineCtrl._ScrLOtomoColorList _ReconSpotListScroll","doOpen",0},
        {"GuiOwlMenu","snow.gui.GuiOwlMenu","_MenuListCtrl._scrL_List _ScrollListMenu +_ColorWindowBoth._Panel_colorPreset +_ColorWindowBoth._Panel_colorPresetShort +_ColorWindow1._Panel_colorPreset +_ColorWindow1._Panel_colorPresetShort +_ColorWindow2._Panel_colorPreset +_ColorWindow2._Panel_colorPresetShort","doOpen",0},
        {"GuiPlayerVisibleSetting","snow.gui.GuiPlayerVisibleSetting","_EquipScrList _EquipScrColorList","doOpen",0},
        {"GuiPoseSetMenu","snow.gui.GuiPoseSetMenu","_PoseSetMenuWindow._PoseSetMenuListCursor._scrL_List _PoseSetMenuWindow._ScrLActionList _PoseSetMenuWindow._ScrLTabList","doOpen",0},
        {"GuiQuestBoard","snow.gui.GuiQuestBoard","_TopMenuCtl._TopSubMenuList _QuestBoardListCtrl._scrL_List _MemberListCtrl._MemberList._scrL_List _scrL_QuestBoard _QuestOrderCtrl._scrL_H_Target +_QuestOrderCtrl._scrG_BuildUp _TopMenuCtl._TopMenuList","doOpen",0},
        {"GuiQuestCounterMR","snow.gui.GuiQuestCounterMR","_scrL_QuestTypeList","doOpen",0},
        {"GuiQuestMapDetailIconSelectList","snow.gui.GuiQuestMapDetailIconSelectList","MapIconSelectMenuList MapIconSelectMenuTabList","doOpen",0},
        {"GuiResultPayOff","snow.gui.GuiResultPayOff","Bossicon_ScrollList Payoff_ScrollList +scrG_HyakuryuTarget","doOpen",0},
        {"GuiResultReward","snow.gui.GuiResultReward","+RewardInfoList[].scrG_Icon detailWindow.RewardList_ScrL","doOpen",0},
        {"GuiSaveDataSelectMenu","snow.gui.GuiSaveDataSelectMenu","-","doOpen",0},
        {"GuiServantInfoWindow","snow.gui.GuiServantInfoWindow","_ServantListScroll +_ServantWeaponWindowListScroll _ServantSelectIconListScroll +_ServantDetailWeaponListScroll","doOpen",0},
        {"GuiServantSelect","snow.gui.GuiServantSelect","_ServantListScroll +_ServantWeaponWindowListScroll _ServantSelectIconListScroll +_ServantDetailWeaponListScroll","doOpen",0},
        {"GuiServantSelectInfoWindow","snow.gui.GuiServantSelectInfoWindow","_ScrollListCtrl._scrL_List _scrL_ChoiceList","doOpen",0},
        {"GuiSideQuestOrder","snow.gui.GuiSideQuestOrder","_scrL_Reward","doOpen",0},
        {"GuiSideQuestRequestMenu","snow.gui.GuiSideQuestRequestMenu","_FacilityCommonMenu._TopSubMenuList _FacilityCommonMenuSecond._TopSubMenuList _FacilityCommonMenu._TopMenuList _FacilityCommonMenuSecond._TopMenuList","doOpen",0},
        {"GuiSkillDetail","snow.gui.GuiSkillDetail","_BreakDownSkillList _BreakDownAllSkillListNum _ContentSkillList _ContentKitchenSkillList_MR _TabList","doOpen",0},
        {"GuiSupplyBox","snow.gui.GuiSupplyBox","+_SupplyBoxGridCtrl._scrL_Grid +_ScrGItemList","doOpen",0},
        {"GuiTableActionList","snow.gui.GuiTableActionList","_scrL_ActionList","doOpen",0},
        {"GuiTradeCenter","snow.gui.GuiTradeCenter","_FacilityCommonMenu._TopSubMenuList increaseItemSelectWindow._scrL_ItemList increaseItemSelectWindow._scrL_TabList _OtomoListSelectRoutineCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoListSelectRoutineCtrl._SortSearchListWindow._SubScrLSortSearchList _OtomoListSelectRoutineCtrl.<OtomoListCtrl>k__BackingField._scrL_List _scrL_TradeList _tradePointItemWindow._scrL_ShopItem otNegotiationWindow._scrL_OtomoBoostList takeOutWindow._scrL_TakeOutWindow _OtomoListSelectRoutineCtrl._ScrLOtomoList _OtomoListSelectRoutineCtrl._ScrLOtomoEquipList _OtomoListSelectRoutineCtrl._ScrLOtomoDogToolList _OtomoListSelectRoutineCtrl._ScrLOtomoColorList placeDetailWindow._scrL_OmakeItem otNegotiationWindow.otNegotiationDetailWindow._scrL_Duration _FacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiTreasureNote","snow.gui.GuiTreasureNote","+_compParts.<TreasureList>k__BackingField._scrL_Grid","doOpen",0},
        {"GuiUpdateInfoWindow","snow.gui.GuiUpdateInfoWindow","-","doOpen",0},
        {"GuiWeaponControls","snow.gui.GuiWeaponControls","_parts.<ScrLCategory>k__BackingField._scrlList _parts.<ScrLPage>k__BackingField._scrlList _parts.<ScrLTab>k__BackingField._scrlList","doOpen",0},
        {"GuiWishList","snow.gui.GuiWishList","_SubMenuList._scrL_List _ScrSubMenu _WishListCursor._scrL_List _TotalItemListCursor._scrL_List _ScrItemList _ScrMarkedList _ScrWishList _PanelCursorScrTab _ScrMarkedTab","doOpen",0},
        {"GuiAlbumMenu","snow.gui.fsm.album.GuiAlbumMenu","_ScrEditMenuList _ScrSubEditMenuList +_ScrollGridPhotoList _ScrTabList","doOpen",0},
        {"GuiBowgunCustom","snow.gui.fsm.bowgun.GuiBowgunCustom","+_PartsSelectSubWindowList +posManHallSub._scrG_SubList posManHallSub._scrL_SubOption +_ScrGWeaponList","doOpen",0},
        {"GuiCamp","snow.gui.fsm.camp.GuiCamp","_CampFacilityCommonMenu._TopSubMenuList _CampFacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiCharamakeAirou","snow.gui.fsm.charamake.GuiCharamakeAirou","_SelectMenuList _BgChangeList _OACM_TextPanel_TextList01 _OACM_TextPanel_TextList02 +_OACM_ThumbnailPanel_ThumbnailGrid +_OACM_ColorPanel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<FurColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<FurColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColor1Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColor1Window>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColor2Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColor2Window>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColor3Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<FurPatternColor3Window>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<EyeColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<EyeColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<EyeColorRWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<EyeColorRWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<EyeColorLWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<EyeColorLWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeAirouFsmManager/<InnerColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeAirouFsmManager/<InnerColorWindow>k__BackingField._Panel_colorPresetShort","doOpen",0},
        {"GuiCharamakeDog","snow.gui.fsm.charamake.GuiCharamakeDog","_SelectMenuList _BgChangeList _ODCM_TextPanel_TextList01 _ODCM_TextPanel_TextList02 +_ODCM_ThumbnailPanel_ThumbnailGrid +_ODCM_ColorPanel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<FurColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<FurColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<FurPatternColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<FurPatternColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<FurPatternColor1Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<FurPatternColor1Window>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<FurPatternColor2Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<FurPatternColor2Window>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<FurPatternColor3Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<FurPatternColor3Window>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<EyeColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<EyeColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<EyeColorRWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<EyeColorRWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<EyeColorLWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<EyeColorLWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakeDogFsmManager/<InnerColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakeDogFsmManager/<InnerColorWindow>k__BackingField._Panel_colorPresetShort","doOpen",0},
        {"GuiCharamakePlayer","snow.gui.fsm.charamake.GuiCharamakePlayer","_SelectMenuList _BgChangeList _PLCM_TextPanel_TextList +_PLCM_ThumbnailPanel_ThumbnailGrid +_PLCM_ColorPanel_colorPreset +_PLCM_SkinColorPanel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<HairColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<HairColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<EyebrowsColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<EyebrowsColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<EyeColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<EyeColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<EyeColorRWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<EyeColorRWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<EyeColorLWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<EyeColorLWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<EyelashesColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<EyelashesColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<BeardColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<BeardColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<Make1ColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<Make1ColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<Make2ColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<Make2ColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<Make3ColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<Make3ColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<InnerColorWindow>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<InnerColorWindow>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<InnerColor1Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<InnerColor1Window>k__BackingField._Panel_colorPresetShort +@charamake.GuiCharamakePlayerFsmManager/<InnerColor2Window>k__BackingField._Panel_colorPreset +@charamake.GuiCharamakePlayerFsmManager/<InnerColor2Window>k__BackingField._Panel_colorPresetShort","doOpen",0},
        {"GuiDecoChange","snow.gui.fsm.deco.GuiDecoChange","+_PlayerEquipBoxCtrl._EquipBoxGridCursorCtrl._scrL_Grid _ScrLEquipList _PlayerEquipList._scrollList _DecoListWindow._ScrLDecoListWindowList +_ScrGDecoMiniWindowGrid _ScrLEquipSlotWindowList _HyakuryuScrLEquipSlotWindowList _ScrLCategoryList +_ScrGCategorySkillList +_PlayerEquipBoxCtrl._ScrGEquipBoxList +_ScrGEquipBoxWindowSerchElementList +_ScrGEquipBoxWindowSearchWeaponTypeList _ScrLEquipBoxWindowSearchBonusList _ScrLEquipBoxWindowSearchSlotList","doOpen",0},
        {"GuiHyakuryuItemShop","snow.gui.fsm.hyakuryuitemshop.GuiHyakuryuItemShop","_FacilityCommonMenu._TopSubMenuList _BuyWindow._ScrLItemList _BuyWindow._ScrLFilterIconList _FacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiEquipMySet","snow.gui.fsm.itembox.GuiEquipMySet","_parts.<ScrLSubMenu>k__BackingField._scrlList _parts.<ScrLMySet>k__BackingField._scrL_List _parts.<ScrLMySetContents>k__BackingField _parts.<ScrLMySetContentsPigmentLocked>k__BackingField._scrlList _parts.<ScrLMySetContentsPigment>k__BackingField._scrlList _params[].<ScrLL>k__BackingField._scrollList _params[].<ScrLR>k__BackingField._scrollList","doOpen",0},
        {"GuiHunterMySet","snow.gui.fsm.itembox.GuiHunterMySet","_SubSelectWindow._ScrLSubSelectList _ScrLMyset +_ItemMysetPanel._GuiItemPouch._NormalItemListGrid +_ItemMysetPanel._GuiItemPouch._BulletItemListGrid _EquipMysetPanel._EquipList._scrollList _EquipMysetPanel._OverwearList._scrollList _EquipMysetPanel._ScrEpuipColor","doOpen",0},
        {"GuiItemBoxMenu","snow.gui.fsm.itembox.GuiItemBoxMenu","_FacilityMenu._TopSubMenuList _SubSelectWindow._ScrLSubSelectList _FacilityMenu._TopMenuList _ScrLTopMenuList","doOpen",0},
        {"GuiWeaponSwapSkillWindow","snow.gui.fsm.itembox.GuiWeaponSwapSkillWindow","_scrL_SubSelectWindow ListSubSelectWindow._ScrLSubSelectList _scrL_EquipTechnique_SwitchList _scrL_EquipTechnique_SelectList _scrL_ScrollSelect _scrL_EquipTechnique_MySetTop _scrL_EquipTechnique _scrL_WeaponTechnique","doOpen",0},
        {"GuiItemShop","snow.gui.fsm.itemshop.GuiItemShop","_FacilityMenu._TopSubMenuList _BuyWindow._ScrLItemList _BuyWindow._ScrLFilterIconList _FacilityMenu._TopMenuList","lateUpdate",0},
        {"GuiItemShopMakaAlchemyMenu","snow.gui.fsm.itemshop.GuiItemShopMakaAlchemyMenu","+_SkillListWindow._SkillListGridCursor._scrL_Grid _scrL_CategoryMaterialList _scrL_AlchemyList +_scrG_ReserveTalismanList +_scrG_ReserveAlchemyList +_scrG_TalismanList +_SkillListWindow._ScrGSkillList","doOpen",0},
        {"GuiKitchen","snow.gui.fsm.kitchen.GuiKitchen","_KitchenFacilityCommonMenu._TopSubMenuList _KitchenSubSelectWindow._ScrLSubSelectList +_ScrGDangoMenuList _ScrLMysetList _ScrLDangoSelectedList _KitchenFacilityCommonMenu._TopMenuList","lateUpdate",0},
        {"GuiKitchenTable","snow.gui.fsm.kitchen.GuiKitchenTable","_KitchenTableFacilityCommonMenu._TopSubMenuList _KitchenTableFacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiOtomoBoard","snow.gui.fsm.otomoboard.GuiOtomoBoard","_OtomoListSelectCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoListSelectCtrl._SortSearchListWindow._SubScrLSortSearchList <_OtomoDirectWindow>k__BackingField._ScrlOtomoDirectSubWindowItemList _OtomoBoardFacilityCommonMenu._TopSubMenuList _OtomoListSelectCtrl.<OtomoListCtrl>k__BackingField._scrL_List <_OtomoDirectWindow>k__BackingField._TypeSelectList._scrL_List <_OtomoDirectWindow>k__BackingField._ItemSelectList._scrL_List _ScrLPartnerOtomoList _OtomoListSelectCtrl._ScrLOtomoList _OtomoListSelectCtrl._ScrLOtomoEquipList _OtomoListSelectCtrl._ScrLOtomoDogToolList _OtomoListSelectCtrl._ScrLOtomoColorList <_OtomoDirectWindow>k__BackingField._ScrLOtomoDirectListWindowItemList _OtomoBoardFacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiOtomoEquipChange","snow.gui.fsm.otomoequipchange.GuiOtomoEquipChange","_SortSearchListWindow._ScrLSortSearchList _SortSearchListWindow._SubScrLSortSearchList _OtomoEquipListCtrl._scrL_List _OtomoEquipListCtrl._ScrLColorList _OtomoEquipListCtrl._ScrLVisibilityList _ScrLOtomoListEquip _ScrLOtomoListDogTool _ScrLOtomoListEquipVisible +_ScrGEquipWeaponEquipIconList +_ScrGEquipWeaponEquipIconList_Old +_ScrGDogToolIconList","doOpen",0},
        {"GuiOtomoHire","snow.gui.fsm.otomohire.GuiOtomoHire","_OtomoHireFacilityCommonMenu._TopSubMenuList <ScoutOverviewView>k__BackingField._PropertyList._scrL_List _ScrLOtomoList _OtomoHireFacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiViewOtomoLearnSkill","snow.gui.fsm.otomoskill.GuiViewOtomoLearnSkill","_SortSearchListWindow._ScrLSortSearchList _SortSearchListWindow._SubScrLSortSearchList _ForgetRowScrl _ForgetCursorScrl _LearnRowScrl _LearnCursorScrl _OtomoRowScrl _ConditionRowScrl","doOpen",0},
        {"GuiViewOtomoNormalSupport","snow.gui.fsm.otomoskill.GuiViewOtomoNormalSupport","_ForgetRowScrl _ForgetCursorScrl _LearnRowScrl _LearnCursorScrl","doOpen",0},
        {"GuiViewOtomoSecretSupport","snow.gui.fsm.otomoskill.GuiViewOtomoSecretSupport","+_ScrollGrid _IconScrollList","doOpen",0},
        {"GuiViewSkillMemory","snow.gui.fsm.otomoskill.GuiViewSkillMemory","_Scrl","doOpen",0},
        {"GuiOtomoSmithy","snow.gui.fsm.otomosmithy.GuiOtomoSmithy","_OtomoSmithyEquipMakeSubSelectWindow._ScrLSubSelectList _OtomoSmithyOtomoListSortWindow._ScrLSortSearchList _OtomoSmithyOtomoListSortWindow._SubScrLSortSearchList _OtomoSmithyFacilityCommonMenu._TopSubMenuList _OtomoListSelectRoutineCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoListSelectRoutineCtrl._SortSearchListWindow._SubScrLSortSearchList _OtomoListSelectRoutineCtrl.<OtomoListCtrl>k__BackingField._scrL_List _OtomoSmithySeriesListCtrl._scrL_List _ScrLOtomoSmithyEquipMakeSeriesList _ScrLOtomoSmithyEquipMakeSeriesEquipList _ScrLOtomoSmithyOtomoList _OtomoListSelectRoutineCtrl._ScrLOtomoList _OtomoListSelectRoutineCtrl._ScrLOtomoEquipList _OtomoListSelectRoutineCtrl._ScrLOtomoDogToolList _OtomoListSelectRoutineCtrl._ScrLOtomoColorList <ViewExchangeScrap>k__BackingField._ScrapListView._ItemList <ViewExchangeScrap>k__BackingField._PlayerItemListView._ItemList <ViewExchangeScrap>k__BackingField._MaterialListView._ItemList _ScrLOtomoSmithyEquipMakeSingleRecipeList _OtomoSmithySeriesListCtrl._ScrLTabList _OtomoSmithyFacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiOtomoSpyUnitMainControll","snow.gui.fsm.otomospy.GuiOtomoSpyUnitMainControll","_OtomoListSelectRoutineCtrl._SortSearchListWindow._ScrLSortSearchList _OtomoListSelectRoutineCtrl._SortSearchListWindow._SubScrLSortSearchList _OtomoListSelectRoutineCtrl.<OtomoListCtrl>k__BackingField._scrL_List _ScrSelectedRouteList _ScrSelectStage _ScrRootList _ScrOtomoUnitList _ScrReceiveSpyUnit _ScrRewardList _OtomoListSelectRoutineCtrl._ScrLOtomoList _OtomoListSelectRoutineCtrl._ScrLOtomoEquipList _OtomoListSelectRoutineCtrl._ScrLOtomoDogToolList _OtomoListSelectRoutineCtrl._ScrLOtomoColorList _ScrRootInfo","doOpen",0},
        {"GuiOtomoSpyUnitReturn","snow.gui.fsm.otomospy.GuiOtomoSpyUnitReturn","_ScrL_bag _ScrSelectedRoute","doOpen",0},
        {"GuiOtomoSpyUnitTitleMenu","snow.gui.fsm.otomospy.GuiOtomoSpyUnitTitleMenu","_FacilityMenu._TopSubMenuList _ScrCounterList _ScrProcess _ScrOtomoList _ScrMapList _FacilityMenu._TopMenuList","doOpen",0},
        {"GuiPointShop","snow.gui.fsm.pointshop.GuiPointShop","_FacilityMenu._TopSubMenuList _BuyWindow._ScrLItemList _BuyWindow._ScrLFilterIconList _FacilityMenu._TopMenuList","lateUpdate",0},
        {"GuiPointShopPointGetMenu","snow.gui.fsm.pointshop.GuiPointShopPointGetMenu","-","doOpen",0},
        {"snow.gui.fsm.postman.GuiPostMan","snow.gui.fsm.postman.GuiPostMan","_FacilityCommonMenu._TopSubMenuList _scrL_HallList _FacilityCommonMenu._TopMenuList","doOpen",0},
        {"GuiQuestCounterOrder","snow.gui.fsm.questcounter.GuiQuestCounterOrder","_scrL_OH2_SubMissionList _scr_AR_EquipList","doOpen",0},
        {"GuiAntique","snow.gui.fsm.roomservice.GuiAntique","_scrL_AntiqueList _scrL_PhotoList _scrL_AntiqueItemList","doOpen",0},
        {"GuiGallery","snow.gui.fsm.roomservice.GuiGallery","+_scrG_SmallPhoto","doOpen",0},
        {"GuiRoomService","snow.gui.fsm.roomservice.GuiRoomService","_FacilityMenu._TopSubMenuList _scrL_ChangeBGMList _scrL_BGMList scrL_AntiqueItemList _FacilityMenu._TopMenuList","doOpen",0},
        {"GuiCustomBuildup","snow.gui.fsm.smithy.GuiCustomBuildup","+_PlayerEquipBoxCtrl._EquipBoxGridCursorCtrl._scrL_Grid +_PanelSkillListWindow._SkillListGridCursor._scrL_Grid +_PlayerEquipBoxCtrl._ScrGEquipBoxList +_EquipSearch._SearchElementTypeListGrid +_EquipSearch._SearchSortTypeListGrid +_EquipSearch._SearchWeaponTypeListGrid _EquipSearch._SearchBonusList _EquipSearch._SearchSlotLvList _EquipSearch._SearchHyakuryuSlotLvList _EquipSearch._SearchLockList _EquipSearch._SearchMysteryTalismanList _EquipSearch._SearchSlotList _EquipSearch._SearchSkillList _ListCustomCategory _ListCustomCost _ListMaterialItem +_PanelSkillListWindow._ScrGSkillList _EquipSearch._SearchTabList _WeaponStatusPanel._WeaponParam_Slot_List _WeaponStatusPanel._WeaponParam_HyakuryuDecoSlot_List _CustomResult._LeftArmorPanel._ArmorParam_Slot_List _CustomResult._LeftArmorPanel._ArmorParam_Element_List _CustomResult._LeftArmorPanel._ArmorParam_pnl_skillEquip_ScrL _CustomResult._LeftArmorPanel._ArmorParam_pnl_skillEquip_ScrL_Line _CustomResult._RightArmorPanel._ArmorParam_Slot_List _CustomResult._RightArmorPanel._ArmorParam_Element_List _CustomResult._RightArmorPanel._ArmorParam_pnl_skillEquip_ScrL _CustomResult._RightArmorPanel._ArmorParam_pnl_skillEquip_ScrL_Line _SlotBonusStatusPanel._WeaponParam_Slot_List _SlotBonusStatusPanel._WeaponParam_HyakuryuDecoSlot_List","doOpen",0},
        {"GuiHyakuryuProcess","snow.gui.fsm.smithy.GuiHyakuryuProcess","+_ScrGWeaponList _ScrLSlotList _ScrLSkillList _ScrLMaterialList","doOpen",0},
        {"GuiActionSliderEditWindow","snow.gui.fsm.startmenu.GuiActionSliderEditWindow","+_ChatCtrl._ScrollGridFixedPhraseCtrl._scrL_Grid +_ChatCtrl._ScrollGridStampCtrl._scrL_Grid +_ChatCtrl._ScrollGridActionCtrl._scrL_Grid +_ChatCtrl._ScrollGridFixedPhraseEdit._scrL_Grid +_ChatCtrl._ScrollGridFixedPhraseAuto._scrL_Grid _ChatCtrl._MenuListSpeechTarget._scrL_List _ChatCtrl._MenuListActionSelect._scrL_List _scrL_Icon _scrL_SortList _scrL_Communication _scrL_Tab","doOpen",0},
        {"GuiChatLogWindow","snow.gui.fsm.startmenu.GuiChatLogWindow","+_ColorOptionSubMenu _ChatLogColorOptionList _FilterList","doOpen",0},
        {"GuiCustomShortcutWindow","snow.gui.fsm.startmenu.GuiCustomShortcutWindow","<_SubWindow>k__BackingField._ScrLSubSelectList <_SubWindowMix>k__BackingField._ScrLSubSelectList +<_ChatCtrl>k__BackingField._ScrollGridFixedPhraseCtrl._scrL_Grid +<_ChatCtrl>k__BackingField._ScrollGridStampCtrl._scrL_Grid +<_ChatCtrl>k__BackingField._ScrollGridActionCtrl._scrL_Grid +<_ChatCtrl>k__BackingField._ScrollGridFixedPhraseEdit._scrL_Grid +<_ChatCtrl>k__BackingField._ScrollGridFixedPhraseAuto._scrL_Grid <_ChatCtrl>k__BackingField._MenuListSpeechTarget._scrL_List <_ChatCtrl>k__BackingField._MenuListActionSelect._scrL_List _TopSelectPaletteScrollList _AssignedSetIconScrollList <_MixWindow>k__BackingField._ScrollListMixItemList _OtherScrollList _TabSelectScrollList <_MixWindow>k__BackingField._ScrollListMixCatTab _PaletteSetTabScrollList","doOpen",0},
        {"GuiEnvCreatureWindow","snow.gui.fsm.startmenu.GuiEnvCreatureWindow","_ScrEnvItemList","doOpen",0},
        {"GuiEnvItemCageWindow","snow.gui.fsm.startmenu.GuiEnvItemCageWindow","_ScrEnvItemCageList","doOpen",0},
        {"GuiOptHudVisibleSelectWindow","snow.gui.fsm.startmenu.GuiOptHudVisibleSelectWindow","_HudItemScrollList","doOpen",0},
        {"GuiPayOffItemWindow","snow.gui.fsm.startmenu.GuiPayOffItemWindow","_scrL_ItemListUpper _scrL_ItemListLower _scrL_Tab","doOpen",0},
        {"GuiSTMEquipDetail","snow.gui.fsm.startmenu.GuiSTMEquipDetail","_scrL_Square _equipList._scrollList _overwearList._scrollList","doOpen",0},
        {"GuiSTMQuestInfo","snow.gui.fsm.startmenu.GuiSTMQuestInfo","_scrL_Hyakuryu_main _scrL_Hyakuryu_sub _scrL_Hyakuryu_sub2 _scrL_DefaultPage_DetailsTarget","doOpen",0},
        {"GuiSTMSideQuestOrderMenu","snow.gui.fsm.startmenu.GuiSTMSideQuestOrderMenu","_scrL_QuestList _scrL_Tab","doOpen",0},
        {"GuiTitleMenu","snow.gui.fsm.title.GuiTitleMenu","_scrL_MenuList","doOpen",0},
        {"GuiTrainingCounter","snow.gui.fsm.trainingcounter.GuiTrainingCounter","_FacilitycCommonMenu._TopSubMenuList _FacilitycCommonMenu._TopMenuList","doOpen",0},
        {"GuiMysteryLabo","snow.gui.labo.GuiMysteryLabo","_TopMenuCtl._TopSubMenuList _GUIMysteryLaboTradePointItem._ScrL_ShopItem _GUIMysteryLaboTradePointItem._ScrLFilterIconList _TopMenuCtl._TopMenuList","doOpen",0},
        {"snow.gui.postman.GuiPostMan","snow.gui.postman.GuiPostMan","_TopMenuCtl._TopSubMenuList +_HallInfo._HallSubWin._scrG_SubList _HallInfo._HallSubWin._scrL_SubOption +_HallSearch._HallSubWin._scrG_SubList _HallSearch._HallSubWin._scrL_SubOption +_HallSettingUpdate._HallSubWin._scrG_SubList _HallSettingUpdate._HallSubWin._scrL_SubOption _HallSearch._SearchResultList._scrL_SearchList_MR _HallSearch._SearchResultList._scrL_SearchListLocal_MR _HallSearch._SearchResultList._scrL_CurrentSearchList _TopMenuCtl._TopMenuList","doOpen",0},
        {"GuiItemPouchWindow","snow.gui.GuiItemPouchWindow","_SubSelectWindow._ScrLSubSelectList +_NormalItemListGrid +_ExtraItemListGrid +_BulletItemListGrid +_RegularItemListGrid +_LunchItemListGrid +_OtDogPouchItemListGrid","doOpen",-15},
        {"GuiItemBoxWindow","snow.gui.GuiItemBoxWindow","+_ItemBoxItemListGrid _ScrLFilterIconList","doOpen",-18},
        {"GuiItemDetailWindow","snow.gui.GuiItemDetailWindow","_PlayerSelectList._ScrLPlayerSelectList","doOpen",-25},
        {"GuiEquipDetail","snow.gui.GuiEquipDetail","_scrL_Atk _scrL_Def _scrL_Action _EquipDetailWindowData[]._LRCursorSquareList _EquipDetailWindowData[]._WeaponParam_Slot_List _EquipDetailWindowData[]._WeaponParam_HyakuryuDecoSlot_List _EquipDetailWindowData[]._ArmorParam_Slot_List _EquipDetailWindowData[]._ArmorParam_Element_List _EquipDetailWindowData[]._ExplainParam_HyakuryuSlotName _EquipDetailWindowData[]._ExplainParam_HyakuryuSlotProcess_List _EquipDetailWindowData[]._Bullet_Param_List _EquipDetailWindowData[]._BuffWindowBuffList _EquipDetailWindowData[].<HyakuryuFortView>k__BackingField._BonusList._scrL_List _EquipDetailWindowData[].<HyakuryuFortView>k__BackingField._SkillList._scrL_List _EquipDetailWindowData[].<HyakuryuFortView>k__BackingField._HuntingMachineList._scrL_List","doOpen",-30},
        {"GuiLobbyHudMapWindow","snow.gui.GuiLobbyHudMapWindow","_FacilityCommonMenuCtrl._TopSubMenuList _BgChangeTab _FacilityCommonMenuCtrl._TopMenuList","lateUpdate",-40},
        {"GuiQuestMapDetailWindow","snow.gui.GuiQuestMapDetailWindow","MapIconCategorySquareList MapBossList MapFastTravelList","doOpen",-40},
        {"GuiStartMenu","snow.gui.fsm.startmenu.GuiStartMenu","_ScrLSubWindowList _HierarchyScrlList[] @startmenu.GuiStartMenuFsmManager/<ActionSliderPoseSetWindow>k__BackingField._PoseSetMenuListCursor._scrL_List @startmenu.GuiStartMenuFsmManager/<customShortCutPoseSetWindow>k__BackingField._PoseSetMenuListCursor._scrL_List <PlayerSelectListCtrl>k__BackingField._ScrLPlayerSelectList @startmenu.GuiStartMenuFsmManager/<ActionSliderPoseSetWindow>k__BackingField._ScrLActionList @startmenu.GuiStartMenuFsmManager/<customShortCutPoseSetWindow>k__BackingField._ScrLActionList _IconMenuList @startmenu.GuiStartMenuFsmManager/<ActionSliderPoseSetWindow>k__BackingField._ScrLTabList @startmenu.GuiStartMenuFsmManager/<customShortCutPoseSetWindow>k__BackingField._ScrLTabList _MenuList","lateUpdate",-50},
    }

    for _,a in ipairs(extra) do
        local k=a[1]
        reverse[a[2]]=k
        if not names[k] then
            names[k]=a[2]
            once[k]=a[4]=="doOpen"
            pcall(installMenu,k,a[4])
        end
    end
    local function findMenus()
        local sm=sdk.get_native_singleton("via.SceneManager")
        local scene=sdk.call_native_func(sm,sdk.find_type_definition("via.SceneManager"),"get_CurrentScene")
        local found={}
        local function scan(n,k)
            local comps=scene:call("findComponents(System.Type)",sdk.typeof(n))
            for _,o in ipairs(comps:get_elements()) do
                local id=k or reverse[type_name(o)]
                if id and call(o,"isOpen")==true then found[id]=o end
            end
        end
        pcall(scan,"snow.gui.GuiRootBaseBehavior")
        for _,k in ipairs({"q","s","c"}) do
            if not found[k] then pcall(scan,names[k],k) end
        end
        discovered=found
    end
    local function obj(k)
        local a=live[k]
        local o=a and (once[k] or frame-a.at<5) and a.o or discovered[k]
        if o and call(o,"isOpen")~=false then return o end
        if once[k] and a and frame-a.at>3 then live[k]=nil end
    end
    local function get(o,n)
        if not o then return end
        local ok,v=pcall(function() return o:get_field(n) end)
        if ok then return v end
    end
    local function visible(o)
        if not o then return false end
        local a=call(o,"get_ActualVisible")
        if a==nil then a=call(o,"get_Visible") end
        return a==true or a==1
    end
    local function addr(o)
        if not o then return nil end
        local id=call(o,"get_address")
        if id then return id end
        local ok,v=pcall(function() return o:get_address() end)
        if ok then return v end
        return nil
    end
    local function list(o,n,k)
        local l=get(o,n)
        if not visible(l) then return end
        local count=call(l,"get_ItemCount")
        if type(count)=="number" and count<=0 then return end
        if not call(l,"get_SelectedItem") and not tonumber(call(l,"get_CursorIndex")) then return end
        return {l=l,k=k,key=k..":"..n..":"..tostring(addr(l))..":"..tostring(tonumber(count) or 0)}
    end
    local function menus(o,fields)
        for field in fields:gmatch("%S+") do
            local root,leaf=field:match("^([^.]+)%.(.+)$")
            local m
            if root then m=list(get(o,root),leaf,6) else m=list(o,field,6) end
            if m then return m end
        end
    end
    -- Viewport coordinates in the game's 1920x1080 UI. Each line describes
    -- the first center, pitch, columns and rows. A highlight may slide sideways.
    local layouts={
        quests={x=455,y=296,w=848,h=72,cols=1,rows=8},
        counter={x=274,y=214,w=472,h=65,cols=1,rows=9},
        smith={x=244,y=203,w=384,h=64,cols=1,rows=10},
        weapons={x=675,y=203,w=390,h=64,cols=2,rows=7},
        tree={x=391,y=257,w=79,h=76,cols=7,rows=9}
    }
    local function cell(g,x,y)
        local c=math.floor((x-g.x)/g.w+0.5)
        local r=math.floor((y-g.y)/g.h+0.5)
        if c>=0 and c<g.cols and r>=0 and r<g.rows then return r*g.cols+c end
    end
    local function number(v)
        if type(v)=="number" then return v end
        if v then return tonumber((get(v,"value__"))) end
    end
    local fallback={}
    local function manager(name)
        local full="snow.gui.fsm."..name
        local ok,m=pcall(sdk.get_managed_singleton,full)
        if ok and m then return m end
        -- Some builds expose the FSM only as a scene component.
        local entry=fallback[name]
        if not entry or frame-entry.at>=30 or frame-entry.used>4 then
            entry={at=frame}
            fallback[name]=entry
            pcall(function()
                local sm=sdk.get_native_singleton("via.SceneManager")
                local scene=sdk.call_native_func(sm,sdk.find_type_definition("via.SceneManager"),"get_CurrentScene")
                local comps=scene:call("findComponents(System.Type)",sdk.typeof(full))
                for _,o in ipairs(comps:get_elements()) do
                    if type_name(o)==full then entry.o=o;break end
                end
            end)
        end
        entry.used=frame
        return entry.o
    end
    local function property(o,n)
        if not o then return nil end
        local v=call(o,"get_"..n)
        if v~=nil then return v end
        return (get(o,"<"..n..">k__BackingField"))
    end
    local function screen(k,layout,l,cur,state)
        local g=layouts[layout]
        local page=property(cur,"pageCursor")
        local no=page and number(property(page,"pageNo"))
        local n=cur and number(call(cur,"getUseListItemNum"))
        if not n or n<1 then n=l and tonumber(call(l,"get_ItemCount")) end
        if not n or n<1 or g.cols>1 then n=g.cols*g.rows end
        n=math.min(n,g.cols*g.rows)
        -- Never stringify managed structs (ScrollGrid.ItemCount is a Uint2).
        local id=table.concat({layout,state or -1,no or 0,n},":")
        return {k=k,g=g,l=l,cur=cur,n=n,key=id,tree=layout=="tree"}
    end
    local qCursors={[0]="TopMenuCursor",[1]="LevelMenuCursor",[2]="RankMenuCursor",[3]="QuestMenuCursor"}

    local function counter(q)
        local mgr=manager("questcounter.GuiQuestCounterFsmManager")
        local state=number(property(mgr,"QuestCounterState"))
        if visible(get(q,"_pnl_Setting_SubWindow")) then return list(q,"_scrL_SubWindow_List",6) end
        if visible(get(q,"_pnl_Setting_MainWindow")) then return list(q,"_scrL_ConditionSetting",6) end
        if visible(get(q,"_ItemNumSelectWindowPanel")) or visible(get(q,"_LevelControlNumSelectWindowPanel")) then return end
        local quests=get(q,"_scrL_QuestList")
        local a,b=get(q,"_scrL_QuestTypeList"),get(q,"_scrL_QuestTypeList2")
        local types=visible(b) and b or (visible(a) and a)
        local cur=qCursors[state] and property(mgr,qCursors[state])
        if types and state and state>=0 and state<=2 then
            return screen(2,"counter",types,cur,state)
        end
        if visible(quests) then return screen(1,"quests",quests,state==3 and cur or nil,state) end
        if types then return screen(2,"counter",types,cur,state) end
        return list(q,"_scrL_SubWindow_List",6) or list(q,"_scrL_ConditionSetting",6)
    end
    -- V8.5 screen layouts. Geometry is measured in game coordinates; controller
    -- bindings supply the cursor and the page key indicated by the original UI.
    layouts.freeSide={x=397,y=260,w=730,h=69,cols=1,rows=8}
    layouts.start={x=228,y=355,w=337,h=39,cols=1,rows=16}
    layouts.material={x=681,y=298,w=638,h=50,cols=1,rows=8}
    layouts.armor={x=1067,y=240,w=75,h=141,cols=5,rows=5}
    layouts.mix={x=311,y=447,w=520,h=41,cols=1,rows=10}
    layouts.phrase={x=706,y=271,w=466,h=118,cols=2,rows=6}
    local function pageNumber(c)
        return number(property(c,"pageNo")) or number(call(c,"getPageNo"))
    end
    local function control(owner,field)
        return get(owner,field) or property(owner,field)
    end
    local function scope(k,l,g,cur,code,tab)
        local m=screen(k,g,l,cur,code)
        m.name=g
        m.tab=tab
        if tab then m.key=m.key..":"..tostring(pageNumber(tab) or number(tab) or 0) end
        return m
    end
    local function armor(o,l,ctrl)
        local row,col,tab
        if ctrl then
            row=get(ctrl,"_Cursor")
            col=get(ctrl,"_PartsIconCursor")
        else
            local mgr=manager("equipchange.GuiEquipChangeFsmManager")
            tab=property(mgr,"EquipChangeArmorWindowTabCursor")
            local grade=({"Low","High","Master"})[(pageNumber(tab) or 0)+1] or "Low"
            row=property(mgr,"EquipChangeArmor"..grade.."ListScrollCursor")
            col=property(mgr,"EquipChangeArmor"..grade.."ItemCursor")
        end
        if not col or not row then return end
        local m=scope(9,l,"armor",row,nil,tab)
        local total=number(property(row,"itemMax"))
        local offset=number(property(row,"scrollIndex")) or 0
        if total and total>0 then m.n=math.min(m.n,(total-offset)*m.g.cols) end
        m.col=col
        m.detail=true
        return m
    end
    local function profile(k,o)
        if k=="GuiSaveDataSelectMenu" then
            local a=get(o,"_SlotArray")
            local index=get(o,"_CurrentSlotNo")
            if not a or type(index)~="number" then return end
            local slots,selected={},nil
            for i,v in ipairs(a:get_elements()) do
                if i==index+1 then selected=v end
                local panel=get(v,"_Pnl_Slot")
                if not panel then return end
                slots[i]=panel
            end
            if visible(slots[index+1]) then
                -- Kind 5 delegates footer taps to Lua instead of Android's fixed A/B strip.
                return {k=5,key=k,slots=slots,owner=o,selected=selected}
            end
        elseif k=="GuiUpdateInfoWindow" or k=="GuiPointShopPointGetMenu" then
            local pager=get(o,"_NumDisplayCtrl") or property(o,"MaterialSelectPageNum_LR_Display")
            if visible(get(pager,"_NumDisplayPanel")) then
                return {k=6,key=k,pager=pager,pageKeys=k=="GuiPointShopPointGetMenu" and "lr" or "LR"}
            end
        elseif k=="GuiStartMenu" then
            local sub=menus(o,"_ScrLSubWindowList <PlayerSelectListCtrl>k__BackingField._ScrLPlayerSelectList")
            if sub then return sub end
            local mgr=manager("startmenu.GuiStartMenuFsmManager")
            local l=get(o,"_MenuList")
            local depth=get(mgr,"HierarchyIndex") or 0
            if depth>0 and get(o,"_HierarchyScrlList") then return end
            local cur=call(mgr,"getStartMenuCurrentCursor")
            if visible(l) and (cur or visible(get(o,"_IconMenuList"))) then
                if depth>0 and visible(get(o,"_PanelSubWindowTop")) then return end
                local tab=property(cur,"tabCursor")
                local m=scope(6,l,"start",cur,depth,tab)
                m.pageKeys="lr"
                m.tabs={x=109,y=288,w=60,h=66,n=5,keys="lr",index=pageNumber(tab),left=44,right=399}
                return m
            end
        elseif k=="GuiSmithyCategoryWindow" then
            local ctrl=property(o,"CategoryMaterialCursor")
            local l=get(o,"_ScrLCategoryMaterial") or get(ctrl,"_scrL_List")
            if visible(l) then
                local m=scope(6,l,"material",get(ctrl,"_Cursor"))
                m.button=ctrl;m.owner=o
                m.pager=get(o,"_PageNumDisplay") or get(ctrl,"_PageNumber")
                m.quantity=get(ctrl,"_IsMaterialNumSelect")==true
                m.key=m.key..tostring(m.quantity)
                return m
            end
        elseif k=="GuiMixMenu" then
            local mgr=manager("mix.GuiMixMenuFsmManager")
            local sub=menus(o,"guiSubWindowList_scrL guiListSubWindowList_scrL SubSelectWindow._ScrLSubSelectList ListSubSelectWindow._ScrLSubSelectList")
            if sub then return sub end
            local l=get(o,"guiMixMenuList_ItemList_scrL")
            if not visible(l) then l=get(property(o,"itemMixListWindow"),"_ScrollListMixItemList") end
            if visible(l) then
                local tab=control(mgr,"MixItemFilterTabCursor")
                local m=scope(6,l,"mix",control(mgr,"MixItemListCursor"),nil,tab)
                m.tabs={x=185,y=302,w=83,h=82,n=4,keys="lr",index=pageNumber(tab),left=108,right=507}
                m.footer={x=312,y=866,w=105}
                return m
            end
        elseif k=="GuiChatMenu" then
            local ui=get(o,"_MainWindowCtrl")
            local sub=menus(ui,"_MenuListSpeechTarget._scrL_List _MenuListActionSelect._scrL_List")
            if sub then return sub end
            if property(ui,"IsFreeTextEdit")==true or property(ui,"IsChatLogOpen")==true then return end
            local ctrl=get(ui,"_ScrollGridFixedPhraseCtrl")
            local l=get(ctrl,"_scrL_Grid")
            local tab=number(property(ui,"TabIndex"))
            if visible(l) then
                local m=scope(8,l,"phrase",get(ctrl,"_Cursor"),tab)
                m.tabs={x=697,y=186,w=277,h=53,n=3,keys="zt",index=tab,left=500,right=1410}
                m.pageKeys="lr"
                m.footer={x=960,y=927,w=125}
                return m
            end
        elseif k=="GuiItemBoxEquipChangeWindow" then
            local sub=menus(o,"_WeaponTypeSelectSubMenu._TopMenuGridList")
            if sub then sub.k=4;return sub end
            sub=menus(o,"_SameEquipListGrid")
            if sub then
                sub.pager=get(o,"_SameEquipListPageNumDisp")
                sub.k=visible(get(sub.pager,"_NumDisplayPanel")) and 8 or 9
                sub.pageKeys="lr"
            end
            if sub then return sub end
            local l=get(o,"_EquipChangeArmorList")
            if visible(l) and not visible(get(o,"_EquipChangeArmorTabTopPanel")) then
                return armor(o,l)
            end
        end
    end

    local function smithy(s)
        local w=get(s,"_WeaponSubMenu")
        local grid=get(w,"_TopMenuGridList")
        local mgr=manager("smithy.GuiSmithyFsmManager")
        local state=number(call(mgr,"get_SmithyState"))
        if visible(grid) or (state==1 and visible(get(w,"_TopMenuPanel"))) then
            return screen(4,"weapons",grid,property(mgr,"TopSubWeaponMenuCursor"),state)
        end
        local sub=menus(s,"_scr_SubArmorCreateSubMenuList _scrG_SameEquipList")
        if sub then return sub end
        if visible(get(s,"_pnl_EquipTree")) then
            local m=screen(7,"tree",nil,nil,state)
            m.tree=s
            return m
        end
        local l=get(s,"_scrL_ArmorList")
        local ctrl=property(s,"PlayerArmorSeriesListCtrl")
        if ctrl and visible(l) then
            local pick=armor(s,l,ctrl)
            if pick then return pick end
        end
        local menu=get(s,"_FacilityCommonMenu")
        local entry=menus(s,"_scrL_WeaponList _scrL_ArmorList _scrL_EquipTypeList")
        if entry then return entry end
        local submenu=list(menu,"_TopSubMenuList",6)
        if submenu then submenu.standardAB=true;return submenu end
        local top=get(menu,"_TopMenuList")
        if visible(top) then return screen(3,"smith",top,nil,state) end
    end

    local pagers={
        ["GuiAntique/_scrL_AntiqueList"]="_TopPageNum",
        ["GuiAntique/_scrL_PhotoList"]="_SubPageNum",
        ["GuiBowgunCustom/_ScrGWeaponList"]="_WeaponListDisp",
        ["GuiCustomBuildup/_CustomResult._LeftArmorPanel._ArmorParam_Element_List"]="_NumDiplay",
        ["GuiCustomBuildup/_CustomResult._LeftArmorPanel._ArmorParam_Slot_List"]="_NumDiplay",
        ["GuiCustomBuildup/_CustomResult._LeftArmorPanel._ArmorParam_pnl_skillEquip_ScrL"]="_NumDiplay",
        ["GuiCustomBuildup/_CustomResult._LeftArmorPanel._ArmorParam_pnl_skillEquip_ScrL_Line"]="_NumDiplay",
        ["GuiCustomBuildup/_CustomResult._RightArmorPanel._ArmorParam_Element_List"]="_NumDiplay",
        ["GuiCustomBuildup/_CustomResult._RightArmorPanel._ArmorParam_Slot_List"]="_NumDiplay",
        ["GuiCustomBuildup/_CustomResult._RightArmorPanel._ArmorParam_pnl_skillEquip_ScrL"]="_NumDiplay",
        ["GuiCustomBuildup/_CustomResult._RightArmorPanel._ArmorParam_pnl_skillEquip_ScrL_Line"]="_NumDiplay",
        ["GuiCustomShortcutWindow/<_MixWindow>k__BackingField._ScrollListMixItemList"]="MenuListNumDisplay",
        ["GuiCustomShortcutWindow/_AssignedSetIconScrollList"]="_AssignedSetPageNum",
        ["GuiCustomShortcutWindow/_TopSelectPaletteScrollList"]="<_PaletteSetNum>k__BackingField",
        ["GuiDecoChange/_DecoListWindow._ScrLDecoListWindowList"]="_NumDisplayDecoListWindow",
        ["GuiDecoChange/_ScrGCategorySkillList"]="<_NumDisplayCategorySkillList>k__BackingField",
        ["GuiDecoChange/_ScrGDecoMiniWindowGrid"]="_NumDisplayDecoMiniWindow",
        ["GuiDecoChange/_ScrLCategoryList"]="_NumDisplayCategoryList",
        ["GuiDecoMake/_DecoListWindow._ScrLDecoListWindowList"]="_NumDisplayDecoListWindow",
        ["GuiDecoMake/_ScrGCategorySkillList"]="_NumDisplayCategorySkillList",
        ["GuiDecoMake/_ScrLCategoryList"]="_NumDisplayCategoryList",
        ["GuiGuildCard/_GuildCardViewCtrl._pageArenaRecord._scr_ArenaList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageArenaRecord._scr_ArenaRecordList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageHuntingRecord.HuntingRecordList"]="_pnl_NumberPageNumDisp",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo.AttackStatusList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo.DefenceStatusList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo.MemorySkillList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo.OtomoEquipList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo.OtomoSkillList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo.SupportActionList"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo._scrLLine"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo._scrLLineSupport"]="_pageNum",
        ["GuiGuildCard/_GuildCardViewCtrl._pageOtomoInfo._scrLSupport"]="_pageNum",
        ["GuiHunterMySet/_ScrLMyset"]="_MysetPageNumber",
        ["GuiHyakuryuItemShop/_BuyWindow._ScrLItemList"]="_NumDisplay",
        ["GuiHyakuryuProcess/_ScrGWeaponList"]="_WeaponListDisp",
        ["GuiHyakuryuProcess/_ScrLSkillList"]="_SkillListDisp",
        ["GuiItemBoxEquipChangeWindow/@equipchange.GuiEquipChangeFsmManager/_GuiEquipConfirmSell._EquipChangeWeaponListGrid"]="_EquipChangeWeaponWindowNumDisp",
        ["GuiItemBoxEquipChangeWindow/@equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._OverIconGridList"]="_OverWearBoxNumDisp",
        ["GuiItemBoxEquipChangeWindow/@equipchange.GuiEquipChangeFsmManager/_GuiOverWearChange._OverWearScrList"]="_OverWearBoxNumDisp",
        ["GuiItemBoxEquipChangeWindow/_SameEquipListGrid"]="_SameEquipListPageNumDisp",
        ["GuiItemBoxWindow/_ItemBoxItemListGrid"]="_ItemBoxPageNumDisp",
        ["GuiItemShop/_BuyWindow._ScrLItemList"]="_NumDisplay",
        ["GuiItemShopMakaAlchemyMenu/_scrG_TalismanList"]="<MakaAlchemyTalismaLRPageNumDisplay>k__BackingField",
        ["GuiItemShopMakaAlchemyMenu/_scrL_AlchemyList"]="<MakaAlchemyTopMenuNumDisplay>k__BackingField",
        ["GuiItemShopMakaAlchemyMenu/_scrL_CategoryMaterialList"]="<MakaAlchemyMaterialLRPageNumDisplay>k__BackingField",
        ["GuiKitchen/_ScrLMysetList"]="_MysetNumDisplay",
        ["GuiKitchen_BBQ/_scrL_BonusItem"]="_numDisplay",
        ["GuiKitchen_BBQ/_scrL_Item"]="_numDisplay",
        ["GuiMarkMenu/scrL_Hit_Right"]="MenuListNumDisplay",
        ["GuiMarkMenu/scrL_IconMenu"]="MenuListNumDisplay",
        ["GuiMarkMenu/scrL_MarkMenu_List"]="MenuListNumDisplay",
        ["GuiMixMenu/<itemMixListWindow>k__BackingField._ScrollListMixItemList"]="MenuListNumDisplay",
        ["GuiMixMenu/guiMixMenuList_ItemList_scrL"]="MenuListNumDisplay",
        ["GuiMysteryLabo/_GUIMysteryLaboTradePointItem._ScrL_ShopItem"]="_NumDiplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLAirouArmsList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLArmorDataList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLAttackList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLBehaviorList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLDefenseList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLDogArmsBookDogToolList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLDogArmsOrderList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLDogArmsToolList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLMemorySlotList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLOtomoSkillList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLOverwearList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLSecretSupportAction"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLSupportActionList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLWeaponLongAttackList"]="_NumDisplay",
        ["GuiOtomoDetail/<OtomoDetailWindowController>k__BackingField[]._ScrLWeaponShortAttackList"]="_NumDisplay",
        ["GuiOtomoEquipChange/_ScrGDogToolIconList"]="_NumDisplayDogToolBoxPage",
        ["GuiOtomoEquipChange/_ScrGEquipWeaponEquipIconList"]="_NumDisplayEquipWeapon",
        ["GuiOtomoEquipChange/_ScrLOtomoListEquip"]="_NumDisplayOtomoListEquip",
        ["GuiOtomoOverWearChange/_OtomoOverWearBoxList"]="_OverWearBoxNumDisp",
        ["GuiOtomoOverWearChange/_OtomoOverWearScrList"]="_OverWearBoxNumDisp",
        ["GuiOtomoOverWearChange/_ScrOtomoEquipList"]="_OverWearBoxNumDisp",
        ["GuiOtomoOverWearChange/_ScreOverWearSelectList"]="_OverWearBoxNumDisp",
        ["GuiOtomoRecon/_MapListScroll"]="_PageDisp",
        ["GuiOtomoRecon/_ReconSpotListScroll"]="_PageDisp",
        ["GuiOtomoRecon/_ReconStatusScroll"]="_PageDisp",
        ["GuiOtomoSmithy/<ViewExchangeScrap>k__BackingField._MaterialListView._ItemList"]="_Number",
        ["GuiOtomoSmithy/<ViewExchangeScrap>k__BackingField._PlayerItemListView._ItemList"]="_Number",
        ["GuiOtomoSmithy/<ViewExchangeScrap>k__BackingField._ScrapListView._ItemList"]="_Number",
        ["GuiOtomoSmithy/_ScrLOtomoSmithyEquipMakeSeriesEquipList"]="_OtomoSmithyOtomoListNumDisplay",
        ["GuiOtomoSmithy/_ScrLOtomoSmithyEquipMakeSeriesList"]="_OtomoSmithyOtomoListNumDisplay",
        ["GuiOtomoSmithy/_ScrLOtomoSmithyEquipMakeSingleRecipeList"]="_OtomoSmithyOtomoListNumDisplay",
        ["GuiOtomoSmithy/_ScrLOtomoSmithyOtomoList"]="_OtomoSmithyOtomoListNumDisplay",
        ["GuiOtomoSpyUnitMainControll/_ScrOtomoUnitList"]="_NumDisplay",
        ["GuiOtomoSpyUnitMainControll/_ScrReceiveSpyUnit"]="_NumDisplay",
        ["GuiOtomoSpyUnitMainControll/_ScrRewardList"]="_NumDisplay",
        ["GuiOtomoSpyUnitMainControll/_ScrRootInfo"]="_NumDisplay",
        ["GuiOtomoSpyUnitMainControll/_ScrRootList"]="_NumDisplay",
        ["GuiOtomoSpyUnitMainControll/_ScrSelectStage"]="_NumDisplay",
        ["GuiOtomoSpyUnitMainControll/_ScrSelectedRouteList"]="_NumDisplay",
        ["GuiPointShop/_BuyWindow._ScrLItemList"]="_NumDisplay",
        ["GuiQuestMapDetailIconSelectList/MapIconSelectMenuList"]="MapIconSelectMenuPageNum",
        ["GuiRoomService/_scrL_BGMList"]="_BGMListPageNum",
        ["GuiRoomService/_scrL_ChangeBGMList"]="_BGMListPageNum",
        ["GuiSTMSideQuestOrderMenu/_scrL_QuestList"]="numDisp",
        ["GuiServantInfoWindow/_ServantDetailWeaponListScroll"]="_PageDisp",
        ["GuiServantInfoWindow/_ServantListScroll"]="_PageDisp",
        ["GuiServantInfoWindow/_ServantWeaponWindowListScroll"]="_PageDisp",
        ["GuiServantSelect/_ServantDetailWeaponListScroll"]="_PageDisp",
        ["GuiServantSelect/_ServantListScroll"]="_PageDisp",
        ["GuiServantSelect/_ServantWeaponWindowListScroll"]="_PageDisp",
        ["GuiSmithyCategoryWindow/_ScrLCategoryMaterial"]="_PageNumDisplay",
        ["GuiTradeCenter/_scrL_TradeList"]="_OtomoListPageNumber",
        ["GuiTradeCenter/_tradePointItemWindow._scrL_ShopItem"]="numDiplay",
        ["GuiTradeCenter/increaseItemSelectWindow._scrL_ItemList"]="_ItemListPageNumber",
        ["GuiViewOtomoLearnSkill/_ConditionRowScrl"]="_ConditionNumDisplay",
        ["GuiViewOtomoLearnSkill/_ForgetRowScrl"]="_SkillNumDisplay",
        ["GuiViewOtomoLearnSkill/_LearnRowScrl"]="_SkillNumDisplay",
        ["q/_scrL_QuestList"]="_QuestMenuPageDisp",
        ["q/_scrL_SubWindow_List"]="_SubWindowNumber",
    }
    local arrows={
        ["GuiActionSliderEditWindow"]={{"","_Tab_L","_Tab_R"}},
        ["GuiAlbumMenu"]={{"tabLRCursor","_LCursor","_RCursor"}},
        ["GuiCharamakeAirou"]={{"","_BgChangeL","_BgChangeR"}},
        ["GuiCharamakeDog"]={{"","_BgChangeL","_BgChangeR"}},
        ["GuiCharamakePlayer"]={{"","_BgChangeL","_BgChangeR"}},
        ["GuiChatLog"]={{"_TabLRArrow","_LCursor","_RCursor"}},
        ["GuiCustomBuildup"]={{"","_CostTabCursor_L","_CostTabCursor_R"}},
        ["GuiCustomShortcutWindow"]={{"","_LCursor","_RCursor"},{"","_Edit_LCursor","_Edit_RCursor"}},
        ["GuiDecoConfirmSell"]={{"LRCursor2","_LCursor","_RCursor"}},
        ["GuiHunterMySet"]={{"","_MysetContentsCursor_L","_MysetContentsCursor_R"}},
        ["GuiHyakuryuAdaptor"]={{"","_LCursor","_RCursor"}},
        ["GuiItemBoxEquipChangeWindow"]={{"","_EquipChangeArmorTabLeftCursor","_EquipChangeArmorTabRightCursor"},{"","_EquipChangeArmorTabLeftCursorMR","_EquipChangeArmorTabRightCursorMR"},{"","_EquipChangeArmorTabLeftCursorOrg","_EquipChangeArmorTabRightCursorOrg"}},
        ["GuiItemShop"]={{"","_BuyMenuIcon_L","_BuyMenuIcon_R"}},
        ["GuiKitchen"]={{"","_DangoMenuLeftCursor","_DangoMenuRightCursor"}},
        ["GuiKitchen_BBQ"]={{"_LRCursor","_LCursor","_RCursor"}},
        ["GuiLobbyHudMapWindow"]={{"","_LCursor","_RCursor"}},
        ["GuiMarkMenu"]={{"","_LCursor","_RCursor"}},
        ["GuiMonsterList"]={{"PageCursor","_LCursor","_RCursor"}},
        ["GuiOtomoHire"]={{"","_OtomoHireTabCursorLeft","_OtomoHireTabCursorRight"}},
        ["GuiOtomoOverWearChange"]={{"OverWearListLRCursor2","_LCursor","_RCursor"}},
        ["GuiOtomoSmithy"]={{"","_OtomoSmithyOtomoListTabLeftCursor","_OtomoSmithyOtomoListTabRightCursor"}},
        ["GuiOtomoSpyUnitMainControll"]={{"LRCursor2","_LCursor","_RCursor"}},
        ["GuiPointShop"]={{"","_BuyMenuIcon_L","_BuyMenuIcon_R"}},
        ["GuiQuestCounterOrder"]={{"","_LCursor","_RCursor"}},
        ["GuiQuestMapDetailIconSelectList"]={{"MapIconSelectMenuTabLR","_LCursor","_RCursor"}},
        ["GuiSTMSideQuestOrderMenu"]={{"tabLR","_LCursor","_RCursor"}},
        ["GuiSkillDetail"]={{"_LRBoxCursor","_LCursor","_RCursor"}},
        ["GuiStartMenu"]={{"","_Tab_L","_Tab_R"}},
        ["GuiWishList"]={{"_TabLRCursor","_LCursor","_RCursor"},{"_TabLRCursorMarked","_LCursor","_RCursor"}},
        ["s"]={{"","_TabCursor_L","_TabCursor_R"}},
    }
    local function visit(o,path,fn)
        local first,rest=path:match("^([^%.]+)%.(.+)$")
        first=first or path
        local field=first:gsub("%[%]$","")
        local v=get(o,field)
        if not v then return end
        if first==field then
            if rest then return visit(v,rest,fn) end
            return fn(v,o)
        end
        local ok,a=pcall(function() return v:get_elements() end)
        if ok and type(a)=="table" then
            for i=#a,1,-1 do
                if rest then visit(a[i],rest,fn) else fn(a[i],o) end
            end
        end
    end
    local function candidates(a,o)
        local choices,seen={},{}
        local function add(l,parent)
            if not visible(l) then return end
            local id=addr(l) or l
            if seen[id] then return end
            seen[id]=true
            local cur=get(parent,"_Cursor")
            local count=tonumber(call(l,"get_ItemCount"))
            if count and count<=0 then return end
            if not cur and not call(l,"get_SelectedItem") and not tonumber(call(l,"get_CursorIndex"))
                and not tonumber(call(l,"get_SelectedIndex")) and not (a.grid and tonumber(call(l,"get_CursorRow"))) then return end
            local page=property(cur,"pageCursor")
            local field=pagers[a[1].."/"..a.path] or "_PageNumber"
            local pager=get(parent,field)
            local shown=visible(get(pager,"_NumDisplayPanel"))
            local grid=a.grid
            local k=grid and ((shown or page and (number(property(page,"pageMax")) or 2)>1) and 8 or 9) or 6
            local m={l=l,k=k,grid=grid,cur=cur,key=a[1].."/"..a.path.."/"..tostring(addr(l) or 0).."/"..tostring(pageNumber(page) or 0)}
            if a[1]=="GuiStartMenu" and a.path=="_IconMenuList" then m.pageKeys="lr" end
            if k==8 or field:find("LRPage") then m.pageKeys="lr" end
            if a[1]=="GuiChatMenu" and grid then
                m.name="chat"
                m.pageKeys="lr";m.k=8
                m.footer={x=960,y=927,w=125}
                m.tabs={x=697,y=186,w=277,h=53,n=3,keys="zt",index=number(property(get(o,"_MainWindowCtrl"),"TabIndex")),left=500,right=1410}
            end
            m.standardAB=a.path:match("_TopMenuList$") or a.path:match("_TopSubMenuList$")
            m.modal=a.path:find("SubSelect") or a.path:find("TopSubMenu") or a.path:find("SubWindow")
            m.pager=pager
            choices[#choices+1]=m
        end
        for path in a[3]:gmatch("%S+") do
            a.grid=path:sub(1,1)=="+"
            if a.grid then path=path:sub(2) end
            a.path=path
            local mgr,field=path:match("^@([^/]+)/(.+)$")
            if mgr then
                local owner=manager(mgr)
                if owner then visit(owner,field,add) end
            else visit(o,path,add) end
            if #choices>0 and choices[1].modal then break end
        end
        if choices[1] then
            choices[1].choices=choices
            return choices[1]
        end
    end
    local function resolve(a,o)
        local k=a[1]
        if k=="GuiChatMenu" then
            local ui=get(o,"_MainWindowCtrl")
            if property(ui,"IsFreeTextEdit")==true or property(ui,"IsChatLogOpen")==true then return nil,true end
        end
        if visible(get(o,"_ItemNumSelectWindowPanel")) or visible(get(o,"guiMultiMixWindow_pnl")) then return nil,true end
        if k=="s" then
            local sub=menus(o,"_SubSelectWindow._ScrLSubSelectList _scr_SubArmorCreateSubMenuList _scrG_SameEquipList")
            if sub then return sub end
            local entry=smithy(o)
            if entry then return entry end
        elseif k=="q" then
            local entry=counter(o)
            if entry then return entry end
        else
            local entry=profile(k,o)
            if entry then return entry end
        end
        return candidates(a,o)
    end

    -- Adapters describe controls. Dispatch owns input, acknowledgements and timeouts.
    local dialogs=(function()
        local function cursor(gm)
            local i=number(call(gm,"getYNInfoSelectState"))
            if i~=nil then return i end
            local c=get(gm,"YNCursor")
            return number(call(c,"getCursorIndex")) or number(call(c,"get_index"))
        end
        local binary={panel="_YNInfoWindowPanel",fields={"_YNInfoYesText","_YNInfoNoText"},
                      focus=cursor,centers={877,1049},y=638,ry=35}
        local close={panel="_InfoWindowPanel",fields={"_InfoCloseText"},
                     centers={960},y=615,ry=34,
                     focus=function(_,w)
                         -- No action on loading, connecting or cancel-connection notices.
                         local kind=number(property(w,"WindowType"))
                         if kind==nil or kind==0 or kind==1 then return 0 end
                     end}
        -- Dialog mode only. Hunter notes and the manual use different panels.
        local function tutorial(w,m)
            if number(property(w,"Type"))~=1 then return end
            local panel=get(w,"_PanelWindowCtrl")
            local window=get(panel,"_Pnl_Window")
            local state=number(get(w,"_DialogState"))
            local page=number(property(w,"CurrentPageNo")) or number(get(w,"_PageNo"))
            m.key=m.key..":"..tostring(property(w,"OpenDataIndex"))..":"..tostring(page)..":"..tostring(state)
            if (state and state~=1) or (window and not visible(window)) then return m end
            m.actions={}
            local keys=get(panel,"_Text_Keyassign")
            if not keys or visible(keys) then
                m.actions.B=true
                m.actions.A=true
            end
            local bar=get(panel,"_Pnl_Number")
            if bar and not visible(bar) then return m end
            local display=get(panel,"_NumberDisplay")
            local function displayed(field)
                local text=get(display,field)
                local value=call(text,"get_Message") or call(text,"get_Text")
                if type(value)=="string" then return tonumber(value:match("^%s*(%d+)%s*$")) end
            end
            local current=displayed("_SelectNumText")
            local total=displayed("_NumMaxText") or number(get(w,"_PageCount")) or number(property(w,"PageMax"))
            if total and total<=1 then return m end
            -- Display text is one-based. Leave ambiguous internal indices to the game.
            m.actions.L=(current or page or 1)>0 and current~=1
            m.actions.R=not total or (current or page or 0)<total
            return m
        end
        local pages={resolve=tutorial,buttons={
            {"L",895,758,42,34},{"R",1022,758,42,34},
            {"A",1410,758,59,34},{"B",1525,758,54,34}
        }}
        local registry={
            {name="GuiCommonInfoWindow",layout=close},
            {name="GuiMakaTicketUsageYNWindow",layout=binary},
            {name="GuiCommonYNInfoWindow",layout=binary,probe="isOpenYNInfo"},
            {name="GuiCommonTutorialWindow",layout=pages,probe="get_IsOpened",onWindow=true}
        }
        for _,spec in ipairs(registry) do
            spec.ref="ref"..spec.name
            spec.generation=0
            -- A registered list controller already owns the doOpen hook.
            if not names[spec.name] then pcall(function()
                local t=sdk.find_type_definition("snow.gui."..spec.name)
                sdk.hook(t:get_method("doOpen"),function()
                    spec.generation=spec.generation+1
                end,function(r) return r end)
            end) end
        end
        local function resolve(gm)
            for _,spec in ipairs(registry) do
                local w=property(gm,spec.ref) or (names[spec.name] and obj(spec.name))
                if (w and call(w,"isOpen")==true) or (spec.probe and call(spec.onWindow and w or gm,spec.probe)==true) then
                    local layout=spec.layout
                    local m={k=11,dialog=layout,buttons={},
                        key=spec.name..":"..(opened[spec.name] or spec.generation)..":"..tostring(addr(w))}
                    if layout.resolve then return layout.resolve(w,m) end
                    local panel=get(w,layout.panel)
                    if panel and not visible(panel) then return m end
                    for i,field in ipairs(layout.fields) do
                        local item=get(w,field)
                        if item and not visible(item) then return m end
                        if not item and #layout.fields==1 then return m end
                        m.buttons[i]=item
                    end
                    local focus=layout.focus(gm,w)
                    if focus and focus>=0 and focus<#layout.fields then m.focus=focus end
                    return m
                end
            end
        end
        local function center(o)
            local p=call(o,"get_GlobalPosition")
            if not p then return end
            local sz=call(o,"get_Size")
            local cp=tonumber(call(o,"get_ControlPoint")) or 5
            local scale=call(o,"get_GlobalScale")
            return p.x+(1-cp%4)*(sz and sz.w or 0)*(scale and scale.x or 1)/2,
                   p.y+(1-math.floor(cp/4))*(sz and sz.h or 0)*(scale and scale.y or 1)/2
        end
        local function enabled(m,id)
            local o=m.buttons[id+1]
            return m.focus~=nil and (not o or (call(o,"get_Enabled")~=false
                and call(o,"get_CanSelect")~=false and call(o,"get_CanDecide")~=false))
        end
        local function hit(m,x,y)
            if m.focus==nil then return end
            local layout=m.dialog
            local points,rx={},90
            for i=1,#layout.fields do
                local ok,a,b=pcall(center,m.buttons[i])
                if not ok or not a or not b or a<100 or a>1820 or b<40 or b>1040 then break end
                if i>1 then
                    local gap=a-points[i-1].x
                    if gap<100 or gap>500 or math.abs(b-points[i-1].y)>40 then break end
                    rx=math.min(rx,gap/2-5)
                end
                points[i]={x=a,y=b}
            end
            local live=#points==#layout.fields
            if not live and #layout.fields>1 then rx=81 end
            for i,cx in ipairs(layout.centers) do
                local px=live and points[i].x or cx
                local py=live and points[i].y or layout.y
                if math.abs(x-px)<=rx and math.abs(y-py)<=layout.ry and enabled(m,i-1) then return i-1 end
            end
        end
        local function path(m,id)
            if not enabled(m,id) then return end
            if id==m.focus then return "",id end
            return id<m.focus and "L" or "R",m.focus
        end
        return {resolve=resolve,hit=hit,path=path,enabled=enabled}
    end)()

    local inventory=(function()
        local equipment={
            {"z",1570,194,52,31},{"t",1828,194,52,31},
            {"A",1530,1001,49,22},{"B",1633,1001,49,22},{"X",1785,1001,100,22},
            {"i",1630,1047,100,22},{"<",1768,1047,36,22},{">",1844,1047,39,22},
            {"<",145,534,110,340},{">",365,534,109,340}
        }
        local transfer={
            {"z",804,130,95,43},{"t",997,130,95,43},
            {"j",1356,233,118,26},
            {"A",1530,1001,49,22},{"B",1633,1001,49,22},{"i",1785,1001,100,22},
            {"X",1580,1047,80,22},{"Y",1729,1047,65,22},{"m",1839,1047,44,22}
        }
        layouts.equipped={x=698,y=228,w=380,h=84,cols=1,rows=8}
        layouts.pouch={x=96,y=277,w=62,h=62,cols=8,rows=5}
        layouts.storage={x=1268,y=291,w=62,h=62,cols=10,rows=10}
        local function active(gm)
            local e=obj("GuiItemBoxEquipChangeWindow") or property(gm,"refGuiItemBoxEquipChangeWindow")
            if e and call(e,"isOpen")==true and call(e,"get_pauseSelfUpdate")~=true then
                local l=get(e,"_MyEquipScrList")
                if not visible(l) then l=get(get(e,"_PlayerEquipList"),"_scrollList") end
                if visible(l) and not visible(get(e,"_EquipChangeWindowPanel"))
                   and not visible(get(e,"_SameEquipListGrid")) and not visible(get(e,"_EquipChangeArmorList"))
                   and not visible(get(get(e,"_WeaponTypeSelectSubMenu"),"_TopMenuGridList"))
                   and (visible(get(e,"_MyEquipListPanel")) or get(e,"_PlayerEquipListIndex")~=nil) then
                    local m=screen(12,"equipped",l)
                    m.nativeButtons=equipment
                    m.index=number(get(e,"_PlayerEquipListIndex"))
                    return m
                end
            end
            local o=obj("GuiItemBoxMenu")
            local left=obj("GuiItemPouchWindow") or property(gm,"refGuiItemPouchWindow")
            local right=obj("GuiItemBoxWindow") or property(gm,"refGuiItemBoxWindow")
            if not o and not (left and right) then return end
            local a,b=get(left,"_NormalItemListGrid"),get(right,"_ItemBoxItemListGrid")
            if not visible(a) or not visible(b) then return end
            local mgr=manager("itembox.GuiItemBoxFsmManager")
            local state=number(property(mgr,"ItemBoxState"))
            if state~=4 and not (not state and visible(get(o,"_PanelItemChange"))) then return end
            for _,owner in pairs({o,left,right}) do
                if visible(get(get(owner,"_SubSelectWindow"),"_ScrLSubSelectList"))
                    or visible(get(get(owner,"_ItemNumSelectWindow"),"_ItemNumSelectWindowPanel")) then return end
            end
            local side=number(property(mgr,"ActiveInventoryType"))
            if side==nil then side=visible(get(left,"_ItemPouchGrayOutPanel")) and 1 or 0 end
            local bag=screen(12,"pouch",a,property(mgr,"ItemMenuPouchCursor"))
            local box=screen(12,"storage",b,property(mgr,"ItemMenuBoxCursor"))
            local m=side==1 and box or bag
            local filter=pageNumber(property(mgr,"ItemMenuBoxFilterTabCursor"))
            m.key=bag.key..box.key..":"..tostring(number(property(mgr,"ItemChangeMenuState")) or 0)..":"..tostring(filter)
            m.name="itemTransfer"
            m.tabs={x=1502,y=234,h=51,w=45,n=4,cycle="j",index=filter}
            m.panes={bag,box}
            m.nativeButtons=transfer
            return m
        end
        -- Shared facility lists measure the visible native entries, including submenu offsets.
        local function facility(m,o)
            if not m or not m.l then return m end
            local f=get(o,"_FacilityMenu") or get(o,"_FacilityMenuCtrl")
            local function match(l)
                return l and (m.l==l or addr(l) and addr(m.l)==addr(l))
            end
            if match(get(f,"_TopMenuList")) or match(get(f,"_TopSubMenuList")) or match(get(o,"_ScrLTopMenuList")) then
                m.k=12
                m.choices=nil
            end
            return m
        end
        return {active=active,facility=facility}
    end)()

    -- Read the live key legend on tap only. Unknown text never triggers confirmation.
    local hints=(function()
        local keys={A="A",B="B",X="X",Y="Y",L="l",R="r",ZL="z",ZR="t",
            L3="i",R3="j",LS="i",RS="j",PLUS="p",MINUS="m",["+"]="p",["-"]="m",
            ["Ⓐ"]="A",["Ⓑ"]="B",["Ⓧ"]="X",["Ⓨ"]="Y",["−"]="m"}
        local labels={["确定"]="A",["确认"]="A",["选择"]="A",["决定"]="A",
            ["返回"]="B",["取消"]="B",["关闭"]="B",["子菜单"]="Y",
            ["整理"]="m",["全部补充"]="X",["切换武器显示"]="X"}
        local function decode(raw)
            local token=raw:match("^%s*<([^>]+)>")
            if token then
                local id=token:upper():match("([A-Z]+%d*)[%s\"']*$")
                if keys[id] then return keys[id] end
            end
            local text=raw:gsub("<.->",""):gsub("^%s+",""):gsub("%s+$","")
            local id=text:match("^%[([A-Z]+%d*)%]") or text:match("^([A-Z]+%d*)[^A-Za-z0-9]") or text
            if keys[id] then return keys[id] end
            for symbol,k in pairs(keys) do
                if #symbol>2 and text:sub(1,#symbol)==symbol then return k end
            end
            return labels[text] or labels[text:gsub("^[\238\239][\128-\191][\128-\191]%s*","")]
        end
        -- Some layouts draw several prompts with one Text control. Split at
        -- button markers and apportion its measured width by visible glyphs.
        local function lineKey(raw,offset,width)
            local parts={}
            local marked=raw:gsub("<([^>]+)>",function(tag)
                if tag:upper():find("ICON") or tag:upper():find("BUTTON") then return "|<"..tag..">" end
                return ""
            end):gsub("([\238\239][\128-\191][\128-\191])","|%1")
            marked=(" "..marked):gsub("(%s+)(%[?[ABXY]%]?%s+)","%1|%2")
            local total=0
            for part in marked:gmatch("[^|]+") do
                if part:find("%S") then
                    local clean=part:gsub("<.->","●"):gsub("%s+$","")
                    local count=0
                    for _ in clean:gmatch("[^\128-\191]") do count=count+1 end
                    total=total+count+1
                    parts[#parts+1]={right=total,key=decode(part)}
                end
            end
            if #parts<=1 then
                if width<540 then return decode(raw) end
                return
            end
            for _,part in ipairs(parts) do
                if offset*total<=part.right*width then return part.key end
            end
        end
        local function listControl(gm)
            local w=property(gm,"refGuiCommonKeyAssign")
            local l=get(w,"_KeyAssignList")
            if visible(l) and call(w,"isOpen")~=false then return l end
        end
        local function lookup(x,y)
            if y<900 then return end
            local root=listControl(sdk.get_managed_singleton("snow.gui.GuiManager"))
            if not root then return end
            local best,score,found=nil,math.huge,false
            local budget=96
            local function visit(o,depth)
                if not o or depth>7 or budget<=0 then return end
                budget=budget-1
                if call(o,"get_ActualVisible")==false or call(o,"get_Visible")==false then return end
                local raw=call(o,"get_Message")
                if type(raw)=="string" and raw~="" then
                    local pos=call(o,"get_GlobalPosition")
                    local size=call(o,"get_DisplaySize") or call(o,"get_Size")
                    if pos and size then
                        local cp=tonumber(call(o,"get_ControlPoint")) or 5
                        local scale=call(o,"get_GlobalScale")
                        local w,h=size.w*(scale and scale.x or 1),size.h*(scale and scale.y or 1)
                        local cx=pos.x+(1-cp%4)*w/2
                        local cy=pos.y+(1-math.floor(cp/4))*h/2
                        if cy>=900 and cy<=1080 and w>0 and h>0 and h<=75 then
                            local dx,dy=x-cx,y-cy
                            -- An unrelated row must not disable the bottom-right fallback.
                            if (math.abs(dy)<=24 or cy>=1024) and cx+w/2>=1680 and cx-w/2<=1910 then found=true end
                            local distance=dx*dx+4*dy*dy
                            if dx>=-w/2-34 and dx<=w/2+8 and math.abs(dy)<=24 and distance<score then
                                best=call(o,"get_Enabled")~=false and lineKey(raw,dx+w/2,w) or nil
                                score=distance
                            end
                        end
                    end
                end
                local child=call(o,"get_Child")
                while child and budget>0 and depth<7 do
                    visit(child,depth+1)
                    child=call(child,"get_Next")
                end
            end
            visit(root,0)
            return best,found
        end
        return {lookup=lookup,list=listControl}
    end)()

    local function current()
        if not startup88 and obj("GuiTitleMenu") then startupState(true) end
        local gm=sdk.get_managed_singleton("snow.gui.GuiManager")
        local overlay=dialogs.resolve(gm)
        if overlay then return overlay end
        local dialog=obj("GuiCommonDialogWindow") or (gm and call(gm,"get_refGuiCommonDialogWindow"))
        if dialog and call(dialog,"isOpen")==true then return list(dialog,"_DialogList",5) end
        local c=obj("c") or (gm and call(gm,"get_refGuiCommonSelectWindow"))
        if c and call(c,"isOpen")~=false then
            local entry=menus(c,"_scrL_ChoiceList _ScrollListCtrl._scrL_List")
            if entry then entry.k=5;return entry end
            if call(c,"isOpen")==true then return end
        end
        -- The reward sheet and the counter can both remain open behind this list.
        local free=obj("GuiFreeSideList") or property(gm,"refGuiFreeSideList")
        if free and call(free,"isOpen")==true and call(free,"get_pauseSelfUpdate")~=true then
            local l=get(free,"_FreeSideListScroll")
            if visible(l) then
                local cur=get(free,"MenuListCursor")
                return screen(10,"freeSide",l,cur)
            end
        end
        local storage=inventory.active(gm)
        if storage then return storage end
        local open={}
        for _,a in ipairs(extra) do
            local k=a[1]
            if k~="c" and k~="GuiCommonDialogWindow" and (live[k] or discovered[k]) then
                local o=obj(k)
                if o and call(o,"get_pauseSelfUpdate")~=true then
                    open[#open+1]={a=a,o=o,at=opened[k] or 0}
                end
            end
        end
        table.sort(open,function(a,b)
            if a.a[5]~=b.a[5] then return a.a[5]>b.a[5] end
            if a.at~=b.at then return a.at>b.at end
            return a.a[1]<b.a[1]
        end)
        for _,w in ipairs(open) do
            local ok,m,blocked=pcall(resolve,w.a,w.o)
            if ok and m and not m.modal and not m.tabs then
                m.arrows=arrows[w.a[1]]
                m.window=w.o
            end
            if ok and (m or blocked) then return inventory.facility(m,w.o) end
        end
        -- Detail pages may have a native legend but no active list. Never use the
        -- legend alone as evidence of a menu during gameplay.
        if open[1] and hints.list(gm) and call(gm,"isOpenKeyAssign")==true then
            return {k=12,key="legend/"..open[1].a[1].."/"..open[1].at}
        end
    end

    -- Irregular menus use their measured controls.

    local function hit(m,x,y)
        local items=m.slots or {}
        local a=call(m.l,"get_Items")
        if a then
            local ok,t=pcall(function() return a:get_elements() end)
            if ok and type(t)=="table" then items=t end
        end
        if #items==0 then
            local node=call(m.l,"get_Child")
            for i=1,48 do
                if not node then break end
                if call(node,"get_ListIndex")~=nil then items[#items+1]=node end
                node=call(node,"get_Next")
            end
        end
        local best,score,slots,byIndex=nil,nil,{},{}
        for i=1,math.min(48,#items) do
            local item=items[i]
            if visible(item) then
                local idx=tonumber(call(item,"get_ListIndex")) or i-1
                local b={1e8,1e8,-1e8,-1e8}
                pcall(bounds,item,0,b)
                local w,h=b[3]-b[1],b[4]-b[2]
                local dx,dy,rx,ry
                if b.pictures and w>=24 and w<=1400 and h>=14 and h<=(m.slots and 340 or 190) then
                    dx,dy=x-(b[1]+b[3])/2,y-(b[2]+b[4])/2
                    rx,ry=w/2+6,math.max(23,h/2+4)
                end
                local id=addr(item)
                if dx and id then
                    slots[id]={id=id,x=x-dx,y=y-dy,index=idx,skip=call(item,"get_CanSelect")==false}
                    byIndex[idx]=slots[id]
                end
                if dx and math.abs(dx)<=rx and math.abs(dy)<=ry then
                    local d=(dx/rx)^2+(dy/ry)^2
                    if not score or d<score then
                        best={item=item,id=addr(item),index=idx,x=x-dx,y=y-dy,slots=slots,byIndex=byIndex};score=d
                    end
                end
            end
        end
        if best and best.id and call(best.item,"get_Enabled")~=false and call(best.item,"get_CanSelect")~=false then return best end
    end
    local key,epoch,last,armed,output,lock,serial="",0,"",nil,"",0,0
    local function send(ticket,path)
        if #path~=1 then return end
        serial=serial+1
        fs.write("menu81key.txt",table.concat({epoch,ticket,serial,path.."!"}," "))
    end
    local function arrange(t)
        local items,rows={},{}
        for _,v in pairs(t.slots) do items[#items+1]=v end
        table.sort(items,function(a,b) return a.y<b.y end)
        for _,v in ipairs(items) do
            local row=rows[#rows]
            if not row or v.y-row.y>20 then row={y=v.y};rows[#rows+1]=row end
            row[#row+1]=v
            v.r=#rows
        end
        for _,row in ipairs(rows) do
            table.sort(row,function(a,b) return a.x<b.x end)
            for i,v in ipairs(row) do v.c=i end
        end
        return rows
    end
    local function focus(m,t)
        if m.slots then return t.byIndex[get(m.owner,"_CurrentSlotNo")] end
        local selected=t.slots[addr(call(m.l,"get_SelectedItem"))]
        if selected then return selected end
        local i=tonumber(call(m.l,"get_CursorIndex")) or tonumber(call(m.l,"get_SelectedIndex"))
        if m.grid and not t.byIndex[i] then
            local r,c=call(m.l,"get_CursorRow"),call(m.l,"get_CursorColumn")
            if not r or not c then
                local v=property(m.cur,"index")
                if v and type(v)~="number" then r,c=v.y,v.x end
            end
            if r and c then
                local row=arrange(t)[r+1]
                if row then return row[c+1] end
            end
        end
        return t.byIndex[i] or t.byIndex[number(property(m.cur,"cursorIndex"))] or t.byIndex[number(property(m.cur,"index"))]
    end
    local function directions(dx,dy,verticalFirst)
        local h=string.rep(dx>0 and "R" or "L",math.abs(dx))
        local v=string.rep(dy>0 and "D" or "U",math.abs(dy))
        return verticalFirst and v..h or h..v
    end
    -- Sort by rendered rows, so a horizontal menu, a list and a grid share the same routing.
    local function route(t,f)
        local rows=arrange(t)
        local dest=t.slots[t.id]
        local dx,dy=dest.c-f.c,dest.r-f.r
        return directions(dx,dy,dest.c>#rows[f.r])
    end
    -- The same zero-based cell index drives hit testing, movement, and confirmation.
    local function valid(m,i)
        if type(i)=="number" and i>=0 and i<m.n and i%1==0 then return math.floor(i) end
    end
    local function treeFocus(m)
        local s=m.tree
        local ctl=get(s,"_ControlEquipTreeFreeCursor")
        local p=call(ctl,"get_GlobalPosition")
        if p and visible(ctl) then
            local i=cell(m.g,p.x,p.y)
            if i then return i end
        end
        local mgr=manager("smithy.GuiSmithyFsmManager")
        local idx=call(call(mgr,"get_WeaponTreeListCursor"),"get_index")
        local lo=get(s,"EquipTreeViewIndexRangeMin")
        if idx and lo then
            local c,r=idx.x-lo.x,idx.y-lo.y
            if c>=0 and c<m.g.cols then return valid(m,r*m.g.cols+c) end
        end
    end
    local function vectorIndex(m,v)
        local c,r=v.x,v.y
        if c and r and c>=0 and c<m.g.cols then return valid(m,r*m.g.cols+c) end
    end
    local function position(m)
        if m.index~=nil then return valid(m,call(m.l,"get_CursorIndex")) or valid(m,m.index) end
        if m.tree then return treeFocus(m) end
        if m.col then
            local r=number(property(m.cur,"cursorIndex")) or tonumber(call(m.l,"get_CursorIndex"))
            local c=pageNumber(m.col)
            if r and c and c>=0 and c<m.g.cols then return valid(m,r*m.g.cols+c) end
            return
        end
        if m.cur then
            local v=property(m.cur,"index")
            if m.g.cols==1 then
                local i=valid(m,v) or valid(m,call(m.cur,"getIndex"))
                if i then return i end
                local first=call(m.cur,"getUseListFirstIndex")
                if type(first)=="number" and type(v)=="number" then
                    i=valid(m,v-first)
                    if i then return i end
                end
            else
                local ok,i=pcall(vectorIndex,m,v)
                if ok and i then return i end
                i=valid(m,call(m.cur,"getListIndex"))
                if i then return i end
            end
        end
        if m.g.cols>1 then
            local r,c=call(m.l,"get_CursorRow"),call(m.l,"get_CursorColumn")
            if type(r)=="number" and type(c)=="number" and c>=0 and c<m.g.cols then
                local i=valid(m,r*m.g.cols+c)
                if i then return i end
            end
        end
        local item=call(m.l,"get_SelectedItem")
        return valid(m,call(item,"get_ListIndex")) or valid(m,call(m.l,"get_CursorIndex"))
            or valid(m,call(m.l,"get_SelectedIndex"))
    end
    local function targetId(m,i)
        if m.col then return i+(number(property(m.cur,"scrollIndex")) or 0)*m.g.cols end
        if m.tree then
            local lo=get(m.tree,"EquipTreeViewIndexRangeMin")
            return (i%m.g.cols+(lo and lo.x or 0)).."/"..(math.floor(i/m.g.cols)+(lo and lo.y or 0))
        end
        return i
    end
    local function disabled(item)
        return item and (call(item,"get_Enabled")==false or call(item,"get_CanSelect")==false)
    end
    local function target(m,x,y)
        if m.dialog then return dialogs.hit(m,x,y) end
        if m.panes then
            for _,pane in ipairs(m.panes) do
                local py=y
                if pane==m.panes[1] and y>=469 then py=y-39 end
                local i=valid(pane,cell(pane.g,x,py))
                if i then return pane.g==m.panes[1].g and i or i+40,{cell=i,grid=pane.g} end
            end
            return
        end
        if not m.g then
            for _,opt in ipairs(m.choices or {m}) do
                local t=hit(opt,x,y)
                if t then
                    t.source=opt
                    return opt.key.."/"..tostring(t.id).."/"..t.index,t
                end
            end
            return
        end
        local i=valid(m,cell(m.g,x,y))
        if not i then return end
        -- Only trust physical controls for disabled flags when the list drives focus.
        -- The FSM may recycle the same decoration for different entries.
        if not m.tree and (not m.cur or m.name=="start") then
            local a=call(m.l,"get_Items")
            if a then
                local ok,items=pcall(function() return a:get_elements() end)
                if ok and type(items)=="table" then
                    for _,item in ipairs(items) do
                        if call(item,"get_ListIndex")==i and visible(item) and disabled(item) then return end
                    end
                end
            end
        end
        return targetId(m,i),{cell=i}
    end
    local function locate(m,p)
        if m.dialog then return dialogs.path(m,p.id) end
        if p.boxAction then
            if m.g~=layouts.storage then return "t","switch" end
            return "",0
        end
        if p.tab then
            local t=m.tabs
            if not t or not t.index then return end
            if m.panes and m.g~=layouts.storage then return "t","switch" end
            local dx=p.tab-t.index
            if t.cycle then return string.rep(t.cycle,dx%t.n),t.index end
            return string.rep(dx>0 and t.keys:sub(2) or t.keys:sub(1,1),math.abs(dx)),t.index
        end
        local t=p.t
        if m.g then
            if m.panes and t.grid~=m.g then
                return t.grid==m.panes[1].g and "z" or "t","switch"
            end
            if not m.panes and not m.col and targetId(m,t.cell)~=p.id then return end
            local f=position(m)
            if not f then return end
            local cols=m.g.cols
            if m.col then
                f=targetId(m,f)
                return directions(p.id%cols-f%cols,math.floor(p.id/cols)-math.floor(f/cols)),f
            end
            local dx=t.cell%cols-f%cols
            local dy=math.floor(t.cell/cols)-math.floor(f/cols)
            return directions(dx,dy),f
        end
        if not visible(t.item) or disabled(t.item) or (call(t.item,"get_ListIndex") or t.index)~=t.index then return end
        local f=focus(t.source or m,t)
        if not f then return end
        if f.id==t.id then return "",f.id end
        local path=route(t,f)
        if #path>0 then return path,f.id end
    end
    local function canConfirm(m,p)
        if m.dialog then return m.focus==p.id and dialogs.enabled(m,p.id) end
        if m.g then
            if m.tree or m.cur then return true end
            local item=call(m.l,"get_SelectedItem")
            if item and call(item,"get_ListIndex")==p.t.cell then
                return not disabled(item) and call(item,"get_CanDecide")~=false
            end
            return true
        end
        return call(p.t.item,"get_CanDecide")~=false
    end
    local function commit(ticket,action,delay)
        lock=frame+(delay or 8)
        send(ticket,action)
    end
    local function confirm(m,p)
        if canConfirm(m,p) then commit(p.ticket,"A",m.dialog and 12 or 8) end
    end
    local moving

    local function pulse(p,path,pos)
        send(p.ticket,path:sub(1,1))
        p.msg=epoch.." "..p.ticket.." "..serial.."!"
        p.pos=pos;p.length=pos=="switch" and 25 or #path;p.sent=frame;p.done=nil;p.candidate=nil
        moving=p
    end
    local function advance(m)
        local p=moving
        if not p then return end
        if frame-p.sent>32 then moving=nil;return end
        if not p.done then
            if fs.read("menu82done.txt")~=p.msg then return end
            p.done=frame
        end
        local path,pos=locate(m,p)
        if not path then moving=nil;return end
        if pos==p.pos then
            p.candidate=nil
            if frame-p.done>=7 then
                moving=nil
                if not p.retried and not m.tree and not m.dialog and pos~="switch" and not m.panes then
                    p.retried=true
                    pulse(p,path,pos)
                end
            end
            return
        end
        if p.candidate~=pos then p.candidate=pos;return end
        moving=nil
        if p.boxAction then commit(p.ticket,p.boxAction);return end
        if m.dialog and path=="" then confirm(m,p);return end
        if #path>0 and #path<p.length then pulse(p,path,pos) end
    end

    local drag
    local function turn(ticket,keys,dir)
        if dir~=0 then send(ticket,keys:sub(dir>0 and 2 or 1,dir>0 and 2 or 1)) end
    end
    local function pageTurn(m,ticket,dir)
        if m.quantity then return end
        local total=number(property(m.cur,"totalItemMax"))
        local size=number(property(m.cur,"listItemMax"))
        if m.k==1 and total and size and size>0 and total>0 and total<=size then return end
        turn(ticket,m.pageKeys or "LR",dir)
    end
    local function onArrow(panel,x,y)
        if not visible(panel) then return false end
        local pt=call(panel,"get_GlobalPosition")
        return pt and math.abs(pt.x-x)<=34 and math.abs(pt.y-y)<=33
    end
    -- Descending left edges of native footer buttons, in viewport units.
    local ab={{1786,"B"},{1680,"A"}}
    local singleFooter={{1680,"A"}}
    local footers={[1]=ab,[2]=ab,[3]=ab,[4]=ab,[10]={ab[1],ab[2],{1570,"Y"}}}
    local function navigation(m,p,prev)
        local x,y=p.x,p.y
        -- A facility list and a legend-only page can both use direct mode.
        -- Only the former has a known A/B layout.
        local footer=footers[m.k] or (m.standardAB or m.k==12 and m.l) and ab
        if not m.slots and not m.panes and not footer and not startup88 and y>=900 then
            local ok,action,hasLegend=pcall(hints.lookup,x,y)
            if ok and action then commit(p.ticket,action);return true end
            if y>=1008 and y<=1080 and x>=1680 and x<=1910 then
                if not hasLegend then commit(p.ticket,x<1786 and "A" or "B") end
                return true
            end
        end
        if m.panes then
            if y>=881 and y<=929 and x>=1437 and x<=1661 then
                p.boxAction=x<1548 and "l" or "r"
                if m.g==layouts.storage then commit(p.ticket,p.boxAction)
                else pulse(p,"t","switch") end
                return true
            end
            if math.abs(y-m.tabs.y)>m.tabs.h/2 then return false end
        end
        if m.slots and y>=976 and y<=1080 and x>=1672 and x<=1910 then
            local empty=visible(get(m.selected,"_Txt_NoData"))
            local filled=visible(get(m.selected,"_Pnl_Detail")) or visible(get(m.selected,"_Txt_PlName"))
            if not empty and not filled then
                local slot=call(get(m.owner,"_SlotDataArray"),"get_element",get(m.owner,"_CurrentSlotNo"))
                local name=get(slot,"_HunterName")
                if type(name)~="string" then return true end
                empty=name==""
            end
            -- 1080p row centres 1000 (occupied only) and 1047.
            local bottom=y>=1024
            if empty and not bottom then return true end
            local action=not empty and bottom and "Y" or (x<1786 and "A" or "B")
            commit(p.ticket,action)
            return true
        end
        if startup88 and m.k==5 then footer=call(m.l,"get_ItemCount")==1 and singleFooter or footers[1] end
        if footer and y>=1008 and y<=1080 and x<=1910 then
            for _,button in ipairs(footer) do
                if x>=button[1] then commit(p.ticket,button[2]);return true end
            end
        end
        if m.k==10 or (m.k==12 and not m.panes) then return false end
        if m.k==1 then
            -- Shoulder buttons change the book independently of list paging.
            if x>=867 and x<=958 and math.abs(y-424)<=60 then
                turn(p.ticket,"lr",-1)
                return true
            end
            if x>=1805 and x<=1920 and math.abs(y-559)<=60 then
                turn(p.ticket,"lr",1)
                return true
            end
        end
        local t=m.tabs
        if t and math.abs(y-t.y)<=t.h/2 then
            if t.left and (math.abs(x-t.left)<36 or math.abs(x-t.right)<36) then
                turn(p.ticket,t.keys,x-(t.left+t.right)/2)
                return true
            end
            local i=math.floor((x-t.x)/t.w+0.5)
            if i>=0 and i<t.n then
                if t.index and (i~=t.index or m.panes and m.g~=layouts.storage) then
                    p.tab=i;p.name=m.name
                    local path,pos=locate(m,p)
                    if path and #path>0 and #path<t.n then pulse(p,path,pos) end
                end
                return true
            end
        end
        if m.detail and math.abs(y-194)<35 and x>=1540 and x<1880 then
            turn(p.ticket,"zt",x-1708)
            return true
        end
        if m.name=="material" and math.abs(x-681)<106 and math.abs(y-745)<36 then
            if not m.quantity and call(m.owner,"isEnableDecideButton")~=false then
                if prev and prev.id=="finish" and p.ticket==prev.ticket+1 then
                    send(p.ticket,"m")
                else armed={ticket=p.ticket,id="finish"} end
            end
            return true
        end
        if m.quantity then return true end
        if m.arrows then
            for _,pair in ipairs(m.arrows) do
                local root=pair[1]=="" and m.window or get(m.window,pair[1])
                for side=2,3 do
                    if onArrow(get(get(root,pair[side]),"_pnl_Tab"),x,y) then
                        turn(p.ticket,"lr",side==2 and -1 or 1)
                        return true
                    end
                end
            end
        end
        local foot=m.footer
        if m.k==1 then foot={x=454,y=869,w=110} end
        if not foot and m.pager then
            for i,dir in ipairs({"Left","Right"}) do
                local arrow=get(m.pager,"_OnlyArrow"..dir.."Panel")
                if not visible(arrow) then arrow=get(get(m.pager,"_Arrow"..dir),"_pnl_Tab") end
                if onArrow(arrow,x,y) then
                    pageTurn(m,p.ticket,i==1 and -1 or 1)
                    return true
                end
            end
            local panel=get(m.pager,"_NumDisplayPanel")
            local pos=call(panel,"get_GlobalPosition")
            if pos and visible(panel) then foot={x=pos.x,y=pos.y,w=112} end
        end
        if foot and math.abs(y-foot.y)<=33 and math.abs(x-foot.x)<=foot.w then
            if math.abs(x-foot.x)>=12 then pageTurn(m,p.ticket,x-foot.x) end
            return true
        end
    end

    local function gesture(m,ticket,axis,n,x,y)
        if m.dialog or m.k==10 or m.k==12 then return end
        armed=nil;moving=nil
        if not m.tree and m.k~=1 and x and y then
            local t=m.tabs
            if axis=="P" and t and math.abs(t.y-y)<=t.h/2 and x>=t.left-30 and x<=t.right+30 then
                turn(ticket,t.keys,n)
                return
            end
            if axis=="P" and m.detail and x>=1510 then turn(ticket,"zt",n);return end
            if m.g and not cell(m.g,x,y) and not (m.footer and math.abs(y-m.footer.y)<34 and math.abs(x-m.footer.x)<m.footer.w) then return end
        end
        if axis=="P" then
            drag=nil
            if math.abs(n)==1 then pageTurn(m,ticket,n) end
            return
        end
        if math.abs(n)>12 then return end
        if not drag or ticket~=drag.ticket then
            drag={ticket=ticket,axis=axis,goal=0,issued=0}
        end
        if drag.axis~=axis then return end
        drag.goal=n
    end
    local function scrollTree(m)
        local d=drag
        if not d then return end
        if d.msg then
            if frame-d.sent>30 then drag=nil;return end
            if fs.read("menu82done.txt")~=d.msg then return end
            d.msg=nil
        end
        if d.issued==d.goal then return end
        local backwards=d.issued>d.goal
        local vertical=d.axis=="V"
        local i=m.g and position(m)
        local lo=get(m.tree,"EquipTreeViewIndexRangeMin")
        if i and m.col then
            local at=vertical and math.floor(targetId(m,i)/m.g.cols) or i%m.g.cols
            local count=vertical and number(property(m.cur,"itemMax")) or (not vertical and m.g.cols)
            if backwards and at<=0 or not backwards and count and count>0 and at>=count-1 then
                d.issued=d.goal
                return
            end
        end
        if i and lo then
            local at=vertical and (lo.y+math.floor(i/m.g.cols)) or (lo.x+i%m.g.cols)
            local count=get(m.tree,vertical and "_EquipTreeItemMaxY" or "_EquipTreeItemMaxX")
            if (backwards and at<=0) or (not backwards and type(count)=="number"
                and count>=(vertical and m.g.rows or m.g.cols) and at>=count-1) then
                d.issued=d.goal
                return
            end
        end
        local dir=vertical and (backwards and "U" or "D") or (backwards and "L" or "R")
        send(d.ticket,dir)
        d.issued=d.issued+(backwards and -1 or 1)
        d.msg=epoch.." "..d.ticket.." "..serial.."!"
        d.sent=frame
    end


    local function handle(m,raw)
        local seq,gen,axis,n,startX,startY=raw:match("^(%d+) (%d+) ([PHV]) (%-?%d+) ?(%d*) ?(%d*)$")
        if seq then
            if tonumber(gen)==epoch and frame>=lock then gesture(m,tonumber(seq),axis,tonumber(n),tonumber(startX),tonumber(startY)) end
            return
        end
        local ticket,g,x,y=raw:match("^(%d+) (%d+) (%d+) (%d+)$")
        if not ticket or tonumber(g)~=epoch then return end
        drag=nil
        local prev=armed
        armed=nil;moving=nil
        if frame<lock then return end
        local p={ticket=tonumber(ticket),x=tonumber(x),y=tonumber(y)}
        -- Title emblem only. Never pass a tap through a foreground dialog.
        if not startup88 and not m.dialog and not m.slots
            and p.x>=20 and p.x<=122 and p.y>=24 and p.y<=130 then
            commit(p.ticket,"B")
            return
        end
        local buttons=m.dialog and m.dialog.buttons or m.nativeButtons
        if buttons then
            for _,b in ipairs(buttons) do
                if (not m.dialog or m.actions and m.actions[b[1]]) and math.abs(p.x-b[2])<=b[4] and math.abs(p.y-b[3])<=b[5] then
                    commit(p.ticket,b[1])
                    return
                end
            end
            if m.dialog then return end
        end
        if (not buttons or m.panes) and not m.dialog and navigation(m,p,prev) then return end
        p.id,p.t=target(m,p.x,p.y)
        if p.id==nil then return end
        local path,pos=locate(m,p)
        if not path or #path>24 then return end
        local repeatTap=prev and prev.id==p.id and p.ticket==prev.ticket+1
        if path=="" and (m.dialog or repeatTap) then confirm(m,p);return end
        armed={id=p.id,ticket=p.ticket}
        if #path>0 then pulse(p,path,pos) end
    end

    return function()
        if frame%36==2 then pcall(findMenus) end
        if frame%3~=0 and key=="" then return end
        local ok,m=pcall(current)
        if not ok then m=nil end
        local new=m and m.key or ""
        if new~=key then
            if moving and moving.tab and m and m.tabs and m.name and moving.name==m.name then
                key=new;armed=nil
            else key=new;epoch=epoch+1;armed=nil;moving=nil;drag=nil;lock=0 end
        end
        local state=m and (epoch.." "..m.k) or "0 0"
        if state~=output or (m and frame%30==0) then fs.write("menu80.txt",state);output=state end
        if not m then return end
        local raw=fs.read("menu80tap.txt")
        if raw and raw~=last then last=raw;handle(m,raw) end
        advance(m)
        scrollTree(m)
    end
end)()


re.on_pre_application_entry("BeginRendering",function()
    frame=frame+1
    pcall(menu80)
    if frame%2==1 then pcall(syncBlade) end
    if frame%8==1 then pcall(readGeometry) end
    if frame%4==0 then pcall(mapTap) end
    manager,window=nil,nil
    if frame%60==1 then
        local prev={}
        for _,e in ipairs(found) do prev[e.key]=e end
        pcall(discover)
        pcall(bind)
        local keep={}
        for _,e in ipairs(found) do
            local old=prev[e.key]
            if old and old.id==e.id then e.place=old.place; e.track=old.track; e.pivot=old.pivot end
            keep[e.key]=states[e.key]
        end
        for key in pairs(active) do keep[key]=states[key] end
        states=keep
    end
    for _,e in ipairs(found) do pcall(tick,e) end
    pcall(noticeTick)
end)
