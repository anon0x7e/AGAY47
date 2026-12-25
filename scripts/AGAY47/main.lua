-- AGAY47 v0.9.3 TEST | ViceHook 0.31.0+ | offline story mode
-- Only the player-held base KZ-59 is designated. Trigger-driven instant explosions, with normal rifle fire blocked.
local RIFLE = 0x5DD5E66D -- Kozlov KZ-59
local RANGE = 65.0
local FIRE_INTERVAL = 90 -- milliseconds
local reloadHeld, reloadRequested, ammoWarning, emptyWarning = false,false,false,false
local ammoFault = false
local EXPLOSION_SIZE = 0.70
local SHOT_SOUND,SHOT_VOLUME="shot.wav",.45
local MAX_VOICES, SOUND_MS = 14, 2100 -- ViceHook supports 16 concurrent voices per mod
local voices, audioRetryAt, audioErrors = {},0,0
local optionalSound=true
local CLOSE_IMPACT, NEAR_PROBE = 5.0, 12.0
local closeBlasts,rayHits,rayMisses,rayPending,rayBad,nativeShots=0,0,0,0,0,0
local lastReport=nil
local ENABLE_KEY = "PAGEUP"
local enabled = false
local nextFire, selected, wasTrigger = 0,false,false
local fireSuppressed, originSource = nil,nil
local cachedGun,cachedBone=nil,nil
local shots, impacts = 0,0
local blockFailed, actionBlockFailed, reportedNativeFire = false,false,false
local weaponOut=vh.buffer(32)
local hitBuf,pointBuf,normalBuf,entityBuf=vh.buffer(32),vh.buffer(32),vh.buffer(32),vh.buffer(32)
local function N(name,...) return vh.native(name,...) end
local function vec(x,y,z) return {x=x,y=y,z=z} end
local function add(a,b) return vec(a.x+b.x,a.y+b.y,a.z+b.z) end
local function sub(a,b) return vec(a.x-b.x,a.y-b.y,a.z-b.z) end
local function mul(a,s) return vec(a.x*s,a.y*s,a.z*s) end
local function length(a) return math.sqrt(a.x*a.x+a.y*a.y+a.z*a.z) end
local function exists(e) return e and N("ENTITY::DOES_ENTITY_EXIST",e) end
local function log(s) vh.log("[AGAY47 v0.9.3] "..s) end
local function stopVoice(id)
  if vh.audio and type(vh.audio.stop)=="function" then pcall(vh.audio.stop,id) end
end
local function stopSounds()
  for _,v in ipairs(voices) do stopVoice(v.id) end
  voices={};audioRetryAt=0
end
local function playShot(now)
  if not optionalSound or not vh.audio or type(vh.audio.play)~="function" or now<audioRetryAt then return end
  -- Keep the reverb but clear completed voices. Steal the oldest tail
  -- well before the hook's 16-voice limit during a long full-auto burst.
  for i=#voices,1,-1 do
    local v=voices[i]
    local finished=now-v.started>=SOUND_MS
    if not finished and type(vh.audio.playing)=="function" then
      local ok,active=pcall(vh.audio.playing,v.id)
      finished=ok and active==false
    end
    if finished then stopVoice(v.id);table.remove(voices,i) end
  end
  while #voices>=MAX_VOICES do stopVoice(table.remove(voices,1).id) end
  local ok,id,why=pcall(vh.audio.play,SHOT_SOUND,{volume=SHOT_VOLUME})
  if not ok or not id then
    audioErrors=audioErrors+1
    if audioErrors==1 or audioErrors%20==0 then
      log("custom audio temporarily unavailable: "..tostring(ok and why or id))
    end
    -- Release our own lingering voices and retry on a later shot.
    -- Never permanently disable audio for a temporary mixer error.
    stopSounds()
    audioRetryAt=now+120
    return
  end
  voices[#voices+1]={id=id,started=now}
end
local function restoreFiring()
  if fireSuppressed~=nil then
    pcall(N,"PLAYER::DISABLE_PLAYER_FIRING",fireSuppressed,false)
    fireSuppressed=nil
  end
end
local function suppressFiring()
  local player=N("PLAYER::GET_PLAYER_INDEX")
  if type(player)~="number" or player<0 then return end
  if fireSuppressed~=nil and fireSuppressed~=player then restoreFiring() end
  N("PLAYER::DISABLE_PLAYER_FIRING",player,true)
  if fireSuppressed==nil then log("native rifle fire suppression enabled") end
  fireSuppressed=player
end
local function resetTracking()
  nextFire,selected,wasTrigger=0,false,false
  reloadHeld,reloadRequested,ammoWarning,emptyWarning=false,false,false,false
  restoreFiring()
  cachedGun,cachedBone=nil,nil
end
local function summarize()
  log(("trigger_ticks=%d impacts=%d close=%d ray_hits=%d ray_misses=%d ray_pending=%d ray_bad=%d native_fire=%d"):format(shots,impacts,closeBlasts,rayHits,rayMisses,rayPending,rayBad,nativeShots))
end
local function disable()
  enabled=false
  summarize()
  resetTracking()
  stopSounds()
  if vh.has("text_label_clear") then pcall(vh.text_label_clear,RIFLE) end
end
local function currentWeapon(ped)
  weaponOut:set_i32(0,0)
  N("WEAPON::GET_CURRENT_PED_WEAPON",ped,weaponOut,0,false)
  return weaponOut:u32(0)
end
local function toggle()
  if enabled then disable(); vh.notify("AGAY47 OFF"); return end
  local ped=N("PLAYER::PLAYER_PED_ID")
  if not exists(ped) or N("ENTITY::IS_ENTITY_DEAD",ped) then vh.notify("AGAY47: load into free roam first");return end
  enabled=true
  blockFailed,actionBlockFailed,reportedNativeFire=false,false,false
  ammoFault,audioErrors=false,0
  stopSounds()
  optionalSound=true
  if type(vh.read_file)=="function" then
    local ok,bytes=pcall(vh.read_file,SHOT_SOUND)
    if ok and bytes==nil then optionalSound=false;log("optional shot.wav not installed; native explosion audio only") end
  end
  resetTracking()
  if vh.has("text_label") then
    local ok,ret=pcall(vh.text_label,RIFLE,"AGAY47")
    log("weapon label rename: "..tostring(ok and ret))
  end
  vh.notify("AGAY47 READY | NORMAL AMMO")
end
local function validPoint(v,near,maxDist)
  return type(v)=="table" and type(v.x)=="number" and type(v.y)=="number" and type(v.z)=="number"
    and length(sub(v,near))<=maxDist
end
local function dot(a,b) return a.x*b.x+a.y*b.y+a.z*b.z end
local function unit(v,fallback)
  local d=length(v)
  if d<0.001 then return fallback end
  return mul(v,1/d)
end
local function trace(a,b,ped)
  hitBuf:set_i32(0,0)
  -- Clear outputs to avoid treating a stale vector as a fresh collision.
  for _,buf in ipairs({pointBuf,normalBuf,entityBuf}) do
    for i=0,28,4 do buf:set_i32(i,0) end
  end
  local h=N("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE",a,b,-1,ped,7)
  if not h or h<=0 then rayBad=rayBad+1;return nil end
  local status=N("SHAPETEST::GET_SHAPE_TEST_RESULT",h,hitBuf,pointBuf,normalBuf,entityBuf,false)
  if status~=2 then
    if status==1 then rayPending=rayPending+1 else rayBad=rayBad+1 end
    return nil
  end
  if hitBuf:i32(0)==0 then rayMisses=rayMisses+1;return nil end
  local point=pointBuf:vector(0)
  local delta=sub(b,a)
  local distance=length(delta)
  if not validPoint(point,a,distance+0.5) then rayBad=rayBad+1;return nil end
  local direction=unit(delta,vec(0,1,0))
  local projection=dot(sub(point,a),direction)
  if projection<-.4 or projection>distance+.5 or length(sub(sub(point,a),mul(direction,projection)))>.65 then
    rayBad=rayBad+1;return nil
  end
  rayHits=rayHits+1
  return {point=point,normal=normalBuf:vector(0)}
end
local function reportOrigin(source)
  if source~=originSource then originSource=source;log("projectile origin: "..source) end
end
local function boneHash(name)
  local h=0
  for i=1,#name do
    h=(h+name:lower():byte(i)) & 0xffffffff
    h=(h+(h<<10)) & 0xffffffff
    h=(h~(h>>6)) & 0xffffffff
  end
  h=(h+(h<<3)) & 0xffffffff
  h=(h~(h>>11)) & 0xffffffff
  h=(h+(h<<15)) & 0xffffffff
  return h>=0x80000000 and h-0x100000000 or h
end
local function findBone(entity,name)
  local ok,bone=pcall(N,"ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME",entity,boneHash(name))
  return ok and type(bone)=="number" and bone or -1
end
local function muzzle(ped,dir,at)
  local gun=N("WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX",ped,0)
  if exists(gun) then
    local grip=N("ENTITY::GET_ENTITY_COORDS",gun,true)
    if validPoint(grip,at,3.0) then
      if cachedGun~=gun then
        cachedGun,cachedBone=gun,-1
        -- These are candidate names, not assumptions: only use a resolved bone.
        for _,name in ipairs({"gun_muzzle","muzzle","WAP_Muzzle","Gun_Muzzle"}) do
          local bone=findBone(gun,name)
          if type(bone)=="number" and bone>=0 then cachedBone=bone;break end
        end
      end
      if cachedBone and cachedBone>=0 then
        local p=N("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE",gun,cachedBone)
        if validPoint(p,grip,1.5) then reportOrigin("weapon muzzle bone");return add(p,mul(dir,0.08)) end
      end
      reportOrigin("weapon object")
      return add(grip,mul(dir,0.40))
    end
  end
  local hand=findBone(ped,"SKEL_R_Hand")
  if type(hand)=="number" and hand>=0 then
    local p=N("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE",ped,hand)
    if validPoint(p,at,2.5) then reportOrigin("right hand fallback");return add(p,mul(dir,0.55)) end
  end
  reportOrigin("lower body fallback")
  return add(add(at,vec(0,0,0.35)),mul(dir,0.55))
end
local function cameraRay(ped,frame)
  local cam=N("CAM::GET_"..frame.."_CAM_COORD")
  local rot=N("CAM::GET_"..frame.."_CAM_ROT",2)
  local c=math.cos(rot.x)
  local dir=vec(-math.sin(rot.z)*c,math.cos(rot.z)*c,math.sin(rot.x))
  return cam,rot,dir,trace(cam,add(cam,mul(dir,RANGE)),ped)
end
local function blastPoint(hit,from)
  -- Put the blast just outside the struck surface, not buried in a wall.
  local back=unit(sub(from,hit.point),vec(0,0,1))
  local normal=hit.normal
  if validPoint(normal,vec(0,0,0),1.5) and length(normal)>.5 then
    normal=unit(normal,back)
    if dot(normal,back)<0 then normal=mul(normal,-1) end
  else normal=back end
  return add(hit.point,mul(normal,.18))
end
local function shotPath(ped)
  -- Kerosene's confirmed gameplay-camera path is the primary collision ray.
  local cam,rot,dir,camHit=cameraRay(ped,"GAMEPLAY")
  local p=N("ENTITY::GET_ENTITY_COORDS",ped,true)
  local origin=muzzle(ped,dir,p)
  if not camHit then
    local _,_,_,renderedHit=cameraRay(ped,"FINAL_RENDERED")
    camHit=renderedHit
  end
  local target=camHit and camHit.point or add(origin,mul(dir,RANGE))
  local aim=unit(sub(target,origin),dir)
  if dot(aim,dir)<.1 then aim=dir end
  -- Independent near ray: start slightly behind the estimated muzzle and
  -- extend well past a near target instead of ending exactly on its surface.
  local near=trace(add(origin,mul(aim,-.35)),add(origin,mul(aim,NEAR_PROBE)),ped)
  local best,source=nil,"range fallback"
  if camHit and (dot(sub(camHit.point,origin),dir)>-.6 or length(sub(camHit.point,origin))<=CLOSE_IMPACT) then
    best,source=camHit,"camera"
  end
  if near and (not best or length(sub(near.point,origin))<length(sub(best.point,origin))) then
    best,source=near,"near muzzle"
  end
  if not best or length(sub(best.point,origin))>CLOSE_IMPACT then
    local far=trace(origin,add(target,mul(aim,.35)),ped)
    if far and (not best or length(sub(far.point,origin))<=length(sub(best.point,origin))+.1) then best,source=far,"muzzle" end
  end
  local endpoint=best and best.point or add(origin,mul(aim,RANGE))
  local distance=length(sub(endpoint,origin))
  local close=best~=nil and distance<=CLOSE_IMPACT
  local mode=close and "close" or (best and "instant hit" or "range fallback")
  local report=mode.."/"..source
  if report~=lastReport then
    log(("impact path: %s distance=%.2f target=(%.2f,%.2f,%.2f)"):format(report,distance,endpoint.x,endpoint.y,endpoint.z))
    lastReport=report
  end
  return {blast=best and blastPoint(best,origin) or endpoint,close=close}
end
local function keyDown(key)
  if not vh.key_down then return false end
  local ok,v=pcall(vh.key_down,key)
  return ok and v==true
end
local function triggerHeld(ped)
  -- Read independent input BEFORE blocking it from the game.
  local mouse=vh.mouse and vh.mouse() or nil
  local pad=vh.pad and vh.pad() or nil
  local firing=N("PED::IS_PED_SHOOTING",ped)
  if firing then
    nativeShots=nativeShots+1
    if not reportedNativeFire then
      reportedNativeFire=true
      log("WARNING: native IS_PED_SHOOTING still true; inspect for rifle fire leakage")
    end
  end
  local aiming=N("CAM::IS_AIM_CAM_ACTIVE")
  local mouseFire=mouse and (mouse.left or keyDown("0x01"))
  local mouseAim=mouse and (mouse.right or keyDown("0x02"))
  local padFire=pad and (pad.rt or 0)>0.25
  local padAim=pad and (pad.lt or 0)>0.25
  -- Native shooting is diagnostic ONLY, not the explosive trigger.
  local fire=(mouseFire and (aiming or mouseAim)) or (padFire and (aiming or padAim))
  local reload=(mouse and keyDown("R")) or (pad and pad.x==true)
  return fire,reload
end
local function blockAttack()
  -- One-frame, specific virtual key: leave right mouse aim and movement alone.
  -- Also suppress the game action, including the controller trigger.
  -- GTA VI script action key, NOT GTA V numeric control index 24.
  if not actionBlockFailed then
    local ok,err=pcall(N,"PAD::DISABLE_CONTROL_ACTION",0,0x07CE1E61,true)
    if not ok then
      ok,err=pcall(N,0xF863094301664992,0,0x07CE1E61,true)
    end
    if not ok then
      actionBlockFailed=true
      log("WARNING: attack action block unavailable: "..tostring(err))
    end
  end
  if not blockFailed then
    local ok,err=pcall(function() vh.block_input("0x01") end)
    if not ok then
      blockFailed=true
      log("WARNING: left mouse block failed: "..tostring(err))
      vh.notify("AGAY47: mouse block unsupported; check ViceHook.log")
    end
  end
end
local function nativeReloading(ped)
  local ok,value=pcall(N,"PED::IS_PED_RELOADING",ped)
  return ok and value==true
end
local function rifleAmmo(ped)
  if type(vh.ped_ammo)~="function" then return nil,"ped_ammo unavailable" end
  local ok,list,why=pcall(vh.ped_ammo,ped)
  if not ok or type(list)~="table" then return nil,tostring(ok and why or list) end
  for _,a in pairs(list) do
    if type(a)=="table" then
      local hash=math.tointeger(tonumber(a.weapon) or 0)
      if hash and (hash & 0xffffffff)==RIFLE then
        local r,t=math.tointeger(tonumber(a.rounds) or -1),math.tointeger(tonumber(a.total) or -1)
        local m=math.tointeger(tonumber(a.magazine_size) or 0)
        if r and t and r>=0 and t>=r and t<=100000 then
          return {weapon=hash,rounds=r,total=t,capacity=m}
        end
        return nil,"invalid ammo values"
      end
    end
  end
  return nil,"KZ-59 missing from ammo records"
end
local function warnAmmo(why)
  if not ammoWarning then
    ammoWarning=true
    log("ammo unavailable: "..tostring(why))
    vh.notify("AGAY47: ammo unavailable; see ViceHook.log")
  end
end
local function consumeRound(ped,a)
  if type(vh.ped_ammo_set)~="function" then return false,"ped_ammo_set unavailable" end
  local ok,ret,why=pcall(vh.ped_ammo_set,ped,a.weapon,a.rounds-1,a.total-1)
  if not ok or ret~=true then return false,tostring(ok and (why or ret) or ret) end
  -- Verify actual game record. Never manufacture an explosion on a failed debit.
  local after,err=rifleAmmo(ped)
  if not after or after.rounds~=a.rounds-1 or after.total~=a.total-1 then
    return false,"ammo write not verified: "..tostring(err or "values differ")
  end
  return true,after
end
local function requestReload(ped)
  if reloadRequested then return end
  reloadRequested=true
  local ok,ret=pcall(N,"WEAPON::MAKE_PED_RELOAD",ped)
  if not ok then ok,ret=pcall(N,0x008104EC861E1AEE,ped) end
  if not ok or ret~=true then
    ok,ret=pcall(N,"TASK::TASK_RELOAD_WEAPON",ped,true)
    if not ok then ok,ret=pcall(N,0xA94632D29D2D6E90,ped,true) end
  end
  log("native reload requested: "..tostring(ok and ret or "unavailable"))
end
local function observe(ped,now)
  if currentWeapon(ped)~=RIFLE then
    if selected then resetTracking() end
    return
  end
  selected=true
  local firing,reload=triggerHeld(ped)
  local reloadPressed=reload and not reloadHeld
  reloadHeld=reload and true or false
  blockAttack()
  suppressFiring()
  if nativeReloading(ped) then return end
  if not firing and not reloadPressed then
    wasTrigger=false
    reloadRequested=false
    return
  end
  if ammoFault then return end
  if firing and not reloadPressed and now<nextFire then return end
  local a,why=rifleAmmo(ped)
  if not a then warnAmmo(why);nextFire=now+250;return end
  ammoWarning=false
  if a.total==0 then
    if not emptyWarning then
      emptyWarning=true
      vh.notify("AGAY47: out of ammo")
      log("out of ammo; buy or pick up rifle ammo")
    end
    nextFire=now+250
    return
  end
  emptyWarning=false
  if reloadPressed then
    reloadRequested=false
    if a.total>a.rounds and (not a.capacity or a.capacity<=0 or a.rounds<a.capacity) then requestReload(ped) end
    return
  end
  if a.rounds==0 then
    if a.total>0 then requestReload(ped) end
    nextFire=now+90
    return
  end
  reloadRequested=false
  if not firing then return end
  nextFire=now+FIRE_INTERVAL
  local f=shotPath(ped)
  local paid,after=consumeRound(ped,a)
  if not paid then
    ammoFault=true
    warnAmmo(after)
    log("ammo debit failed; Page Up OFF/ON to retry after inspecting log")
    return
  end
  shots=shots+1
  playShot(now)
  N("FIRE::ADD_EXPLOSION",f.blast,0,EXPLOSION_SIZE,true,false,f.close and 0.35 or 0.20)
  impacts=impacts+1
  if f.close then closeBlasts=closeBlasts+1 end
  if after.rounds==0 and after.total>0 then requestReload(ped) end
end
local lastStatus=0
local function tick()
  if not enabled then return end
  local ped=N("PLAYER::PLAYER_PED_ID")
  if not exists(ped) or N("ENTITY::IS_ENTITY_DEAD",ped) then disable();return end
  local now=vh.ticks()
  observe(ped,now)
  if now-lastStatus>=5000 then
    lastStatus=now
    if selected then summarize() end
  end
end
vh.hotkey(ENABLE_KEY,toggle)
if vh.has("input_claim") then vh.input_claim({0x21},"AGAY47 toggle") end
vh.on_frame(function()
  local ok,err=pcall(tick)
  if not ok then
    log("tick error: "..tostring(err))
    pcall(disable)
    enabled=false
    vh.notify("AGAY47 error: see ViceHook.log")
  end
end)
vh.on_unload(function() disable() end)
log("ready | Page Up | KZ-59 | instant explosions + custom audio | real magazine + finite reserve | no projectile or overlay")
