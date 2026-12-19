local seq=0
local function obj(t)
 t.call=function(self,k,v)
  if k=="set_Position" then self.get_Position=v end
  if k=="set_Scale" then self.get_Scale=v end
  return self[k]
 end
 return t
end
Vector3f={new=function(x,y,z) return {x=x,y=y,z=z} end}
local function gui(id,n,p)
 local panel=obj{get_Name=p,get_address=id,get_Position=Vector3f.new(0,0,0),get_Scale=Vector3f.new(1,1,1),get_GlobalPosition={x=210,y=860},get_Visible=true}
 local view=obj{get_Child=panel,get_address=id+9,get_Visible=true}
 return obj{get_Enabled=true,get_GameObject=obj{get_Name=n},get_View=view},panel
end
local a,m=gui(1,"hud_mapwindow_01","pnl_MapWindow")
local b,w=gui(2,"hud_circleshortcut","pnl_Customshortcut")
local back=obj{get_GlobalPosition={x=210,y=860},get_Size={w=400,h=400},get_ControlPoint=5}
local function artwork(pic,panel,x,y,w,h)
 pic.get_Size={w=w,h=h}
 pic.get_ControlPoint=5
 local fn=pic.call
 pic.call=function(self,k,v)
  if k=="get_GlobalPosition" then return {x=x+panel.get_Position.x,y=y+panel.get_Position.y} end
  return fn(self,k,v)
 end
end
artwork(back,m,210,860,400,400)
local t
local function component(o) o.get_type_definition=function() return t end return o end
local _,palette=gui(41,"","")
local _,circle=gui(40,"","")
circle.get_GlobalPosition={x=1218,y=909}
palette.get_GlobalPosition={x=925,y=695}
local items={}
for i=1,3 do
 local _,v=gui(i+50,"","")
 v.get_Size={w=84,h=84}
 v.get_ControlPoint=5
 local fn=v.call
 v.call=function(self,k,val)
   if k=="get_GlobalPosition" then return {x=1545+i*98+self.get_Position.x,y=68+self.get_Position.y} end
   return fn(self,k,val)
 end
 items[i]=v
 if i>1 then items[i-1].get_Next=v end
end
local hud,root=gui(70,"hud","pnl_Hud")
local _,hp=gui(71,"","pnl_Gauge")
local _,party=gui(72,"","scrL_BuddyName")
root.get_Child=hp hp.get_Next=party
local invalid=arg[1]=="invalid"
if invalid then back.get_GlobalPosition.x=9000 end
local function data(o)
 o.get_field=function(self,key) return self[key] end
 return o
end
local rows={}
for i,k in ipairs({4,5,12,0,10}) do
 local _,p=gui(100+i,"","")
 artwork(p,p,1710,720,300,60)
 rows[i]=data{info=data{type=k},pnl_ChatInfoPanel=p}
end
local list={call=function(_,k,i) if k=="get_Count" then return #rows else return rows[i+1] end end}
local scene={call=function(_,_,n) return {get_elements=function()
 if n=="via.gui.GUI" then return {a,b,hud} end
 if n=="snow.gui.GuiChatInfoWindow" then return {data{GuiChatInfoList=list}} end
 if n=="snow.gui.GuiQuestHudMapWindow" then return {component{_view=a.get_View,MapBack=back}} end
 if n=="snow.gui.GuiHud_TgCamera" then return {component{_tgCameraUIIconList=obj{get_Child=items[1]}}} end
 return {component{_CustomShortPalette=palette,_CustomShortCirclePanel=circle,_CustomShortCircleButton=circle}}
end} end}
t={get_method=function() return 1 end,get_field=function(_,k) return {get_data=function(_,o) return o[k] end} end}
local function id(n) return n end
sdk={get_native_singleton=id,find_type_definition=function() return t end,typeof=id,call_native_func=function() return scene end,hook=function(_,_,p) post=p end,to_int64=id,to_ptr=id}
local lines={}
for l in io.lines(arg[1]) do lines[#lines+1]=l end
local geometry=nil
local setting=0
local ack=""
fs={read=function(key) if key=="shortcut_geometry.txt" then return geometry end return tostring(setting) end,write=function(k,v) ack=v end}
sdk.to_managed_object=id
log={info=error}
local hooks,storage={},{}
t.get_method=function(_,k) return k end
sdk.hook=function(k,pre,post) hooks[k]={pre,post} end
thread={get_hook_storage=function() return storage end}
local manager={QuestMapState=0,get_field=function(o,k) return o[k] end,set_field=function(o,k,v) o[k]=v end}
sdk.get_managed_singleton=function() return manager end
local view=a.get_View
view.get_Position=Vector3f.new(0,30,7)
re={on_pre_application_entry=function(_,f) frame=f end}
dofile("touch/touch67.lua")
local function run(n) for i=1,n do frame() end end
for i=1,180 do
 rows[1].pnl_ChatInfoPanel.get_Position.x=180-i
 view.get_Position.x=i%4
 if i%7==0 then view.get_Position.y=30 end
 run(1)
 assert(view.get_Position.x==i%4 and view.get_Position.y==30 and view.get_Position.z==7)
 assert(rows[1].pnl_ChatInfoPanel.get_Position.x==180-i)
end
assert(w.get_Position.x==240 and w.get_Position.y==-289)
assert(m.get_Position.x==0 and m.get_Position.y==0 and m.get_Scale.x==1)
assert(circle.get_Scale.x==1.74 and circle.get_Position.x==0)
assert(hp.get_Position.x==410 and party.get_Position.x==1570)
for i,v in ipairs(items) do
 local g=v:call("get_GlobalPosition")
 assert(g.x==460 and g.y==219+96*(i-1))
end
assert(palette.get_Position.x==-715 and palette.get_Position.y==491)
assert(not post)
assert(rows[1].pnl_ChatInfoPanel.get_Position.y==-570)
assert(rows[2].pnl_ChatInfoPanel.get_Position.y==-485)
for i=3,5 do assert(rows[i].pnl_ChatInfoPanel.get_Position.y==0) end
rows[1].info.type=0
run(15)
assert(rows[1].pnl_ChatInfoPanel.get_Position.y==0)
assert(rows[3].pnl_ChatInfoPanel.get_Position.y==-485)
rows[2].info.type=0
run(10)
assert(rows[3].pnl_ChatInfoPanel.get_Position.y==-532)
local opt=hooks.getHudMapTypeState[2]
local win={oldQuestMapState=0,get_field=manager.get_field}
local function render()
 hooks.update[1]({nil,manager})
 manager.QuestMapState=0
 hooks.update[2](42)
 hooks.updateInput[1]({nil,win})
 manager.QuestMapState=0
 hooks.updateInput[2](42)
 win.oldQuestMapState=manager.QuestMapState
 run(1)
end
assert(opt(0)==0)
view.get_Visible=false
setting=1
for i=1,120 do render() end
assert(opt(0)==1 and opt(2)==2 and manager.QuestMapState==2 and ack=="1:MATCH",ack)
manager.QuestMapState=1
hooks.update[1]({nil,manager}) hooks.update[2](42)
assert(manager.QuestMapState==1)
setting=2
for i=1,30 do render() end
assert(opt(0)==0 and manager.QuestMapState==0 and ack=="2:MATCH",ack)
setting=4 run(4) assert(opt(0)==0)
assert(view.get_Position.y==30 and m.get_Position.y==0)
print("PASS: update overwrite, input overwrite, ACK, rapid taps, hidden, zero displacement, HUD")

local function near(x,y) assert(math.abs(x-y)<.05,tostring(x).." ~= "..tostring(y)) end
local function check(i,x,y,k,px,py,pk,cx,cy)
 geometry=lines[i]
 run(95)
 cx=cx or 960; cy=cy or 716
 near(w.get_Position.x+cx+258,x)
 near(w.get_Position.y+cy+193,y)
 near(circle.get_Scale.x,k)
 near(palette.get_Scale.y,pk)
 near(cx-35+w.get_Position.x+palette.get_Position.x+35*pk,px)
 near(cy-21+w.get_Position.y+palette.get_Position.y+21*pk,py)
end
local function x(u) return 960+(u-960)*1080/881 end
local function y(v) return v*1080/881 end
local lx,ly=x(1920*.711255431),621
local dx,dy=x(1920*.2982684076),918
check(1,lx,ly,1.74,dx,dy,1)
check(2,x(1150),y(340),1.74,dx,dy,1)
check(3,x(1150),y(340),1.74,dx,dy,1.35)
check(4,x(1333),y(411),1.74*1.2,x(440),y(520),.8)
check(5,1600,550,1.74,550,830,1,1200,716)
check(6,1080,336,1.74,480,840,1)
check(1,lx,ly,1.74,dx,dy,1)
geometry="invalid" run(20) near(circle.get_Scale.x,1.74)
print("PASS: 1219, L drag, D-pad scale, both moved and resized, wide and letterbox, reset")
