local RIFLE=0x5DD5E66D
local ped={id=1}
local gun={id=999}
local suppressed=false
local mouseBlocked,actionBlocked=false,false
local rejectActionName=false
local firstOrigin, lastBlast
local boneAvailable=true
local weapon=RIFLE
local total, rounds, clock=30,30,1000
local readFail,writeFail,wrongWrite=false,false,false
local debits=0
local left,right,nativeFire,nativeAim=false,false,false,false
local useRaw=false
local reloadKey=false
local reloadUntil, reloadTasks, reloadFallbacks=0,0,0
local simulateAnimation=true
local soundEnd, soundId, stopped, peak, attempts={},0,0,0,0
local failSound=false
local hasSound=true
local pad={lt=0,rt=0}
local frame,toggle,unload,jobs
jobs={}
local spawned,launched,exploded,played,deleted=0,0,0,0,0
local objects={}
local label, loglines, notices=nil,{},{}
local target={x=0,y=55,z=.85}
local rayStart,rayEnd,nearOnly,camOnly
local rayFail=false
local allowDelete=false
vh={}
function vh.buffer(size)
 assert(size>=16)
 local a={v=0}
 function a:set_i32(_,v) self.v=v end
 function a:i32(_) return self.v end
 function a:u32(_) return self.v end
 function a:vector(_) return self.vec or {x=0,y=0,z=0} end
 return a
end
function vh.has(k) return k=="input_claim" or k=="text_label" or k=="text_label_clear" or (allowDelete and k=="delete_entity") end
function vh.text_label(key,value) assert(key==RIFLE);label=value;return true end
function vh.text_label_clear(key) assert(key==RIFLE);label=nil;return true end
function vh.input_claim() end
function vh.read_file(name) assert(name=="shot.wav");if hasSound then return "mock WAV bytes" end;return nil,"not found" end
function vh.block_input(key) assert(key=="0x01");mouseBlocked=true end
function vh.joaat(name) assert(type(name)=="string");return 123 end
function vh.ticks() return clock end
function vh.hotkey(k,f) assert(k=="PAGEUP");toggle=f end
function vh.on_frame(f) frame=f end
function vh.on_unload(f) unload=f end
function vh.after(_,f) jobs[#jobs+1]=coroutine.create(f) end
function vh.wait(_) coroutine.yield() end
function vh.notify(msg) notices[#notices+1]=msg end
function vh.log(msg) loglines[#loglines+1]=msg end
function vh.ped_ammo(p)
 assert(p==ped)
 if readFail then return nil,"mock unavailable" end
 return {{weapon=RIFLE,rounds=rounds,total=total,magazine_size=30}}
end
function vh.ped_ammo_set(p,w,r,t)
 assert(p==ped and w==RIFLE and r==rounds-1 and t==total-1,"not a one-round debit")
 if writeFail then return false end
 if wrongWrite then return true end
 rounds,total=r,t
 debits=debits+1
 return true
end
function vh.mouse() return {left=not useRaw and left,right=not useRaw and right} end
function vh.key_down(k) if k=="R" then return reloadKey end; return useRaw and ((k=="0x01" and left) or (k=="0x02" and right)) or false end
function vh.pad() return pad end
function vh.spawn_object(key)
 error("no projectile should spawn")
 -- unreachable
 assert(key==0x30814D83D5E94F2D)
 spawned=spawned+1
 local e={id=spawned+1,visible=false}
 objects[e]=true
 return e
end
function vh.delete_entity(e) assert(objects[e]);objects[e]=nil;deleted=deleted+1;return true end
local function activeCount()
 local n=0
 for id,finish in pairs(soundEnd) do if finish>clock then n=n+1 else soundEnd[id]=nil end end
 return n
end
vh.audio={
 play=function(n,o)
  assert(n=="shot.wav" and o.volume==.45)
  attempts=attempts+1
  if failSound then failSound=false;return nil,"simulated temporary failure" end
  assert(activeCount()<16,"voice overflow")
  soundId=soundId+1; played=played+1; soundEnd[soundId]=clock+2000
  peak=math.max(peak,activeCount())
  return soundId
 end,
 playing=function(id) return soundEnd[id]~=nil and soundEnd[id]>clock end,
 stop=function(id) soundEnd[id]=nil;stopped=stopped+1;return true end
}
function vh.texture() error("no overlays") end
vh.draw={image=function() error("no overlays") end,line=function() error("no overlays") end}
vh.draw={text=function() end}
function vh.native(n,...)
 local a={...}
 if n=="PAD::DISABLE_CONTROL_ACTION" and rejectActionName then error("name unavailable") end
 if n=="PAD::DISABLE_CONTROL_ACTION" or n==0xF863094301664992 then assert(a[1]==0 and a[2]==0x07CE1E61 and a[3]==true);actionBlocked=true;return end
 if n=="PLAYER::PLAYER_PED_ID" then return ped end
 if n=="ENTITY::DOES_ENTITY_EXIST" then return a[1]==ped or a[1]==gun or objects[a[1]]==true end
 if n=="PLAYER::GET_PLAYER_INDEX" then return 0 end
 if n=="PLAYER::DISABLE_PLAYER_FIRING" then assert(a[1]==0);suppressed=a[2];return end
 if n=="WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX" then assert(a[1]==ped);return gun end
 if n=="ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then assert(a[1]==gun and type(a[2])=="number");return boneAvailable and 2 or -1 end
 if n=="ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then assert(a[1]==gun and a[2]==2);return {x=0,y=1,z=0.85} end
 if n=="ENTITY::IS_ENTITY_DEAD" then return false end
 if n=="PED::IS_PED_SHOOTING" then return nativeFire end
 if n=="PED::IS_PED_RELOADING" then return reloadUntil>clock end
 if n=="TASK::TASK_RELOAD_WEAPON" then assert(a[1]==ped and a[2]==true);reloadTasks=reloadTasks+1;if simulateAnimation then reloadUntil=clock+1600 end;return end
 if n=="WEAPON::MAKE_PED_RELOAD" then assert(a[1]==ped);reloadTasks=reloadTasks+1;if simulateAnimation then reloadUntil=clock+1600;return true end;return false end
 if n=="CAM::IS_AIM_CAM_ACTIVE" then return nativeAim end
 if n=="ENTITY::GET_ENTITY_COORDS" then if a[1]==gun then return {x=0,y=.65,z=.85} end;return {x=0,y=0,z=0} end
 if n=="CAM::GET_FINAL_RENDERED_CAM_COORD" or n=="CAM::GET_GAMEPLAY_CAM_COORD" then return {x=0,y=-2,z=.85} end
 if n=="CAM::GET_FINAL_RENDERED_CAM_ROT" or n=="CAM::GET_GAMEPLAY_CAM_ROT" then return {x=0,y=0,z=0} end
 if n=="WEAPON::GET_CURRENT_PED_WEAPON" then assert(#a==4);a[2].v=weapon;return true end
 if n=="SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE" then assert(#a==5);rayStart,rayEnd=a[1],a[2];return 1 end
 if n=="SHAPETEST::GET_SHAPE_TEST_RESULT" then
   assert(#a==6)
   if rayFail then return 1 end
   local cam=rayStart.y<0
   local hit=target.y>=rayStart.y and target.y<=rayEnd.y and not (nearOnly and cam) and not (camOnly and not cam)
   a[2].v=hit and 1 or 0
   a[3].vec=target
   a[4].vec={x=0,y=-1,z=0}
   return 2
 end
 if n=="ENTITY::SET_ENTITY_VISIBLE" then
   assert(objects[a[1]])
   if a[2] and not a[1].visible then launched=launched+1 end
   a[1].visible=a[2];return
 end
 if n=="ENTITY::SET_ENTITY_COORDS_NO_OFFSET" then assert(#a==6 and objects[a[1]]);firstOrigin=firstOrigin or a[2];a[1].pos=a[2];return end
 if n=="ENTITY::SET_ENTITY_COLLISION" then assert(#a==4);return end
 if n=="ENTITY::FREEZE_ENTITY_POSITION" or n=="ENTITY::SET_ENTITY_HAS_GRAVITY" or n=="ENTITY::SET_ENTITY_HEADING" then assert(#a==2);return end
 if n=="FIRE::ADD_EXPLOSION" then assert(#a==6 and suppressed and mouseBlocked and actionBlocked);exploded=exploded+1;lastBlast=a[1];return end
 error("unexpected native: "..n)
end
local function tick(ms,consumed)
 clock=clock+ms
 if reloadUntil>0 and reloadUntil<=clock then rounds=math.min(30,total);reloadUntil=0 end
 mouseBlocked,actionBlocked=false,false
 frame()
 for i=#jobs,1,-1 do
   local ok,err=coroutine.resume(jobs[i]);assert(ok,err)
   if coroutine.status(jobs[i])=="dead" then table.remove(jobs,i) end
 end
end
dofile("scripts/AGAY47/main.lua")
left,right=true,true;tick(10);assert(exploded==0 and not mouseBlocked)
left,right=false,false;toggle();tick(16)
assert(spawned==0 and label=="AGAY47" and suppressed and mouseBlocked and actionBlocked)
left,right=true,true
for i=1,30 do tick(90);assert(exploded==i and total==30-i and rounds==30-i) end
for i=1,50 do tick(90);assert(exploded==30 and total==0 and rounds==0) end
assert(played==30 and peak<=14 and reloadTasks==0)
toggle();toggle();tick(90);assert(total==0 and exploded==30,"toggle must not refill")
-- Ammo acquired by game, not by mod. Two finite magazines and real reload.
total,rounds=60,30;left=false;tick(300);left=true
for i=1,30 do tick(90) end
assert(exploded==60 and total==30 and rounds==0 and reloadTasks==1)
for i=1,17 do tick(90);assert(exploded==60) end
tick(90);assert(exploded==61 and rounds==29 and total==29)
for i=1,29 do tick(90) end
assert(exploded==90 and total==0 and rounds==0 and reloadTasks==1)
-- Another weapon remains normal.
weapon=1;tick(90);assert(exploded==90 and not suppressed and not actionBlocked and not mouseBlocked)
weapon=RIFLE;left=false;tick(90)
-- Manual partial-mag reload via R with genuine reserve.
total,rounds=35,10;reloadKey=true;tick(90);assert(reloadTasks==2)
reloadKey=false;tick(1600);assert(total==35 and rounds==30)
-- Raw mouse and controller; temporary sound error recovery.
useRaw=true;rejectActionName=true;left,right=true,true;failSound=true;tick(90)
tick(90);tick(90);assert(exploded==93 and total==32 and played==91)
left=false;tick(90);pad.lt,pad.rt=1,1;tick(90);assert(exploded==94 and total==31)
pad.lt,pad.rt=0,0;tick(90)
-- Missing ammo record cannot produce free explosions.
readFail=true;left=true;tick(90);assert(exploded==94 and total==31)
readFail=false;left=false;tick(300)
-- Failed or unverifiable write cannot produce explosions.
writeFail=true;left=true;tick(90);assert(exploded==94 and total==31)
writeFail=false;tick(90);assert(exploded==94 and total==31)
toggle();toggle();wrongWrite=true;tick(90);assert(exploded==94 and total==31)
wrongWrite=false;toggle();toggle();left=false;tick(90)
-- Retain instant close, independent near ray, camera ray, distant effects.
target={x=0,y=1.5,z=.85};left=true;tick(90);left=false;tick(90)
assert(math.abs(lastBlast.y-1.32)<.001)
nearOnly=true;target={x=0,y=4,z=.85};left=true;tick(90);left=false;tick(90)
assert(math.abs(lastBlast.y-3.82)<.001)
nearOnly=false;camOnly=true;target={x=0,y=4.5,z=.85};left=true;tick(90);left=false;tick(90)
assert(math.abs(lastBlast.y-4.32)<.001)
camOnly=false;target={x=0,y=55,z=.85};left=true;tick(90)
assert(math.abs(lastBlast.y-54.82)<.001 and exploded==98 and debits==98)
toggle();tick(90);assert(not suppressed and not actionBlocked and not mouseBlocked and activeCount()==0)
-- A clean public install has no optional audio file; still fire and debit.
hasSound=false;left=false;toggle();tick(90)
local oldPlayed,oldAttempts=played,attempts
left=true;tick(90)
assert(exploded==99 and debits==99 and played==oldPlayed and attempts==oldAttempts)
toggle()
for _,s in ipairs(loglines) do assert(not s:match("tick error"),s) end
print(("PASS: %d explosions, %d verified ammo debits, %d real-reload requests, %d peak voices; finite ammo, no free refill, failure locks, close/distant impacts, switching and audio recovery"):format(exploded,debits,reloadTasks,peak))
