local R=require("__railweaver__/scripts/rail-path")
local B=require("__railweaver__/scripts/blueprints")
local LayoutSupports=require("__railweaver__/scripts/layout-supports")
local C=require("__railweaver__/scripts/construction")
local H=require("__railweaver__/scripts/lane-layouts")
local A=require("__railweaver__/scripts/lookahead")
local F=require("__railweaver__/scripts/landfill")
local P=require("__railweaver__/scripts/layouts")
local S=require("__railweaver__/scripts/slots")
local D=require("__railweaver__/scripts/starter")
local E=require("__railweaver__/scripts/accessories")
local G=require("__railweaver__/scripts/corridors")
local K=require("__railweaver__/scripts/corners")
local V=require("__railweaver__/scripts/corner-verification")
local copy=require("util").table.deepcopy
local mod_gui=require("mod-gui")
local N=require("__railweaver__/scripts/messages")
local Clearing=require("__railweaver__/scripts/clearing")
local Driving=require("__railweaver__/scripts/driving")
local M={}
local modes={"current","ground","elevated"}
local function option(player,name) return player.mod_settings["railweaver-"..name].value end
local function upgrade_support_layouts(player,state)
  if state.support_layout_policy==1 then return end
  local cache={};local changed=false
  local function upgrade(templates)
    for key,template in pairs(templates or {})do
      if template.layer=="elevated" and template.support_policy~=1 then
        local next_=cache[template.export]
        if not next_ then next_=B.upgrade(template,player.force);if next_ then cache[template.export]=next_ end end
        if next_ then templates[key]=copy(next_);templates[key].automatic=template.automatic;changed=true end
      end
    end
  end
  upgrade(state.templates)
  for _,profile in pairs(state.profiles or {})do upgrade(profile.templates)end
  for _,draft in pairs(state.slot_drafts or {})do upgrade(draft.templates)end
  if changed then
    state.pending_stamp=nil;state.pending_ghosts=nil;state.pending_corner=nil;state.last_stamps={};state.stamp_keys={};state.stamp_order={}
    state.lane_history=nil;state.lane_jobs=nil
  end
  state.support_layout_policy=1
end
local function state_for(player)
  storage.players=storage.players or {}
  local state=storage.players[player.index]
  if not state then
    state={enabled=false,templates={},profiles={},selected_profile=1,stamp_keys={},stamp_order={},grid_origins={},last_stamps={},status="Disabled",schema_version=2,build_policy=1,layout_policy=1,corner_policy=1,roboport_entry_policy=1,roboport_policy=1,controls_policy=1}
    storage.players[player.index]=state
  end
  upgrade_support_layouts(player,state)
  return state
end
M.state=state_for
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function delta(a,b) return (b-a+8)%16-8 end
local function count(table_) local n=0;for _ in pairs(table_ or {}) do n=n+1 end;return n end
local driver_train=Driving.train
M.driver_train=driver_train
local function release_brake(player,state)
  local request=state.activation_brake
  state.activation_brake=nil
  local character=request and (request.character or player and player.valid and player.character)
  if request and character and character.valid and character.player==player and request.locomotive.valid and request.locomotive.get_driver()==character then
    -- Never write the camera controller's riding state: it may now pilot a
    -- different train remotely while the original character is still seated.
    character.riding_state={acceleration=defines.riding.acceleration.nothing,direction=defines.riding.direction.straight}
  end
end
local function panel(player) return mod_gui.get_frame_flow(player).railweaver_panel end
local function status(player,state,text)
  state.status=text
  local gui=panel(player)
  if gui and gui.valid then
    gui.railweaver_buttons.railweaver_enable.caption=state.activation_brake and "Cancel stop" or state.enabled and {"railweaver.disable"} or {"railweaver.enable"}
    local enable=gui.railweaver_buttons.railweaver_enable
    local blocked=Driving.blocked(player)
    enable.enabled=(state.enabled or state.activation_brake~=nil or (P.is_loaded(state) and not state.verification_job)) and not blocked
    enable.tooltip=blocked and Driving.reason(blocked) or state.activation_brake and "Cancel the stop request; the train stays in manual mode." or P.is_loaded(state) and "Build with the loaded saved layout. Ctrl+Shift+R also toggles construction." or "Save and load a layout before enabling construction."
    local slots=gui.railweaver_slots
    if slots then
      for i=1,3 do
        local draft=S.draft(state,i);local saved=state.profiles[i]
        local busy=state.verification_job~=nil or state.activation_brake~=nil
        slots["railweaver_name_cell_"..i]["railweaver_name_"..i].enabled=not busy
        for _,kind in ipairs{"straight","diagonal"} do
          local cell=slots["railweaver_cell_"..i.."_"..kind]
          local group=S.group(draft.templates,kind);local n=count(group);local t=next(group) and group[next(group)]
          local changed=draft.changes[kind]
          local button=cell["railweaver_import_"..i.."_"..kind]
          button.caption=n==0 and (changed and "Changed: empty" or "Import...") or (changed and "Changed: " or "")..(n==1 and #(t.lanes or {}).." tracks" or n.." layouts")
          local descriptions={}
          for _,entry in pairs(group) do descriptions[#descriptions+1]=P.label(entry)..": "..(entry.summary or entry.label or "") end
          table.sort(descriptions)
          button.tooltip="Slot "..i.." / "..kind..". Hold a filled blueprint to replace this cell, or an empty blueprint to copy this cell into your hand. A straight layout also covers vertical travel. If both layers are stored, copying uses the Layer selector (Follow current layer uses the locomotive's layer, or ground on foot).\n"..table.concat(descriptions,"\n")..(changed and "\nChanged draft: verify and save to keep it. Revert restores this cell from the last save." or n>0 and "\nSaved blueprint; click to overwrite its draft." or "\nEmpty cell. Import the matching orientation; the other cell is not changed.")
          button.enabled=not busy
          cell["railweaver_revert_"..i.."_"..kind].enabled=changed==true and not busy
        end
        local ready,why=P.ready(draft.templates)
        local save=slots["railweaver_save_"..i];save.enabled=ready and not busy
        save.caption=state.verification_job and state.verification_job.slot==i and "Checking..." or "Save"
        save.tooltip=ready and "Verify left/right ground corners from all eight headings, then save this row. The loaded layout changes only when Load is clicked." or why
        local load=slots["railweaver_load_"..i]
        load.enabled=saved~=nil and not busy;load.toggled=state.loaded_profile==i
        local older=load.toggled and saved and state.loaded_revision~=saved.revision
        load.caption=older and "Reload" or load.toggled and "Loaded" or "Load"
        load.tooltip=older and "This slot has a newer save. Click to load it; the train still uses the previous saved copy." or "Load the saved pair and pause construction. Unsaved row edits are retained but are not loaded. Only one slot can be loaded at a time."
      end
    end
    for _,key in ipairs{"signals","poles","roboports","red-wire","green-wire","take-from-inventory"} do
      local checkbox=gui.railweaver_options["railweaver_option_"..key]
      if checkbox then checkbox.state=option(player,key) end
    end
    gui.railweaver_terrain.railweaver_landfill_type.enabled=option(player,"landfill")
    gui.railweaver_terrain["railweaver_option_cliff-explosives"].state=option(player,"cliff-explosives")
  end
  player.set_shortcut_toggled("railweaver-toggle",state.enabled or state.activation_brake~=nil)
end
M.status=status
function M.gui(player)
  if not player or not player.valid then return end
  local state=state_for(player)
  local ready,why=D.ensure(state,player.force)
  if ready==false then state.status="Could not load basic layout: "..why;log("Railweaver: "..state.status) end
  local buttons=mod_gui.get_button_flow(player)
  if not buttons.railweaver_open then
    buttons.add{type="sprite-button",name="railweaver_open",sprite="railweaver-button",tooltip={"railweaver.title"},style=mod_gui.button_style}
  end
  -- The launcher survives configuration changes even when the panel is rebuilt.
  buttons.railweaver_open.sprite="railweaver-button"
  if panel(player) then return end
  local frame=mod_gui.get_frame_flow(player).add{type="frame",name="railweaver_panel",direction="vertical",caption={"railweaver.title"}}
  local row=frame.add{type="flow",name="railweaver_buttons",direction="horizontal"}
  row.add{type="button",name="railweaver_enable",caption={"railweaver.enable"}}
  local slots=frame.add{type="table",name="railweaver_slots",column_count=5}
  for _,caption in ipairs{"Slot / name","Straight","Diagonal","Save","Load"} do slots.add{type="label",caption=caption} end
  for i=1,3 do
    local draft=S.draft(state,i)
    local names=slots.add{type="flow",name="railweaver_name_cell_"..i,direction="horizontal"}
    names.add{type="label",caption=tostring(i)}
    local name=names.add{type="textfield",name="railweaver_name_"..i,text=draft.name,tooltip="Optional name for slot "..i..". Saved with this row after corner verification."};name.style.width=120
    for _,kind in ipairs{"straight","diagonal"} do
      local cell=slots.add{type="flow",name="railweaver_cell_"..i.."_"..kind,direction="horizontal"}
      local button=cell.add{type="button",name="railweaver_import_"..i.."_"..kind,caption="Import..."};button.style.width=140
      local revert=cell.add{type="sprite-button",name="railweaver_revert_"..i.."_"..kind,sprite="utility/reset",tooltip="Revert this "..kind.." cell to its last saved blueprint. If never saved, clear the cell."};revert.style.width=28;revert.style.height=28
    end
    local save=slots.add{type="button",name="railweaver_save_"..i,caption="Save"};save.style.width=90
    local load=slots.add{type="button",name="railweaver_load_"..i,caption="Load"};load.style.width=80
  end
  local row2=frame.add{type="flow",name="railweaver_options",direction="horizontal"}
  for _,entry in ipairs{{"signals","Signals"},{"poles","Poles"},{"roboports","Roboports"},{"red-wire","Red"},{"green-wire","Green"},{"take-from-inventory","Take from inventory"}} do
    row2.add{type="checkbox",name="railweaver_option_"..entry[1],caption=entry[2],tooltip={"mod-setting-description.railweaver-"..entry[1]},state=option(player,entry[1])}
  end
  local row3=frame.add{type="flow",name="railweaver_modes",direction="horizontal"}
  row3.add{type="drop-down",name="railweaver_layer",items={{"string-mod-setting.railweaver-layer-current"},{"string-mod-setting.railweaver-layer-ground"},{"string-mod-setting.railweaver-layer-elevated"}},selected_index=option(player,"layer")=="ground" and 2 or option(player,"layer")=="elevated" and 3 or 1}
  row3.add{type="checkbox",name="railweaver_option_use-grid",caption="Blueprint snap grid",state=option(player,"use-grid")}
  local terrain=frame.add{type="flow",name="railweaver_terrain",direction="horizontal"}
  terrain.add{type="checkbox",name="railweaver_option_landfill",caption={"mod-setting-name.railweaver-landfill"},tooltip={"mod-setting-description.railweaver-landfill"},state=option(player,"landfill")}
  local items,selected={},1
  for index,entry in ipairs(F.types()) do
    items[index]={"","[item="..entry.item.."] ",entry.localised_name}
    if entry.item==option(player,"landfill-item") then selected=index end
  end
  terrain.add{type="drop-down",name="railweaver_landfill_type",items=items,selected_index=#items>0 and selected or 0,tooltip={"mod-setting-description.railweaver-landfill-item"}}
  terrain.add{type="checkbox",name="railweaver_option_cliff-explosives",caption="Cliff explosives",tooltip={"mod-setting-description.railweaver-cliff-explosives"},state=option(player,"cliff-explosives")}
  frame.add{type="checkbox",name="railweaver_option_clear-built",caption="Mine built obstacles",tooltip="Also mine friendly buildings in the construction footprint. Railways, signals, supports, trains and characters are protected. Trees and rocks are always collected; inventory overflow is dropped on the ground.",state=option(player,"clear-built")}
  local spacing=frame.add{type="flow",name="railweaver_spacing",direction="horizontal"}
  spacing.add{type="label",caption="Wagons between signals:"}
  local wagons=spacing.add{type="textfield",name="railweaver_signal_wagons",text=tostring(option(player,"signal-wagons")),numeric=true,allow_decimal=false,allow_negative=false,tooltip="Minimum clearance for this many standard wagons plus one locomotive (7 tiles each). Uses the first legal socket after that distance; corners can increase spacing."};wagons.style.width=60
  status(player,state,state.status)
end
function M.init()
  storage.players=storage.players or {}
  storage.railweaver_geometry=nil;storage.railweaver_terrain_boxes=nil;storage.railweaver_starter_templates=nil;storage.railweaver_max_supply=nil
  for _,player in pairs(game.players) do
    local state=state_for(player)
    if state.activation_brake then release_brake(player,state);state.enabled=false;state.status="Enable request canceled by configuration change" end
    state.templates=state.templates or {};state.stamp_keys=state.stamp_keys or {};state.stamp_order=state.stamp_order or {}
    state.grid_origins=state.grid_origins or {};state.last_stamps=state.last_stamps or {}
    if state.schema_version~=2 then
      state.enabled=false;state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil;state.accessories=nil
      local migrated={}
      for _,old in pairs(state.templates) do
        if old.export then
          local inv=game.create_inventory(1);inv[1].import_stack(old.export)
          local t=B.import(inv[1],{force=player.force});inv.destroy()
          if t then migrated[P.key(t)]=t end
        end
      end
      state.templates=migrated;state.grid_origins={};state.last_stamps={};state.stamp_keys={};state.stamp_order={};state.lane_history=nil;state.lane_jobs=nil;state.schema_version=2
    end
    state.profiles=state.profiles or {};state.selected_profile=state.selected_profile or 1
    state.verification_job=nil
    if state.corner_policy~=1 then
      state.enabled=false;state.corner_job=nil;state.pending_corner=nil;state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil
      state.lane_history=nil;state.lane_jobs=nil;state.corner_policy=1
      state.status="Updated to innermost-lane corners; save the layout to verify it"
    end
    local upgraded={}
    local function upgrade(templates)
      local result={}
      for key,t in pairs(templates or {}) do
        local cached=upgraded[t.export]
        local next_,why
        if cached then next_=copy(cached) else next_,why=B.upgrade(t,player.force) end
        if next_ then next_.automatic=t.automatic;upgraded[t.export]=copy(next_);result[key]=next_
        else result[key]=t;state.status="Stored roboport blueprint needs reimport: "..tostring(why);state.enabled=false end
      end
      return P.normalize(result)
    end
    state.templates=upgrade(state.templates)
    for _,profile in pairs(state.profiles) do profile.templates=upgrade(profile.templates) end
    for _,draft in pairs(state.slot_drafts or {}) do draft.templates=upgrade(draft.templates) end
    if state.roboport_entry_policy~=1 then
      -- Old accessory spans can point back through a junction. Leave their
      -- ghosts as ordinary plans, but do not resume those delivery queues.
      state.enabled=false;state.accessories=nil;state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil
      state.stamp_keys={};state.stamp_order={};state.last_stamps={};state.roboport_entry_policy=1
      state.status="Updated roboport start anchoring; enable at the current rail position"
    end
    if state.roboport_policy~=1 then
      state.enabled=false;state.pending_stamp=nil;state.pending_ghosts=nil;state.request_targets=nil;state.accessories=nil
      state.stamp_keys={};state.stamp_order={};state.last_stamps={};state.roboport_policy=1
    end
    if state.controls_policy~=1 then
      state.enabled=false;state.accessories=nil;state.pending_stamp=nil
      state.stamp_keys={};state.stamp_order={};state.last_stamps={};state.controls_policy=1
      state.status="Updated construction controls; enable when ready (train supplies by default)"
    end
    state.templates=P.normalize(state.templates)
    for _,profile in pairs(state.profiles) do profile.templates=P.normalize(profile.templates) end
    -- Re-evaluate legacy slots after normalization, before rebuilding the GUI.
    if state.slot_policy~=1 then S.init(state) end
    if state.layout_policy~=1 then
      state.enabled=false;state.grid_origins={};state.last_stamps={};state.stamp_keys={};state.stamp_order={}
      state.lane_history=nil;state.lane_jobs=nil;state.accessories=nil;state.layout_policy=1
    end
    if state.build_policy~=1 then
      -- Old queued work may be 24+ tiles away. Release it to ordinary
      -- construction; never resume that work under the new block policy.
      state.enabled=false;state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil
      state.lane_history=nil;state.lane_jobs=nil;state.accessories=nil;state.target_heading=nil
      state.build_policy=1;state.status="Updated to one blueprint block; enable when ready"
    end
    for _,template in pairs(state.templates) do template.lookahead_lengths=nil end
    state.effective_lookahead=nil;state.lookahead_source=nil
    if not P.adopt_saved(state) then
      state.enabled=false
      -- Legacy unsaved work remains available as a draft; never save an
      -- unchecked pair or replace an existing saved slot during migration.
      local present=false
      for _,draft in pairs(state.slot_drafts or {}) do
        local same=next(state.templates)~=nil
        for key,t in pairs(state.templates) do if not draft.templates[key] or draft.templates[key].export~=t.export then same=false end end
        if same then present=true end
      end
      if not present and next(state.templates) then
        for i=1,3 do
          local draft=S.draft(state,i)
          if not next(draft.templates) or not next(draft.changes) then
            draft.templates=copy(state.templates);draft.changes={straight=true,diagonal=true};break
          end
        end
      end
    end
    local old=panel(player);if old then old.destroy() end
    M.gui(player)
  end
end
function M.disable(player,reason)
  if not player or not player.valid then return end
  local state=state_for(player);release_brake(player,state);state.enabled=false
  status(player,state,reason or "Disabled")
end
function M.driving_changed(player)
  if not player then return end
  local train,_,reason=driver_train(player)
  if not train then M.disable(player,Driving.reason(reason)) end
  M.gui(player)
end
function M.toggle(player)
  if not player or not player.valid then return false end
  local state=state_for(player)
  if state.activation_brake then M.disable(player,"Enable request canceled; train remains manual");return false end
  if state.verification_job then player.print("Railweaver: wait for the corner checks to finish before enabling.");return false end
  if state.enabled then M.disable(player);player.print{"railweaver.disabled"};return false end
  if not P.is_loaded(state) then
    N.send(player,{"railweaver.save-required"});status(player,state,"Save and load a layout before enabling");return false
  end
  local train,vehicle,reason=driver_train(player)
  if not train then
    player.print{reason=="remote" and "railweaver.remote-driving-disabled" or reason=="map" and "railweaver.map-view-disabled" or "railweaver.not-driver"}
    status(player,state,Driving.reason(reason));return false
  end
  for index,other in pairs(storage.players) do
    if index~=player.index and (other.enabled or other.activation_brake) then
      local other_player=game.get_player(index)
      if other_player and driver_train(other_player)==train then
        player.print("Railweaver is already controlled by another driver on this train.");return false
      end
    end
  end
  if not train.manual_mode then
    -- Script braking uses the seated driver's native manual controls. Do not
    -- edit speed, records, interrupts or schedule groups to stop an auto train.
    state.enabled=false
    state.activation_brake={train=train,locomotive=vehicle,character=player.character}
    train.manual_mode=true
    if math.abs(train.speed)>0.000001 then
      Driving.set_riding_state(player,{acceleration=defines.riding.acceleration.braking,direction=defines.riding.direction.straight})
      status(player,state,"Stopping train before enabling; construction paused")
      player.print("Railweaver: braking to a stop; construction will enable when stationary.")
      return true
    end
    release_brake(player,state)
  end
  state.enabled=true;state.last_input="straight";state.target_heading=nil;state.last_error=nil
  state.last_signal=nil;state.last_pole_at=nil;state.last_pole=nil
  if state.train_id~=train.id then state.corner_job=nil;state.pending_corner=nil;state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil end
  state.train_id=train.id;state.last_direction=nil
  status(player,state,"Enabled; use A/D through a 45-degree turn, then release")
  player.print{"railweaver.enabled"}
  return true
end
function M.activation_step(player,state)
  local request=state.activation_brake
  if not request then return end
  if not player or not player.valid then state.activation_brake=nil;state.enabled=false;return end
  local train,vehicle=driver_train(player)
  if not request.train.valid or not request.locomotive.valid or train~=request.train or vehicle~=request.locomotive then
    M.disable(player,"Enable request canceled: driver or train changed");return
  end
  if not request.train.manual_mode then M.disable(player,"Enable request canceled: automatic mode selected");return end
  if math.abs(request.train.speed)<=0.000001 then
    release_brake(player,state)
    M.toggle(player)
    return
  end
  Driving.set_riding_state(player,{acceleration=defines.riding.acceleration.braking,direction=defines.riding.direction.straight})
end
function M.import(player)
  local template,err=B.import(player)
  if not template then player.print{"railweaver.import-error",tostring(err)};return nil,err end
  local slot=P.key(template)
  local state=state_for(player)
  release_brake(player,state)
  state.enabled=false
  state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil
  state.corner_job=nil;state.pending_corner=nil;state.verification_job=nil;state.verification_note=nil
  state.templates[slot]=template
  state.loaded_profile=nil;state.loaded_revision=nil;state.loaded_exports=nil
  if template.linear_corridor and not template.diagonal and #(template.tiles or {})==0 then
    for _,heading in ipairs{2} do
      local derived,why=G.diagonal(template,heading,player.force)
      if derived then
        local key=P.key(derived)
        if not state.templates[key] or state.templates[key].automatic then state.templates[key]=derived end
      elseif why then player.print("Railweaver: could not derive diagonal layout: "..why) end
    end
  end
  state.grid_origins[slot]=nil;state.last_stamps[slot]=nil;state.stamp_keys={};state.stamp_order={}
  state.accessories=nil;state.lane_history=nil;state.lane_jobs=nil
  status(player,state,"Imported "..slot.."; enable when ready")
  player.print{"railweaver.imported",slot}
  return template
end
function M.click(event)
  local element=event.element
  if not element or not element.valid or element.get_mod()~="railweaver" then return end
  local player=game.get_player(event.player_index)
  if element.name=="railweaver_open" then
    local frame=panel(player)
    if frame then frame.visible=not frame.visible else M.gui(player) end
  elseif element.name=="railweaver_enable" then M.toggle(player)
  else
    local index,kind=element.name:match("^railweaver_import_(%d)_([a-z]+)$")
    local state=state_for(player)
    if state.verification_job or state.activation_brake then return end
    if index then
      index=tonumber(index);if index<1 or index>3 or (kind~="straight" and kind~="diagonal") then return end
      local cursor=player.cursor_stack
      if cursor and cursor.valid_for_read and cursor.is_blueprint and not cursor.is_blueprint_setup() then
        local group=S.group(S.draft(state,index).templates,kind)
        local layer=option(player,"layer")
        if layer=="current" then
          layer="ground"
          local train,vehicle=driver_train(player)
          if train then
            local direction=defines.rail_direction.front
            for _,loco in pairs(train.locomotives.back_movers) do if loco==vehicle then direction=defines.rail_direction.back end end
            local ending=train.get_rail_end(direction)
            if ending and ending.valid and ending.location.rail_layer==defines.rail_layer.elevated then layer="elevated" end
          end
        end
        local template=group[layer..(kind=="straight" and "-cardinal" or "-diagonal")]
        if not template and count(group)==1 then template=group[next(group)] end
        if not template then player.print("Railweaver: No "..kind.." blueprint in this cell to copy.");return end
        local ok,why=B.copy_to_empty(template,cursor)
        if not ok then player.print("Railweaver: Could not copy blueprint: "..tostring(why)) end
        return
      end
      local template,err=B.import(player)
      if not template then player.print{"railweaver.import-error",tostring(err)};return end
      if S.kind(template)~=kind then
        local why="This cell needs a "..kind.." straight-rail blueprint. Hold the correct orientation; the cell was not changed."
        player.print("Railweaver: "..why);status(player,state,why);return
      end
      S.replace(state,index,template)
      status(player,state,"Slot "..index.." "..kind.." overwritten in draft; Save or revert this cell")
      return
    end
    index,kind=element.name:match("^railweaver_revert_(%d)_([a-z]+)$")
    if index then
      index=tonumber(index);if index<1 or index>3 or (kind~="straight" and kind~="diagonal") then return end
      S.revert(state,index,kind);status(player,state,"Slot "..index.." "..kind.." reverted to its saved copy");return
    end
    index=tonumber(element.name:match("^railweaver_save_(%d)$"))
    if index and index>=1 and index<=3 then
      local draft=S.draft(state,index);draft.name=panel(player).railweaver_slots["railweaver_name_cell_"..index]["railweaver_name_"..index].text
      local ready,why=P.ready(draft.templates)
      if not ready then N.send(player,{"railweaver.not-stored",index,why});status(player,state,why);return end
      state.enabled=false
      state.verification_job={templates=copy(draft.templates),slot=index,name=draft.name,case=0,results={}}
      state.verification_note="testing corners 0/16; saved slot is unchanged until validation passes"
      status(player,state,"Verifying slot "..index.." before saving");return
    end
    index=tonumber(element.name:match("^railweaver_load_(%d)$"))
    if index and index>=1 and index<=3 and state.profiles[index] then
      state.enabled=false;local profile=P.load(state,index)
      state.corner_job=nil;state.pending_corner=nil
      state.verification_note=profile.verification and "saved layout passed 16 native corner checks" or "loaded layout has not passed the current corner checks"
      state.grid_origins={};state.last_stamps={};state.stamp_keys={};state.stamp_order={};state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil;state.lane_history=nil;state.lane_jobs=nil;state.accessories=nil
      state.effective_lookahead=nil;state.lookahead_source=nil;state.target_heading=nil
      status(player,state,"Loaded slot "..index.."; enable when ready")
    end
  end
end
local function changed_option(player,state,key)
  if key=="disable-in-map-view" and Driving.blocked(player) and (state.enabled or state.activation_brake) then
    M.disable(player,Driving.reason(Driving.blocked(player)));return
  end
  state.effective_lookahead=nil;state.lookahead_source=nil
  if key=="landfill" or key=="roboports" or key=="cliff-explosives" then
    state.stamp_keys={};state.stamp_order={};state.last_stamps={}
    if state.pending_stamp then
      state.pending_stamp.opts.include_landfill=option(player,"landfill")
      state.pending_stamp.opts.include_roboports=option(player,"roboports")
    end
    if key=="roboports" then
      for _,group in pairs(state.accessories or {}) do group.roboports=nil end
    end
  end
  status(player,state,state.status)
end
function M.checked(event)
  local e=event.element
  if not e or not e.valid or e.get_mod()~="railweaver" then return end
  local key=e.name:match("^railweaver_option_(.+)$")
  if key then
    local player=game.get_player(event.player_index)
    player.mod_settings["railweaver-"..key]={value=e.state}
    changed_option(player,state_for(player),key)
  end
end
function M.selected(event)
  local e=event.element
  if e and e.valid and e.get_mod()=="railweaver" and e.name=="railweaver_landfill_type" then
    local entry=F.types()[e.selected_index]
    if entry then game.get_player(event.player_index).mod_settings["railweaver-landfill-item"]={value=entry.item} end
    return
  end
  if e and e.valid and e.get_mod()=="railweaver" and e.name=="railweaver_layer" then
    game.get_player(event.player_index).mod_settings["railweaver-layer"]={value=modes[e.selected_index]}
  end
end
function M.text_changed(event)
  local e=event.element
  if e and e.valid and e.get_mod()=="railweaver" then
    local index=tonumber(e.name:match("^railweaver_name_(%d)$"))
    if index and index>=1 and index<=3 then
      local state=state_for(game.get_player(event.player_index))
      if not state.verification_job and not state.activation_brake then S.draft(state,index).name=e.text end
      return
    end
  end
  if e and e.valid and e.get_mod()=="railweaver" and e.name=="railweaver_signal_wagons" then
    local value=tonumber(e.text)
    if value and value>=1 and value<=200 and value==math.floor(value) then game.get_player(event.player_index).mod_settings["railweaver-signal-wagons"]={value=value} end
  end
end
function M.settings_changed(event)
  local key=event.setting and event.setting:match("^railweaver%-(.+)$")
  if event.player_index and key then
    local player=game.get_player(event.player_index)
    if player then changed_option(player,state_for(player),key) end
  end
end

local function remember_stamp(state,key)
  state.stamp_keys[key]=true;state.stamp_order[#state.stamp_order+1]=key
  if #state.stamp_order>512 then local old=table.remove(state.stamp_order,1);state.stamp_keys[old]=nil end
end
local function connect(ctx,state,entities,player)
  local poles={}
  for _,entity in pairs(entities or {}) do if entity.valid and entity.type=="electric-pole" then poles[#poles+1]=entity end end
  if #poles>0 then
    E.connect(ctx,state,poles)
    return
  end
end
local function finish_stamp(ctx,state)
  local pending=state.pending_stamp
  if not pending or not pending.rail.valid or pending.surface~=ctx.surface.index then return end
  pending.opts.include_landfill=option(ctx.player,"landfill")
  pending.opts.include_roboports=option(ctx.player,"roboports")
  pending.opts.auto_supports=pending.template.anchor.type=="elevated-straight-rail" and option(ctx.player,"supports") and (not pending.template.snap or not option(ctx.player,"use-grid"))
  local inspection=B.inspect(pending.template,ctx.surface,ctx.force,pending.plan,pending.opts)
  if not inspection.complete then
    local defs={}
    for _,source in ipairs(pending.template.entities) do
      local kind=prototypes.entity[source.name].type
      if not (kind=="rail-support" and pending.opts.auto_supports) and kind~="electric-pole" and kind~="rail-signal" and kind~="rail-chain-signal" and not (kind=="roboport" and (not pending.template.snap or not option(ctx.player,"roboports"))) then
        local p=B.rotate(source.position,pending.plan.rotation)
        defs[#defs+1]={name=source.name,quality=source.quality,position={x=pending.plan.origin.x+p.x,y=pending.plan.origin.y+p.y},direction=((source.direction or 0)+pending.plan.rotation)%16}
      end
    end
    C.prepare_block(ctx,defs)
    if pending.opts.auto_supports then
      local rails={};for _,def in ipairs(defs)do if prototypes.entity[def.name].type=="elevated-straight-rail"then rails[#rails+1]=def end end
      local supported=LayoutSupports.build(ctx,pending.template,pending.plan,rails)
      if not supported.ok then state.extra_note=supported.error;return end
    end
    local result=B.apply(pending.template,ctx.surface,ctx.force,pending.rail,pending.plan.heading,pending.opts)
    if result then
      state.pending_ghosts=state.pending_ghosts or {}
      local seen={};for _,g in pairs(state.pending_ghosts) do if g.valid then seen[g]=true end end
      for _,g in pairs(result.ghosts) do if g.valid and not seen[g] then seen[g]=true;state.pending_ghosts[#state.pending_ghosts+1]=g end end
      inspection=B.inspect(pending.template,ctx.surface,ctx.force,pending.plan,pending.opts)
    end
  end
  if inspection.complete and #inspection.ghosts==0 then
    H.accept(ctx,state,pending.template,pending.plan,inspection.entity_map)
    E.place(ctx,state,pending.template,pending.plan,inspection.entity_map)
    state.pending_stamp=nil;state.template_note=nil
  end
end
local function revive_pending(ctx,state,player)
  local requests={}
  for _,entity in ipairs(state.request_targets or {}) do
    if entity.valid and entity.item_request_proxy and entity.item_request_proxy.valid then
      if entity.type~="roboport" or option(player,"roboports") then C.fill_requests(ctx,entity.item_request_proxy) end
      if entity.item_request_proxy and entity.item_request_proxy.valid then requests[#requests+1]=entity end
    end
  end
  state.request_targets=#requests>0 and requests or nil
  local remaining,paused,seen={},{},{}
  local ports=option(player,"roboports")
  local function queue(ghost)
    if not ghost.valid or seen[ghost] then return end
    seen[ghost]=true
    if ghost.type=="entity-ghost" and ghost.ghost_type=="roboport" and not ports then
      paused[#paused+1]=ghost
    elseif not (ghost.type=="tile-ghost" and F.is_fill(ghost.ghost_name) and not option(player,"landfill")) then
      remaining[#remaining+1]=ghost
    end
  end
  for _,ghost in pairs(state.pending_ghosts or {}) do queue(ghost) end
  for _,ghost in pairs(state.paused_roboport_ghosts or {}) do queue(ghost) end
  state.paused_roboport_ghosts=#paused>0 and paused or nil
  if #remaining==0 then state.pending_ghosts=nil;finish_stamp(ctx,state);return end
  -- Signal ghosts do not expose LuaEntity.rail_layer. Preserve that metadata
  -- from the imported layout so elevated signals never trigger ground filling.
  local pending=state.pending_stamp
  if pending then
    local layers={}
    local function key(name,point,direction)
      return name..":"..math.floor(point.x*256+0.5)..":"..math.floor(point.y*256+0.5)..":"..direction
    end
    for _,source in ipairs(pending.template.entities) do
      local kind=prototypes.entity[source.name].type
      if kind=="rail-signal" or kind=="rail-chain-signal" then
        local offset=B.rotate(source.position,pending.plan.rotation)
        local point={x=pending.plan.origin.x+offset.x,y=pending.plan.origin.y+offset.y}
        layers[key(source.name,point,((source.direction or 0)+pending.plan.rotation)%16)]=source.rail_layer=="elevated" and defines.rail_layer.elevated or defines.rail_layer.ground
      end
    end
    ctx.ghost_rail_layers=ctx.ghost_rail_layers or {}
    for _,ghost in ipairs(remaining) do
      if ghost.type=="entity-ghost" then ctx.ghost_rail_layers[ghost.unit_number]=layers[key(ghost.ghost_name,ghost.position,ghost.direction)] or ctx.ghost_rail_layers[ghost.unit_number] end
    end
  end
  local result=C.revive_ghosts(ctx,remaining,{limit=128})
  connect(ctx,state,result and result.entities,player)
  for _,entity in ipairs(result and result.entities or {}) do
    if entity.valid and entity.item_request_proxy and entity.item_request_proxy.valid then requests[#requests+1]=entity end
  end
  state.request_targets=#requests>0 and requests or nil
  local still={};for _,ghost in pairs(remaining) do if ghost.valid then still[#still+1]=ghost end end
  state.pending_ghosts=#still>0 and still or nil
  if not state.pending_ghosts then finish_stamp(ctx,state) end
end
local function template_for(state,rail,end_)
  local layer=end_.location.rail_layer==defines.rail_layer.elevated and "elevated" or "ground"
  local kind=end_.location.direction%4==0 and "cardinal" or "diagonal"
  if rail.type:find("curved") or rail.type:find("half%-diagonal") or rail.type=="rail-ramp" then
    for _,template in pairs(state.templates) do
      local rotation=(end_.location.direction-template.heading)%16
      if template.layer==layer and template.anchor.name==rail.name and rotation%4==0 and (template.anchor.direction+rotation)%16==rail.direction then return template,B.select_slot(template) end
    end
    return nil
  end
  if end_.location.direction%2~=0 then return nil end
  local key=layer.."-"..kind
  if state.templates[key] then return state.templates[key],key end
  for k,t in pairs(state.templates) do if t.layer==layer and t.slot==layer.."-"..kind then return t,k end end
  return nil
end
function M.lookahead(player,end_)
  local state=state_for(player)
  local function next_piece(reason) return 2,{source=reason,single_piece=true} end
  if not option(player,"blueprints") then return next_piece("layouts disabled") end
  local current=end_ and template_for(state,end_.rail,end_)
  local heading=state.target_heading or (end_ and end_.location.direction) or 0
  local selected_layer=option(player,"layer")
  local layer=selected_layer=="current" and (end_ and end_.location.rail_layer==defines.rail_layer.elevated and "elevated" or "ground") or selected_layer
  local upcoming=heading%2==0 and state.templates[layer..(heading%4==0 and "-cardinal" or "-diagonal")] or nil
  if not end_ and not upcoming then
    local keys={};for k in pairs(state.templates) do keys[#keys+1]=k end;table.sort(keys)
    for _,k in ipairs(keys) do if not state.templates[k].automatic then upcoming=state.templates[k];break end end
    upcoming=upcoming or (#keys>0 and state.templates[keys[1]])
  end
  local amount,info=A.measure(current or upcoming,option(player,"use-grid"))
  if not amount then return next_piece(count(state.templates)>0 and "no matching layout" or "no imported layout") end
  if info.capped then info.source=info.source.."; 512-tile work limit" end
  return amount,info
end
function M.preview(player)
  local train,vehicle=driver_train(player)
  if train and train.valid then
    local direction=defines.rail_direction.front
    for _,loco in pairs(train.locomotives.back_movers) do if loco==vehicle then direction=defines.rail_direction.back end end
    local ending=train.get_rail_end(direction)
    if ending and ending.valid then return M.lookahead(player,ending) end
  end
  return M.lookahead(player)
end
local function stamp(ctx,state,player,rail,end_)
  if not option(player,"blueprints") then return false end
  local template,slot=template_for(state,rail,end_)
  if not template then return count(state.templates)>0 end
  local rowplan=B.placement(template,rail,end_.location.direction,{use_grid=false,managed=true,include_roboports=option(player,"roboports")})
  local auto_supports=template.anchor.type=="elevated-straight-rail" and option(player,"supports") and (not template.snap or not option(player,"use-grid"))
  if rowplan and template.linear_corridor and (not auto_supports or not template.snap) and (auto_supports or #(template.managed_supports or {})==0) then
    local key=ctx.surface.index..":"..ctx.force.index..":row:"..slot..":"..rowplan.key
    if not state.stamp_keys[key] then
      local definitions={};local refs={};local map={}
      for _,lane in ipairs(template.lanes) do
        if math.abs(lane.offset)<0.01 then map[lane.source.entity_number]=rail
        else
          local source=lane.source;local p=B.rotate(source.position,rowplan.rotation)
          local def={name=source.name,quality=source.quality,position={x=rowplan.origin.x+p.x,y=rowplan.origin.y+p.y},direction=((source.direction or 0)+rowplan.rotation)%16}
          definitions[#definitions+1]=def;refs[#refs+1]=source.entity_number
        end
      end
      local result=auto_supports and LayoutSupports.build(ctx,template,rowplan,definitions) or C.build_batch(ctx,definitions)
      if not result.ok then state.extra_note=result.error;return true,false end
      for i,def in ipairs(definitions) do map[refs[i]]=C.find_existing(ctx,def) end
      H.accept(ctx,state,template,rowplan,map)
      E.place(ctx,state,template,rowplan,map)
      remember_stamp(state,key)
    end
    if #(template.tiles or {})==0 then return true,true end
  end
  if state.pending_stamp then return true,false end
  local opts={use_grid=option(player,"use-grid"),grid_origin=state.grid_origins[slot],include_landfill=option(player,"landfill"),include_roboports=option(player,"roboports"),managed=true,auto_supports=auto_supports}
  local placement,err=B.placement(template,rail,end_.location.direction,opts)
  if not placement then state.template_note=tostring(err);return true,true end
  local key=ctx.surface.index..":"..ctx.force.index..":"..slot..":"..placement.key
  -- Select the first aligned block ahead of this train position, even when
  -- it is already built. Otherwise an overlapping snap grid stamps the next
  -- copy on every stationary tick until the whole larger window is filled.
  if ctx.blueprint_block and ctx.blueprint_block~=key then return true,true end
  ctx.blueprint_block=key
  if state.stamp_keys[key] then return true end
  local last=state.last_stamps[slot]
  if not template.snap or not opts.use_grid then
    -- Columns and staggered lanes can enlarge the footprint without adding
    -- rail length. Repeating by that footprint would leave elevated rail gaps.
    local repeat_distance=template.layer=="elevated" and template.rail_length or A.measure(template,false)
    if last and distance(last,rail.position)<math.max(2,repeat_distance or template.repeat_distance or 16)-0.1 then return true end
  end
  if auto_supports then
    local definitions={}
    for _,source in ipairs(template.entities)do
      if prototypes.entity[source.name].type=="elevated-straight-rail"then
        local p=B.rotate(source.position,placement.rotation)
        definitions[#definitions+1]={name=source.name,quality=source.quality,position={x=placement.origin.x+p.x,y=placement.origin.y+p.y},direction=((source.direction or 0)+placement.rotation)%16}
      end
    end
    local supported=LayoutSupports.build(ctx,template,placement,definitions)
    if not supported.ok then state.extra_note=supported.error;return true,false end
  end
  local result,apply_error=B.apply(template,ctx.surface,ctx.force,rail,end_.location.direction,opts)
  if not result then state.template_note=tostring(apply_error);return true end
  if result.complete then remember_stamp(state,key) end
  state.grid_origins[slot]=result.grid_origin or placement.grid_origin or state.grid_origins[slot]
  if result.complete then state.last_stamps[slot]={x=rail.position.x,y=rail.position.y} end
  state.pending_ghosts=result.ghosts
  state.pending_stamp={template=template,plan=result,rail=rail,surface=ctx.surface.index,opts=opts}
  state.template_note=result.complete and nil or (tostring(result.missing).." blueprint positions blocked; will retry")
  revive_pending(ctx,state,player)
  return true
end
local function extras(ctx,state,player,rail,end_)
  if state.corner_job then return true end
  local handled,ready=stamp(ctx,state,player,rail,end_)
  if handled then return ready~=false end
  local location=end_.location
  local name=option(player,"pole");local prototype=prototypes.entity[name]
  if not prototype or prototype.type~="electric-pole" then state.extra_note="Invalid pole prototype: "..name;return true end
  local angle=location.direction*math.pi/8
  local pole={name=name,position={x=location.position.x+math.cos(angle)*5,y=location.position.y+math.sin(angle)*5}}
  local t={signature="default:"..location.rail_layer..":"..name,managed_poles={pole},lanes={{offset=0,travel=1,source={entity_number=1}}}}
  E.place(ctx,state,t,{origin={x=0,y=0},rotation=0,heading=location.direction},{[1]=rail})
  return true
end
local function steering_to(end_,target)
  if not target then return "straight" end
  local difference=delta(end_.location.direction,target)
  if difference==0 then return "straight" end
  return difference<0 and "left" or "right"
end
function M.process(player)
  local state=state_for(player)
  if not state.enabled then return end
  if not P.is_loaded(state) then
    M.disable(player,"Save and load a layout before enabling");N.send(player,{"railweaver.save-required"});return
  end
  local train,vehicle=driver_train(player)
  if not train or not train.valid then local _,_,reason=driver_train(player);M.disable(player,Driving.reason(reason));return end
  if not train.manual_mode then M.disable(player,"Disabled: train switched to automatic mode");return end
  local forward_sign=1
  for _,loco in pairs(train.locomotives.back_movers) do if loco==vehicle then forward_sign=-1 end end
  local driving=Driving.riding_state(player)
  local reverse_input=forward_sign==1 and driving.acceleration==defines.riding.acceleration.reversing
    or forward_sign==-1 and driving.acceleration==defines.riding.acceleration.accelerating
  if train.speed*forward_sign< -0.00001 or reverse_input then
    status(player,state,"Reversing: construction paused");return
  end
  local riding=train.riding_state
  local direction=forward_sign==1 and defines.rail_direction.front or defines.rail_direction.back
  if state.train_id~=train.id or state.last_direction~=direction then
    if state.train_id~=train.id then state.corner_job=nil;state.pending_corner=nil;state.pending_ghosts=nil;state.paused_roboport_ghosts=nil;state.pending_stamp=nil;state.request_targets=nil;state.ghost_rail_layers={} end
    state.target_heading=nil;state.last_input="straight";state.last_signal=nil;state.last_pole_at=nil;state.last_pole=nil;state.previous_pole_candidate=nil
    state.lane_history=nil;state.lane_jobs=nil;state.accessories=nil
    state.train_id=train.id;state.last_direction=direction
  end
  local end_=train.get_rail_end(direction)
  if not end_ or not end_.valid then status(player,state,"No rail under the leading train end");return end
  local input=riding.direction==defines.riding.direction.left and "left" or riding.direction==defines.riding.direction.right and "right" or "straight"
  if input~="straight" and input~=state.last_input then
    if not state.corner_job then
      local heading=(math.floor(end_.location.direction/2+0.5)*2+(input=="left" and -2 or 2))%16
      if state.pending_corner and state.pending_corner.plan.target~=heading then state.pending_corner=nil;state.pending_ghosts=nil end
      state.target_heading=heading
    end
  end
  state.last_input=input
  local layer=option(player,"layer")
  local target_layer=layer=="ground" and defines.rail_layer.ground or layer=="elevated" and defines.rail_layer.elevated or end_.location.rail_layer
  if target_layer==defines.rail_layer.elevated and not prototypes.entity["rail-support"] then status(player,state,"Elevated Rails is not enabled");return end
  state.ghost_rail_layers=state.ghost_rail_layers or {}
  local ctx={player=player,train=train,surface=vehicle.surface,position=vehicle.position,force=player.force,clear_built=option(player,"clear-built"),cliff_explosives=option(player,"cliff-explosives"),include_player=option(player,"take-from-inventory"),ghost_rail_layers=state.ghost_rail_layers}
  ctx.notify=function(key,message)
    state.notifications=state.notifications or {}
    local last=state.notifications[key]
    if not last or game.tick-last>=600 then state.notifications[key]=game.tick;state.notification_count=(state.notification_count or 0)+1;state.last_notification=message;player.print("Railweaver: "..message);log("Railweaver notification: "..message) end
  end
  ctx.on_ghost=function(ghost,def)
    state.pending_ghosts=state.pending_ghosts or {}
    for _,g in pairs(state.pending_ghosts) do if g==ghost then return end end
    state.pending_ghosts[#state.pending_ghosts+1]=ghost
    if def.rail_layer then ctx.ghost_rail_layers=ctx.ghost_rail_layers or {};ctx.ghost_rail_layers[ghost.unit_number]=def.rail_layer end
  end
  if option(player,"landfill") then ctx.landfill_item=option(player,"landfill-item");ctx.prepare_terrain=F.fill end
  state.extra_note=nil
  revive_pending(ctx,state,player)
  local job=state.corner_job
  if job then
    local last=job.path[#job.path]
    if not last or not last.valid or job.surface~=ctx.surface.index then state.corner_job=nil;status(player,state,"Corner route is no longer valid; re-enable on a straight track");state.enabled=false;return end
    local a=job.target*math.pi/8;local dx,dy=end_.rail.position.x-last.position.x,end_.rail.position.y-last.position.y
    if end_.rail==last or end_.location.direction==job.target and dx*math.sin(a)-dy*math.cos(a)>=-0.01 and math.abs(dx*math.cos(a)+dy*math.sin(a))<0.01 then
      state.corner_job=nil;state.target_heading=nil;state.lane_history=nil;state.lane_jobs=nil;state.lane_note=nil
      job=nil
    end
  end
  local straight=end_.rail.type=="straight-rail" or end_.rail.type=="elevated-straight-rail"
  local wants_corner=option(player,"blueprints") and count(state.templates)>0 and target_layer==end_.location.rail_layer and state.target_heading and straight and math.abs(delta(end_.location.direction,state.target_heading))==2
  if not job and (state.pending_corner or wants_corner) then
    local plan,why
    if state.pending_corner and state.pending_corner.surface==ctx.surface.index then plan=state.pending_corner.plan
    else plan,why=K.plan(state.templates,end_.rail,end_.location.direction,state.target_heading,ctx.force,{supports=option(player,"supports"),can_prepare=function(def)
      if C.find_existing(ctx,def) or ctx.surface.can_place_entity{name=def.name,position=def.position,direction=def.direction,force=ctx.force,build_check_type=defines.build_check_type.ghost_revive} then return true,false end
      return Clearing.preparable(ctx,def)
    end}) end
    if not plan then ctx.notify("corner-plan","Cannot build this corner: "..tostring(why));status(player,state,"Corner needs review: "..tostring(why));return end
    local result=C.build_batch(ctx,plan.definitions,{preserve_order=true})
    if not result.ok then
      state.pending_corner={plan=plan,surface=ctx.surface.index};state.last_error=result.error;train.speed=0;status(player,state,"Waiting for complete corner: "..tostring(result.error));return
    end
    local paths,error_=K.check(ctx,plan)
    if not paths then C.rollback_result(ctx,result);state.enabled=false;ctx.notify("corner-verification","Construction stopped: corner verification failed: "..tostring(error_));status(player,state,"Corner verification failed: "..tostring(error_));return end
    if plan.layer=="elevated" then
      local placement=B.placement(plan.new,plan.exit,plan.target,{use_grid=false,managed=true,include_roboports=option(player,"roboports")})
      if placement then
        local inspection=B.inspect(plan.new,ctx.surface,ctx.force,placement,{managed=true,include_roboports=option(player,"roboports"),include_landfill=option(player,"landfill")})
        if inspection.complete and #inspection.ghosts==0 and (not plan.new.snap or not option(player,"use-grid")) then
          state.last_stamps[plan.new.slot]={x=plan.exit.x,y=plan.exit.y}
        end
      end
    end
    local path=paths[plan.driving_lane];local indices={}
    for i,rail in ipairs(path) do indices[rail.unit_number]=i end
    job={path=path,indices=indices,target=plan.target,heading=plan.heading,surface=ctx.surface.index,inner_lane=plan.inner_lane}
    state.pending_corner=nil;state.corner_job=job;state.corners_built=(state.corners_built or 0)+1;state.last_corner={inner_lane=plan.inner_lane,entry=plan.entry,exit=plan.exit,inner_start=plan.inner_start,inner_exit=plan.inner_exit,target=plan.target}
    state.lane_history=nil;state.lane_jobs=nil;state.lane_note=nil
  end
  local origin=end_.location.position
  local lookahead,lookahead_info=M.lookahead(player,end_)
  state.effective_lookahead=lookahead;state.lookahead_source=lookahead_info.source;state.requested_lookahead=lookahead_info.requested
  local visited=0
  local built=0
  for iteration=1,4096 do
    -- Freeze this cycle's unit. Crossing into a different orientation must
    -- not silently expand the budget to another blueprint or a manual value.
    if (lookahead_info.single_piece and visited>=1) or (not lookahead_info.single_piece and distance(origin,end_.location.position)>=lookahead-0.001) or built>=32 then break end
    local desired_layer=layer=="current" and end_.location.rail_layer or target_layer
    local steer=steering_to(end_,state.target_heading)
    -- Keep a cardinal approach while waiting for ramp clearance. Turning to
    -- a diagonal first would make the requested ramp impossible indefinitely.
    if desired_layer~=end_.location.rail_layer and end_.location.direction%4==0 then steer="straight" end
    local connection=defines.rail_connection_direction[steer]
    local next_=end_.make_copy()
    local advanced
    if job then
      local index=job.indices[end_.rail.unit_number]
      if index and index<#job.path then advanced=R.advance(end_,job.path[index+1])
      elseif index==#job.path then break
      else
        local approach=end_.make_copy()
        if approach.move_forward(defines.rail_connection_direction.straight) then advanced=approach end
      end
      if not advanced then status(player,state,"Waiting on the verified corner approach");return end
    end
    if advanced or next_.move_forward(connection) then
      if advanced then next_=advanced end
      end_=next_;visited=visited+1;if not extras(ctx,state,player,end_.rail,end_) then status(player,state,"Waiting: "..tostring(state.extra_note or "blueprint construction"));return end
    else
      -- Automatic horizons can extend beyond the locomotive's generated area.
      -- Queue only the next local patch and resume on a later work cycle; never
      -- force synchronous generation of the entire blueprint horizon.
      local position=end_.location.position
      local cx,cy=math.floor(position.x/32),math.floor(position.y/32)
      local ready=true
      for x=cx-1,cx+1 do for y=cy-1,cy+1 do
        if not ctx.surface.is_chunk_generated({x,y}) then ready=false end
      end end
      if not ready then
        ctx.surface.request_to_generate_chunks(position,1)
        status(player,state,"Waiting for terrain generation");return
      end
      local extension,choose_error=R.choose(end_,"rail",steer,desired_layer)
      if not extension then status(player,state,"Waiting: "..tostring(choose_error));return end
      local result=C.build_batch(ctx,{extension})
      local forward={extension}
      if not result.ok and option(player,"supports") and (end_.location.rail_layer==defines.rail_layer.elevated or extension.goal.rail_layer==defines.rail_layer.elevated) then
        local span_heading=state.target_heading
        if desired_layer~=end_.location.rail_layer then span_heading=nil end
        local span,span_error=R.plan_span(end_,"rail",steer,desired_layer,{target_heading=span_heading,max_distance=32,can_prepare=function(def)return Clearing.preparable(ctx,def)end})
        if span then
          local definitions={span.support}
          if span.build_order then for _,rail in ipairs(span.build_order)do definitions[#definitions+1]=rail end
          else for i=#span.rails,1,-1 do definitions[#definitions+1]=span.rails[i] end end
          result=C.build_batch(ctx,definitions,{preserve_order=true})
          if result.ok then state.support_spans=(state.support_spans or 0)+1;state.last_support_span=span.length end
          forward=span.rails
        else result.error=tostring(span_error) end
      end
      if not result.ok then
        state.last_error=result.error
        if not tostring(result.error):find("Missing",1,true) then ctx.notify("blocked-construction","Construction paused: "..tostring(result.error)) end
        if distance(origin,end_.location.position)<12 and math.abs(train.speed)>0 then train.speed=0 end
        status(player,state,"Waiting: "..tostring(result.error));return
      end
      for _,definition in ipairs(forward) do
        local entity=C.find_existing(ctx,definition)
        if not entity then status(player,state,"Built rail not found; paused");state.enabled=false;return end
        local advanced,advance_error=R.advance(end_,entity)
        if not advanced then status(player,state,"Rail connection failed: "..tostring(advance_error));state.enabled=false;return end
        end_=advanced;visited=visited+1;built=built+1;if not extras(ctx,state,player,entity,end_) then status(player,state,"Waiting: "..tostring(state.extra_note or "blueprint construction"));return end
      end
    end
  end
  state.last_error=nil;state.built=(state.built or 0)+built
  if layer~="current" and end_.location.rail_layer~=target_layer and end_.location.direction%4~=0 then state.extra_note="Ramp needs a cardinal heading; turn toward N/E/S/W" end
  local note=state.pending_ghosts and ("; "..#state.pending_ghosts.." blueprint ghosts awaiting items/placement") or state.request_targets and ("; "..#state.request_targets.." buildings awaiting requested items") or state.lane_note and ("; "..state.lane_note) or state.extra_note and ("; "..tostring(state.extra_note)) or state.template_note and ("; "..state.template_note) or ""
  if state.paused_roboport_ghosts then note=note.."; "..#state.paused_roboport_ghosts.." roboport ghosts paused" end
  if state.corner_job then note="; corner from innermost lane "..state.corner_job.inner_lane.." to its straight exit" end
  status(player,state,"Laying "..(end_.location.rail_layer==defines.rail_layer.elevated and "elevated" or "ground").." rails"..note)
end
function M.tick()
  for index,state in pairs(storage.players or {}) do
    if state.verification_job then
      local player=game.get_player(index)
      if not player then state.verification_job=nil
      else
        local called,done,valid,note=pcall(V.step,state.verification_job,player.force)
        if not called then note=tostring(done);done=true;valid=false end
        state.verification_note=note
        if done then
          local job=state.verification_job;state.verification_job=nil
          if valid then
            local stored,ok,why=pcall(P.store,state,job.slot,job.templates,job.name)
            if not stored then why=tostring(ok);ok=false end
            if ok then
              S.saved(state,job.slot)
              local frame=panel(player);if frame then frame.railweaver_slots["railweaver_name_cell_"..job.slot]["railweaver_name_"..job.slot].text=state.profiles[job.slot].name end
              state.profiles[job.slot].verification={cases=#job.results,results=job.results,method="inner-lane-v2"}
              N.send(player,{"railweaver.stored",job.slot,state.profiles[job.slot].name})
            else
              state.verification_note=why;valid=false;N.send(player,{"railweaver.not-stored",job.slot,tostring(why)})
            end
          else N.send(player,{"railweaver.not-stored",job.slot,tostring(note)}) end
        end
        status(player,state,state.verification_job and "Verifying corners before saving" or valid and "Corner verification finished" or "Corner verification failed; saved slot unchanged")
      end
    end
    if state.activation_brake then
      local player=game.get_player(index)
      local ok,err=pcall(M.activation_step,player,state)
      if not ok then
        release_brake(player,state);state.enabled=false;state.last_error=tostring(err)
        log("Railweaver activation error: "..tostring(err))
        if player and player.valid then player.print("Railweaver: Enable request canceled: "..tostring(err));status(player,state,"Enable request canceled: "..tostring(err)) end
      end
    end
    if state.enabled then
      local player=game.get_player(index)
      if not player or not player.valid then state.enabled=false
      else
        local ok,err=pcall(M.process,player)
        if not ok then
          state.enabled=false;state.last_error=tostring(err)
          log("Railweaver error: "..tostring(err));player.print("Railweaver stopped: "..tostring(err));status(player,state,"Paused after error: "..tostring(err))
        end
      end
    end
  end
end
return M
