-- Factorio transfers the removed mod's state through info.json:migrates_from.
-- Recover layout definitions only; never resume a removed mod's work queues.
local Migration={}
local B=require("__railweaver__/scripts/blueprints")
local P=require("__railweaver__/scripts/layouts")
local S=require("__railweaver__/scripts/slots")
local copy=require("util").table.deepcopy

local function slot(index)
  return type(index)=="number" and index%1==0 and index>=1 and index<=3
end

function Migration.check_export(export,force)
  if type(export)~="string" then return nil,"No saved blueprint export" end
  local inventory=game.create_inventory(1)
  local ok,template,why=pcall(function()
    if inventory[1].import_stack(export)~=0 then return nil,"Invalid blueprint export" end
    local t,error_=B.import(inventory[1],{force=force})
    if not t then return nil,error_ end
    if t.anchor.type~="straight-rail" and t.anchor.type~="elevated-straight-rail" then
      return nil,"Expected a straight or diagonal rail-layout blueprint"
    end
    local forward,backward=0,0
    for _,lane in ipairs(t.lanes or {}) do
      if lane.travel==1 then forward=forward+1 elseif lane.travel==-1 then backward=backward+1 end
    end
    if #t.lanes~=4 or forward~=2 or backward~=2 then
      return nil,"Expected four tracks: two forward and two backward"
    end
    for _,entity in ipairs(t.entities) do
      local kind=prototypes.entity[entity.name].type
      if kind=="train-stop" or kind=="locomotive" or kind=="cargo-wagon" or kind=="fluid-wagon"
        or kind=="artillery-wagon" or kind=="rail-ramp" or kind:find("curved%-rail") then
        return nil,"Station/train/curve blueprint is not a simple four-track layout"
      end
    end
    -- Importing can re-encode a blueprint for the current engine version.
    -- Keep the original export after validating its actual native contents.
    t.export=export
    return t
  end)
  inventory.destroy()
  if not ok then return nil,"Blueprint validation failed: "..tostring(template) end
  return template,why
end

local function recover(old,player,report)
  local state={enabled=false,templates={},profiles={},slot_drafts={},selected_profile=1,
    stamp_keys={},stamp_order={},grid_origins={},last_stamps={},status="Disabled after migration",
    schema_version=2,slot_policy=1,build_policy=1,layout_policy=1,corner_policy=1,
    roboport_entry_policy=1,roboport_policy=1,controls_policy=1}
  local cache={}
  local function templates(source)
    local result={}
    for _,previous in pairs(type(source)=="table" and source or {}) do
      if type(previous)=="table" and type(previous.export)=="string" then
        local entry=cache[previous.export]
        if not entry then
          local t,why=Migration.check_export(previous.export,player.force)
          entry={template=t,reason=why};cache[previous.export]=entry
          report.checked=report.checked+1
          if not t then
            report.rejected=report.rejected+1
            report.reasons[#report.reasons+1]=tostring(why)
          end
        end
        if entry.template then
          local t=copy(entry.template);t.automatic=previous.automatic
          result[P.key(t)]=t
        end
      end
    end
    return result
  end
  for index=1,3 do
    local profile=type(old.profiles)=="table" and old.profiles[index]
    if type(profile)=="table" then
      local checked=templates(profile.templates)
      local name=type(profile.name)=="string" and profile.name or "Layout "..index
      local saved,why=P.store(state,index,checked,name)
      if saved then
        local revision=tonumber(profile.revision)
        state.profiles[index].revision=revision and math.max(1,math.floor(revision)) or 1
        S.saved(state,index)
        report.profiles=report.profiles+1
      elseif next(checked) then
        -- Retain valid halves as editable drafts, never as a loaded saved pair.
        state.slot_drafts[index]={name=name,templates=checked,changes={straight=true,diagonal=true}}
        report.reasons[#report.reasons+1]="Slot "..index..": "..tostring(why)
      end
    end
    local draft=type(old.slot_drafts)=="table" and old.slot_drafts[index]
    if type(draft)=="table" then
      local checked=templates(draft.templates)
      if next(checked) then
        state.slot_drafts[index]={name=type(draft.name)=="string" and draft.name or "",
          templates=checked,changes=copy(type(draft.changes)=="table" and draft.changes or {})}
      end
    end
  end
  if slot(old.selected_profile) then state.selected_profile=old.selected_profile end
  state.templates=templates(old.templates)
  if slot(old.loaded_profile) and state.profiles[old.loaded_profile] and next(state.templates) then
    local ready=P.ready(state.templates)
    if ready then
      state.loaded_profile=old.loaded_profile
      state.loaded_revision=math.min(tonumber(old.loaded_revision) or 1,state.profiles[old.loaded_profile].revision)
      state.loaded_exports={}
      for key,t in pairs(state.templates) do state.loaded_exports[key]=t.export end
    end
  end
  -- Existing legacy saved snapshots can recover their selected indicator.
  P.adopt_saved(state)
  if next(state.profiles) or next(state.templates) or next(state.slot_drafts) then state.starter_policy=1 end
  return state
end

local function cleanup_gui(root)
  -- Iterate a snapshot because destroying a child modifies the parent's array.
  for _,element in pairs(root.children) do
    if element.valid then
      if element.get_mod()=="railweaver" and (element.name:match("^railwright_") or element.name:match("^railwright%-")) then
        element.destroy()
      else cleanup_gui(element) end
    end
  end
end

function Migration.apply()
  if storage.railweaver_rename and storage.railweaver_rename.done then return end
  local old=storage._migrated and storage._migrated.railwright
  if type(old)~="table" then return end
  local report={done=true,checked=0,rejected=0,profiles=0,players=0,reasons={}}
  storage.players=storage.players or {}
  for index,previous in pairs(type(old.players)=="table" and old.players or {}) do
    local player=game.get_player(index)
    if player and type(previous)=="table" and not storage.players[index] then
      local before=report.profiles
      storage.players[index]=recover(previous,player,report)
      report.players=report.players+1
      player.print({"railweaver.migrated-layouts",report.profiles-before})
    end
  end
  for _,player in pairs(game.players) do
    for _,root in pairs{player.gui.top,player.gui.left,player.gui.center,player.gui.screen,player.gui.relative} do cleanup_gui(root) end
  end
  -- Retain _migrated.railwright unchanged as a recovery archive. It is never
  -- passed to the construction controller and cannot resume queued work.
  storage.railweaver_rename=report
  log("Railweaver migration: "..report.profiles.." saved four-track layouts recovered; "..report.rejected.." blueprint exports rejected")
  return report
end

return Migration
