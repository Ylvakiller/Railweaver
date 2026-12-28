-- Editing a slot never changes the layout being used by the train.
local S={}
local copy=require("util").table.deepcopy
function S.kind(template)
  local kind=template.anchor.type
  if kind~="straight-rail" and kind~="elevated-straight-rail" then return nil end
  return template.diagonal and "diagonal" or "straight"
end
function S.group(templates,kind)
  local result={}
  for key,t in pairs(templates or {}) do if S.kind(t)==kind then result[key]=t end end
  return result
end
local function same(a,b)
  for key,t in pairs(a or {}) do
    local other=b and b[key]
    if not other or t.export~=other.export or t.automatic~=other.automatic then return false end
  end
  for key in pairs(b or {}) do if not a or not a[key] then return false end end
  return true
end
function S.init(state)
  if state.slot_policy==1 then return end
  state.slot_drafts={}
  state.loaded_profile=nil;state.loaded_revision=nil
  for i=1,3 do
    local saved=state.profiles and state.profiles[i]
    if saved then
      saved.revision=saved.revision or 1
      state.slot_drafts[i]={templates=copy(saved.templates),name=saved.name,changes={}}
    end
  end
  local index=state.selected_profile or 1
  local saved=state.profiles and state.profiles[index]
  if saved and same(state.templates,saved.templates) then
    state.loaded_profile=index;state.loaded_revision=saved.revision
  elseif next(state.templates or {}) then
    -- Preserve an unsaved draft from the old shared import controls.
    local changes={}
    for _,kind in ipairs{"straight","diagonal"} do
      if not same(S.group(state.templates,kind),S.group(saved and saved.templates,kind)) then changes[kind]=true end
    end
    state.slot_drafts[index]={templates=copy(state.templates),name=saved and saved.name or "",changes=changes}
  end
  state.slot_policy=1
end
function S.draft(state,index)
  S.init(state)
  if not state.slot_drafts[index] then
    local saved=state.profiles and state.profiles[index]
    state.slot_drafts[index]={templates=copy(saved and saved.templates or {}),name=saved and saved.name or "",changes={}}
  end
  return state.slot_drafts[index]
end
function S.replace(state,index,template)
  local draft=S.draft(state,index)
  draft.templates[template.slot]=template;draft.changes[S.kind(template)]=true
end
function S.revert(state,index,kind)
  local draft=S.draft(state,index)
  for key in pairs(S.group(draft.templates,kind)) do draft.templates[key]=nil end
  local saved=state.profiles and state.profiles[index]
  for key,t in pairs(S.group(saved and saved.templates,kind)) do draft.templates[key]=copy(t) end
  draft.changes[kind]=nil
end
function S.saved(state,index)
  local saved=state.profiles[index]
  state.slot_drafts[index]={templates=copy(saved.templates),name=saved.name,changes={}}
end
return S
