-- can_place_entity checks collision; script-created entities also need their
-- prototype surface conditions checked before mining terrain or spending items.
local S={}
function S.reason(surface,name)
 if surface.ignore_surface_conditions then return end
 local prototype=prototypes.entity[name]
 for _,condition in ipairs(prototype and prototype.surface_conditions or {})do
  local value=surface.get_property(condition.property)
  if condition.min and value<condition.min or condition.max and value>condition.max then
   return "Cannot build "..name.." on this surface ("..condition.property.." restriction)"
  end
 end
end
return S
