local PARTS = {
    {"hp", {"hud"}, "pnl_Hud/pnl_Gauge"},
    {"name", {"hud"}, "pnl_Hud/pnl_PlayerName"},
    {"party", {"hud"}, "pnl_Hud/scrL_BuddyName"},
    {"clock", {"hud"}, "pnl_Hud/pnl_Timer"},
    {"sharpness", {"hud_Sharpness"}, "pnl_Sharpness"},
    {"minimap", {"hud_mapwindow_*"}, ""},
    {"shortcuts", {"hud_circleshortcut"}, "pnl_Customshortcut"},
    {"buffs", {"hud_LevelBuff"}, "pnl_LevelBuffList"},
    {"weapon_gauge", {"*Gauge", "hud_Ham"}, ""},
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
        if p:sub(1, 1) == "*" and #name >= #p - 1 and name:sub(-(#p - 1)) == p:sub(2) then return true end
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
local function readBlade()
    local pm=sdk.get_managed_singleton("snow.player.PlayerManager")
    local p=pm and call(pm,"findMasterPlayer")
    if not p then return 0 end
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
    local live,discovered={},{}
    local function remember(k,obj)
        if obj then live[k]={o=obj,at=frame} end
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
        {"GuiStartMenu","snow.gui.fsm.startmenu.GuiStartMenu","_ScrLSubWindowList _MenuList _IconMenuList",true},
        {"GuiQuestMapDetailWindow","snow.gui.GuiQuestMapDetailWindow","MapFastTravelList MapBossList MapIconCategorySquareList",true},
        {"GuiLobbyHudMapWindow","snow.gui.GuiLobbyHudMapWindow","_FacilityCommonMenuCtrl._TopSubMenuList _FacilityCommonMenuCtrl._TopMenuList",true},
        {"GuiKitchen_BBQ","snow.gui.GuiKitchen_BBQ","_scrL_Item",true},
        {"GuiKitchen","snow.gui.fsm.kitchen.GuiKitchen","_ScrLMysetList _ScrGDangoMenuList _KitchenFacilityCommonMenu._TopSubMenuList _KitchenFacilityCommonMenu._TopMenuList",true},
        {"GuiItemShop","snow.gui.fsm.itemshop.GuiItemShop","_BuyWindow._ScrLItemList _FacilityMenu._TopSubMenuList _FacilityMenu._TopMenuList",true},
        {"GuiPointShop","snow.gui.fsm.pointshop.GuiPointShop","_BuyWindow._ScrLItemList _FacilityMenu._TopSubMenuList _FacilityMenu._TopMenuList",true},
        {"GuiQuestCounterMR","snow.gui.GuiQuestCounterMR","_scrL_QuestTypeList",true},
        {"GuiQuestBoard","snow.gui.GuiQuestBoard","_scrL_QuestBoard",true},
        {"GuiOptionWindow","snow.gui.GuiOptionWindow","_scrL_MainOption _scrL_InitOption <_TopMenu>k__BackingField._TopSubMenuList <_TopMenu>k__BackingField._TopMenuList",false},
        {"GuiTradeCenter","snow.gui.GuiTradeCenter","_scrL_TradeList _FacilityCommonMenu._TopSubMenuList _FacilityCommonMenu._TopMenuList",true},
        {"GuiRoomService","snow.gui.fsm.roomservice.GuiRoomService","_scrL_ChangeBGMList _scrL_BGMList scrL_AntiqueItemList _FacilityMenu._TopSubMenuList _FacilityMenu._TopMenuList",false},
        {"GuiOtomoSmithy","snow.gui.fsm.otomosmithy.GuiOtomoSmithy","_ScrLOtomoSmithyEquipMakeSeriesEquipList _ScrLOtomoSmithyEquipMakeSeriesList _ScrLOtomoSmithyOtomoList _OtomoSmithyFacilityCommonMenu._TopSubMenuList _OtomoSmithyFacilityCommonMenu._TopMenuList",true},
        {"GuiOtomoHire","snow.gui.fsm.otomohire.GuiOtomoHire","_OtomoHireFacilityCommonMenu._TopSubMenuList _OtomoHireFacilityCommonMenu._TopMenuList",true},
        {"GuiSideQuestRequestMenu","snow.gui.GuiSideQuestRequestMenu","_FacilityCommonMenu._TopSubMenuList _FacilityCommonMenu._TopMenuList _FacilityCommonMenuSecond._TopSubMenuList _FacilityCommonMenuSecond._TopMenuList",true},
        {"GuiOtomoParkGuide","snow.gui.GuiOtomoParkGuide","_FacilityCommonMenu._TopSubMenuList _FacilityCommonMenu._TopMenuList",true},
        {"GuiOtomoSpyUnitTitleMenu","snow.gui.fsm.otomospy.GuiOtomoSpyUnitTitleMenu","_FacilityMenu._TopSubMenuList _FacilityMenu._TopMenuList",true},
        {"GuiOtomoBoard","snow.gui.fsm.otomoboard.GuiOtomoBoard","_OtomoBoardFacilityCommonMenu._TopSubMenuList _OtomoBoardFacilityCommonMenu._TopMenuList",true},
        {"GuiItemBoxMenu","snow.gui.fsm.itembox.GuiItemBoxMenu","_FacilityMenu._TopSubMenuList _FacilityMenu._TopMenuList",true},
        {"GuiPostMan","snow.gui.fsm.postman.GuiPostMan","_TopMenuCtl._TopSubMenuList _TopMenuCtl._TopMenuList _FacilityCommonMenu._TopSubMenuList _FacilityCommonMenu._TopMenuList",true},
        {"GuiMysteryLabo","snow.gui.labo.GuiMysteryLabo","_TopMenuCtl._TopSubMenuList _TopMenuCtl._TopMenuList",true},
        {"GuiTrainingCounter","snow.gui.fsm.trainingcounter.GuiTrainingCounter","_FacilitycCommonMenu._TopSubMenuList _FacilitycCommonMenu._TopMenuList",true},
        {"GuiKitchenTable","snow.gui.fsm.kitchen.GuiKitchenTable","_KitchenTableFacilityCommonMenu._TopSubMenuList _KitchenTableFacilityCommonMenu._TopMenuList",true},
        {"GuiHyakuryuItemShop","snow.gui.fsm.hyakuryuitemshop.GuiHyakuryuItemShop","_FacilityCommonMenu._TopSubMenuList _FacilityCommonMenu._TopMenuList",true},
        {"GuiCamp","snow.gui.fsm.camp.GuiCamp","_CampFacilityCommonMenu._TopSubMenuList _CampFacilityCommonMenu._TopMenuList",true},
    }
    for _,a in ipairs(extra) do
        names[a[1]]=a[2]
        if a[4] then pcall(installMenu,a[1],"lateUpdate") end
    end
    local scan=0
    local function findMenus()
        scan=scan%#extra+1
        local sm=sdk.get_native_singleton("via.SceneManager")
        local scene=sdk.call_native_func(sm,sdk.find_type_definition("via.SceneManager"),"get_CurrentScene")
        for _,k in ipairs({extra[scan][1],"q","s","c"}) do
            if k==extra[scan][1] or frame%36==2 then
            discovered[k]=nil
            local n=names[k]
            pcall(function()
                local comps=scene:call("findComponents(System.Type)",sdk.typeof(n))
                for _,o in ipairs(comps:get_elements()) do
                    if call(o,"isOpen")==true then discovered[k]=o; break end
                end
            end)
            end
        end
    end
    local function obj(k)
        local a=live[k]
        local o=a and frame-a.at<5 and a.o or discovered[k]
        if o and call(o,"isOpen")~=false then return o end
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
    local function addr(o) return o and call(o,"get_address") end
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
        local menu=get(s,"_FacilityCommonMenu")
        local entry=menus(s,"_scrL_WeaponList _scrL_ArmorList _scrL_EquipTypeList")
            or list(menu,"_TopSubMenuList",6)
        if entry then return entry end
        local top=get(menu,"_TopMenuList")
        if visible(top) then return screen(3,"smith",top,nil,state) end
    end

    local function current()
        local gm=sdk.get_managed_singleton("snow.gui.GuiManager")
        local dialog=gm and call(gm,"get_refGuiCommonDialogWindow")
        if dialog and call(dialog,"isOpen")==true then return list(dialog,"_DialogList",5) end
        local c=obj("c") or (gm and call(gm,"get_refGuiCommonSelectWindow"))
        if c and call(c,"isOpen")~=false then
            local entry=list(c,"_scrL_ChoiceList",5)
            if entry or call(c,"isOpen")==true then return entry end
        end
        local s=obj("s")
        if s then
            local entry=smithy(s)
            if entry then return entry end
        end
        local q=obj("q")
        if q then
            local entry=counter(q)
            if entry then return entry end
        end
        for _,a in ipairs(extra) do
            local o=obj(a[1])
            if o then
                if (a[1]=="GuiItemShop" or a[1]=="GuiPointShop") and visible(get(o,"_ItemNumSelectWindowPanel")) then return end
                local entry=menus(o,a[3])
                if entry then return entry end
            end
        end
    end
    -- Irregular menus use their measured controls.
    local function hit(m,x,y)
        local items={}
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
                if b.pictures and w>=24 and w<=1400 and h>=14 and h<=190 then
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
    local function focus(m,t)
        local selected=t.slots[addr(call(m.l,"get_SelectedItem"))]
        if selected then return selected end
        local i=tonumber(call(m.l,"get_CursorIndex"))

        return t.byIndex[i]
    end
    local function directions(dx,dy,verticalFirst)
        local h=string.rep(dx>0 and "R" or "L",math.abs(dx))
        local v=string.rep(dy>0 and "D" or "U",math.abs(dy))
        return verticalFirst and v..h or h..v
    end
    -- Sort by rendered rows, so a horizontal menu, a list and a grid share the same routing.
    local function route(t,f)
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
        if m.tree then return treeFocus(m) end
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
        if not m.g then
            local t=hit(m,x,y)
            if t then return tostring(t.id).."/"..t.index,t end
            return
        end
        local i=valid(m,cell(m.g,x,y))
        if not i then return end
        -- Only trust physical controls for disabled flags when the list drives focus.
        -- The FSM may recycle the same decoration for different entries.
        if not m.cur and not m.tree then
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
        local t=p.t
        if m.g then
            if targetId(m,t.cell)~=p.id then return end
            local f=position(m)
            if not f then return end
            local cols=m.g.cols
            local dx=t.cell%cols-f%cols
            local dy=math.floor(t.cell/cols)-math.floor(f/cols)
            return directions(dx,dy),f
        end
        if not visible(t.item) or disabled(t.item) or (call(t.item,"get_ListIndex") or t.index)~=t.index then return end
        local f=focus(m,t)
        if not f then return end
        if f.id==t.id then return "",f.id end
        local path=route(t,f)
        if #path>0 then return path,f.id end
    end
    local function canConfirm(m,p)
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
    local moving

    local function pulse(p,path,pos)
        send(p.ticket,path:sub(1,1))
        p.msg=epoch.." "..p.ticket.." "..serial.."!"
        p.pos=pos;p.length=#path;p.sent=frame;p.done=nil;p.candidate=nil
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
                if not p.retried and not m.tree then
                    p.retried=true
                    pulse(p,path,pos)
                end
            end
            return
        end
        if p.candidate~=pos then p.candidate=pos;return end
        moving=nil
        if #path>0 and #path<p.length then pulse(p,path,pos) end
    end
    local drag
    local function pageTurn(m,ticket,dir)
        if m.k~=1 then return end
        local total=number(property(m.cur,"totalItemMax"))
        local size=number(property(m.cur,"listItemMax"))
        if total and size and size>0 and total>0 and total<=size then return end
        -- D-pad, not the shoulder keys used by the quest detail view.
        send(ticket,dir>0 and "R" or "L")
    end
    local function gesture(m,ticket,axis,n)
        armed=nil;moving=nil
        if axis=="P" then
            drag=nil
            if math.abs(n)==1 then pageTurn(m,ticket,n) end
            return
        end
        if not m.tree or math.abs(n)>12 then return end
        if not drag or ticket~=drag.ticket then
            drag={ticket=ticket,axis=axis,goal=0,issued=0}
        end
        if drag.axis~=axis then return end
        drag.goal=n
    end
    local function scrollTree(m)
        local d=drag
        if not d or not m.tree then return end
        if d.msg then
            if frame-d.sent>30 then drag=nil;return end
            if fs.read("menu82done.txt")~=d.msg then return end
            d.msg=nil
        end
        if d.issued==d.goal then return end
        local backwards=d.issued>d.goal
        local vertical=d.axis=="V"
        local i=position(m)
        local lo=get(m.tree,"EquipTreeViewIndexRangeMin")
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
        local seq,gen,axis,n=raw:match("^(%d+) (%d+) ([PHV]) (%-?%d+)$")
        if seq then
            if tonumber(gen)==epoch and frame>=lock then gesture(m,tonumber(seq),axis,tonumber(n)) end
            return
        end
        local ticket,g,x,y=raw:match("^(%d+) (%d+) (%d+) (%d+)$")
        if not ticket or tonumber(g)~=epoch then return end
        drag=nil
        local prev=armed
        armed=nil;moving=nil
        if frame<lock then return end
        local p={ticket=tonumber(ticket),x=tonumber(x),y=tonumber(y)}
        if m.k==1 and p.y>=836 and p.y<=902 and math.abs(p.x-454)<=110 then
            if math.abs(p.x-454)>=12 then pageTurn(m,p.ticket,p.x-454) end
            return
        end
        p.id,p.t=target(m,p.x,p.y)
        if p.id==nil then return end
        local path,pos=locate(m,p)
        if not path or #path>24 then return end
        if path=="" and prev and prev.id==p.id and p.ticket==prev.ticket+1 then
            if not canConfirm(m,p) then return end
            lock=frame+8
            send(p.ticket,"A")
            return
        end
        armed={id=p.id,ticket=p.ticket}
        if #path>0 then pulse(p,path,pos) end
    end

    return function()
        if frame%6==2 then pcall(findMenus) end
        if frame%3~=0 and key=="" then return end
        local ok,m=pcall(current)
        if not ok then m=nil end
        local new=m and m.key or ""
        if new~=key then key=new;epoch=epoch+1;armed=nil;moving=nil;drag=nil;lock=0 end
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
