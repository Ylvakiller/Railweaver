local P={}
local copy=require("util").table.deepcopy
function P.key(template) return template.slot end
function P.label(template)
  local kind=template.anchor.type
  if kind=="straight-rail" or kind=="elevated-straight-rail" then
    return (template.layer=="elevated" and "Elevated " or "")..(template.diagonal and "Diagonal" or "Straight")..(template.automatic and " (automatic)" or "")
  end
  return template.slot
end
function P.describe(template)
  local forward,opposite,unknown=0,0,0
  for _,lane in ipairs(template.lanes or {}) do
    if lane.travel==1 then forward=forward+1 elseif lane.travel==-1 then opposite=opposite+1 else unknown=unknown+1 end
  end
  local poles={};for _,p in ipairs(template.managed_poles or {}) do poles[p.name]=true end
  local names={};for name in pairs(poles) do names[#names+1]=name end;table.sort(names)
  local pole=#names>0 and table.concat(names,", ") or "no poles"
  local tracks=unknown==0 and (forward.." + "..opposite.." directional") or (#(template.lanes or {}).." tracks; some directions unknown")
  local rht=true;local seen_forward=false
  for _,lane in ipairs(template.lanes or {}) do
    if lane.travel==1 then seen_forward=true elseif lane.travel~=-1 or seen_forward then rht=false end
  end
  template.summary=tracks..(rht and opposite>0 and " RHT" or "").." / "..pole.." / driving track "..(template.driving_lane or "?")
  local signature={}
  for _,lane in ipairs(template.lanes or {}) do
    -- Diagonal layouts may legitimately use different spacing and stagger.
    -- Compatibility is lane order/direction/type; native corner verification
    -- checks whether their actual geometry can be connected.
    signature[#signature+1]=lane.name..":"..lane.travel..":"..(lane.quality or "normal")
  end
  signature[#signature+1]="poles:"..pole
  local ports={}
  for _,e in ipairs(template.entities or {}) do if prototypes.entity[e.name] and prototypes.entity[e.name].type=="roboport" then ports[#ports+1]=e.name..":"..(e.quality or "normal") end end
  table.sort(ports)
  if #ports>0 then
    signature[#signature+1]="roboports:"..table.concat(ports,",")
    template.summary=template.summary.." / "..#ports..(template.snap and " snapped roboport(s)" or " spaced roboport(s)")
  end
  template.signature=table.concat(signature,";")
  return template.summary
end
function P.normalize(templates)
  local result,keys={},{}
  for k in pairs(templates or {}) do keys[#keys+1]=k end;table.sort(keys)
  for _,k in ipairs(keys) do
    local t=templates[k];P.describe(t);local key=P.key(t)
    if not result[key] or result[key].automatic and not t.automatic then result[key]=t end
  end
  return result
end
function P.ready(templates)
  local pairs_={}
  for _,t in pairs(templates) do
    if t.anchor.type=="straight-rail" or t.anchor.type=="elevated-straight-rail" then
      local group=pairs_[t.layer] or {};pairs_[t.layer]=group;group[t.diagonal and "diagonal" or "horizontal"]=t
    end
  end
  local summaries={}
  for _,layer in ipairs{"ground","elevated"} do
    local group=pairs_[layer]
    if group then
      if not group.horizontal or not group.diagonal then return false,"Import matching horizontal and diagonal blueprints for "..layer.." rails before saving" end
      if group.horizontal.signature~=group.diagonal.signature then return false,"Straight and diagonal track directions or accessory types do not match" end
      summaries[#summaries+1]=group.horizontal.summary
    end
  end
  if #summaries>0 then return true,table.concat(summaries," / ") end
  return false,"Import matching horizontal and diagonal blueprints before saving"
end
function P.store(state,index,templates,name)
  templates=P.normalize(templates)
  local ready,why=P.ready(templates);if not ready then return false,why end
  state.profiles=state.profiles or {}
  local previous=state.profiles[index]
  state.profiles[index]={name=name and name~="" and name or "Layout "..index,templates=copy(templates),summary=why,revision=(previous and previous.revision or 0)+1}
  return true,why
end
function P.save(state,index,name)
  state.templates=P.normalize(state.templates)
  local ok,why=P.store(state,index,state.templates,name)
  if ok then state.selected_profile=index end
  return ok,why
end
-- A loaded copy can be an older saved revision until Reload is clicked.
-- Remember its exports so editing/importing active templates cannot bypass Save.
local function exports(templates)
  local result={};for key,t in pairs(templates or {}) do result[key]=t.export end;return result
end
local function matches(templates,expected)
  local any=false
  for key,t in pairs(templates or {}) do any=true;if t.export~=expected[key] then return false end end
  for key in pairs(expected) do if not templates[key] then return false end end
  return any
end
function P.is_loaded(state)
  local profile=state.profiles and state.profiles[state.loaded_profile]
  if not profile or not state.loaded_revision or not state.loaded_exports then return false end
  return matches(state.templates or {},state.loaded_exports)
end
function P.adopt_saved(state)
  if P.is_loaded(state) then return true end
  local profile=state.profiles and state.profiles[state.loaded_profile]
  if not state.loaded_exports and profile and state.loaded_revision and state.loaded_revision<=(profile.revision or 1) and next(state.templates or {}) then
    -- These fields were only set by Load in older releases. Preserve that
    -- saved revision even when its slot has since been saved again.
    state.loaded_exports=exports(state.templates);return true
  end
  local order={state.selected_profile or 1}
  for i=1,3 do if i~=order[1] then order[#order+1]=i end end
  for _,index in ipairs(order) do
    local entry=state.profiles and state.profiles[index]
    if entry and matches(state.templates or {},exports(entry.templates)) then
      state.loaded_profile=index;state.loaded_revision=entry.revision or 1;state.loaded_exports=exports(state.templates);return true
    end
  end
  state.loaded_profile=nil;state.loaded_revision=nil;state.loaded_exports=nil
  return false
end
function P.load(state,index)
  state.selected_profile=index
  local profile=state.profiles and state.profiles[index]
  if profile then profile.templates=P.normalize(profile.templates) end
  state.templates=profile and copy(profile.templates) or {}
  state.loaded_profile=profile and index or nil
  state.loaded_revision=profile and (profile.revision or 1) or nil
  state.loaded_exports=profile and exports(state.templates) or nil
  return profile
end
return P
