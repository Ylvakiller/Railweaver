# Railweaver 0.3.0

Manual rail construction for Factorio 2.1.28 or later, implemented independently of the old F.A.R.L. mod.


## Migrating an earlier local installation

This is the renamed manual-driving rail layer, with a separate internal ID from
the unrelated Railwright station generator on the mod portal. Disable/remove
Railwright and enable Railweaver together before loading the save. Factorio's
native `migrates_from` transfers the old mod storage. Railweaver recovers the
three saved layout slots, names, drafts and loaded layout when those data still
exist. Each recovered blueprint is re-imported and must contain four tracks,
two forward and two backward, with one chain signal marking the driving track.
A saved slot also needs a matching straight/diagonal pair. Station stops, trains,
ramps and curves are rejected during this one-time recovery. Valid halves of
incomplete pairs remain editable drafts. It rebuilds its panel, discards old construction queues and starts disabled.
It also preserves old blueprint exports in its migration archive.

If the station generator has already replaced a player's old layout data,
Railweaver starts with the built-in default layout. Blueprint items and library
blueprints can be imported again. Per-player options and custom key bindings
use the new namespace and start at their defaults; Ctrl+Shift+R remains the
default toggle. Old local packages and the removed portal package should stay
outside the live mods folder.

## Compact panel and saved layouts

Construction requires a saved layout to be loaded. The built-in **default** two-track layout already meets this requirement. Importing into a cell edits a draft; complete both orientations, click Save and then Load. The loaded button identifies the active slot. Unsaved drafts cannot enable Railweaver through the panel, keyboard shortcut or automatic-train handover.

The panel keeps controls and the three slot rows. It no longer displays the internal status, layout summary, placement distance, corner progress or elevated-lookahead explanation. Save briefly shows Checking... during verification. A successful check sends only the requesting player: "Corner check successful. Blueprint stored in slot..." A failure privately explains why the blueprint was not stored, keeping the previous save and editable draft. Routine internal status updates do not produce chat messages. Resource shortages and significant construction errors still report actionable messages.

Saving a loaded slot retains the older saved copy until Reload is clicked. Existing saved layouts, names and drafts are preserved on upgrade. An unmarked active copy matching a saved slot recovers its loaded indicator; legacy unsaved work is paused and retained as a draft for saving. Optional detail remains in cell tooltips.

## Map view and remote driving

Map/remote view keeps Railweaver enabled by default while your character remains physically in the locomotive driver seat. Moving the camera or viewing another surface does not change the construction train, surface, inventory source, mining location or refund/drop location. A physical passenger, character on foot, editor or spectator cannot control construction.

To restore the previous behavior, enable **Disable Railweaver in map view** under Settings > Mod settings > Per player. Entering map view then disables construction; returning or switching the setting off does not automatically re-enable it. The setting is per player and does not add another row to the compact panel.

**Remote driving is always blocked**, including when your body is physically sitting in another locomotive. Construction, ghost delivery and module requests stop, and Enable cannot take the remotely driven train out of automatic mode. A pending physical braking handover is canceled and releases only its owned physical controls, leaving remote pilot inputs alone. Release remote driving and explicitly enable again from the physical locomotive if desired.

## Cliff explosives and elevated supports

The **Cliff explosives** checkbox is beside Landfill and defaults to off. It is also available in per-player mod settings. When off, Railweaver leaves cliffs intact. Elevated construction tries other native support positions, including shorter spans, to find room for its columns. If no supported route fits within the native range and current steering, construction waits.

When enabled, cliff clearing requires cliff-removal research and consumes the capsule specified by each cliff prototype. One item is charged per blocking cliff segment actually removed; any quality can be used, preferring lower qualities within the selected inventory order. Cargo supplies remain the default, with personal inventory allowed only by Take from inventory. Required explosives for the whole current footprint are reserved before terrain changes; a shortage leaves ghosts, refunds the building items and reports missing supplies.

Cliff-free support locations are preferred even with explosives enabled. Support planning does not remove cliffs, consume supplies or replace existing ghost plans. It probes the native support range and returns a legal fill order from both ends of a span where necessary. Only committing the chosen support can consume explosives. Cliff correction uses the native neighboring-cliff correction. As with paid landfill, removed terrain is retained if a later part of the build becomes blocked. Existing structures, rails and cliff segments outside the required footprint are preserved.

## Driving

**Enable from automatic mode:** Railweaver takes manual control, applies the native train brakes and waits until the train is completely stationary before enabling construction. The manual switch is required to control braking; there is no direct speed overwrite or schedule rewrite. Records, schedule groups and interrupts are retained. Construction, mining, terrain work and pending ghost/item delivery remain paused during the stop. An already-stopped automatic train enables immediately in manual mode; existing manual driving is unchanged.

The panel shows **Cancel stop** while braking, and the shortcut remains selected. Clicking it again cancels activation, releases the script's brakes and leaves the train in manual mode. Leaving the driver seat, changing trains, selecting automatic mode again, dying, disconnecting or a configuration change cancels the request. Slot editing is disabled during the stop. After a successful handover, the brakes are released without accelerating; resume with normal driving controls.

Enter the driver seat of a locomotive. Put rails, poles, signals, roboports, requested items and (for elevated construction) supports and ramps in cargo wagons. Supplies come from the train by default. Enable **Take from inventory** in the panel or per-player mod settings to use your main inventory first, with cargo as fallback. With that option off, an empty train or a train without cargo wagons leaves ghosts and reports missing supplies even if you carry the item. Fuel and equipment inventories are excluded. Enable through the panel, shortcut, or Ctrl+Shift+R. Use normal driving controls; hold a steering direction through a 45-degree turn and release before the next turn.

Construction is forward relative to the locomotive you are driving, including an opposed locomotive in a two-headed train. Reversing pauses all construction, obstacle mining, landfill, module delivery, and ghost revival. Leaving the driver seat or switching to automatic mode disables Railweaver.

## Construction controls

Known limitation: in layouts containing solar panels, accumulators or other electricity consumers, substations still use independent pole spacing even when blueprint snapping is enabled. The newest equipment block can therefore remain disconnected until a later block triggers its substation row. This release adds controls and inventory sourcing; it does not change that power-coverage scheduling.

**Roboports** is enabled by default. Switching it off skips new roboports in both independently spaced layouts and snapped blueprints. Existing ports and ghost plans remain in the world. Railweaver pauses its queued roboport revival and item delivery, and continues other construction. Switching it on resumes valid queued plans; construction robots can still build ordinary world ghosts independently. Poles and signals retain their separate toggles. With roboports off, poles return to their normal wire-distance spacing.

**Take from inventory** is disabled by default and is a per-player preference. The panel and Settings > Mod settings > Per player change the same persistent value. When enabled, personal main inventory is used first and cargo wagons cover any shortage. This applies consistently to rails, signals, poles, roboports, supports, ramps, blueprint item requests and terrain fill. Items mined from obstacles still use the existing collection behavior, including overflow dropped on the ground.

Upgrading from 0.2.7 pauses construction and refreshes saved layout calibration and accessory schedules. Saved slots and drafts are retained. The new inventory preference starts off; load supplies into the train or opt in before enabling again.

## Ready-to-use starter layout

A player with no existing layout or draft starts with **default** saved and loaded in slot 1. It contains one track each way with right-hand traffic, eight tiles between straight track centres, and big electric poles along the middle. A matching diagonal is included. Signals and poles still use their independent spacing controls. Slots 2 and 3 remain empty. Enter a locomotive, carry the construction items and enable Railweaver; importing a blueprint is optional. Existing custom layouts and drafts are retained on upgrade. Construction starts disabled; no rails, poles or inventory items are supplied for free.

Hold an **empty blueprint** and click any populated Straight or Diagonal cell to copy its current blueprint into your hand. This exports the visible draft, including unsaved edits. The chain marker, label, description, icons, entity settings, paving and snap grid are retained, so you can edit and reimport it. Exporting does not save, revert or change the loaded layout. Clicking an empty cell leaves the held blank untouched. Hold a **filled blueprint** and click a cell to import as usual.

If a legacy slot contains both ground and elevated variants, copying uses the Layer selector. Follow current layer uses the leading end in the driver's forward direction, or ground on foot. A cell with just one variant always exports that variant. Empty selected entries inside a held blueprint book are not an export target; hold a standalone empty blueprint.

## Three saved layouts

The panel has three rows, with **Slot / name**, **Straight**, **Diagonal**, **Save** and **Load** columns. Each row has its own draft and saved copy.

1. Hold a filled blueprint (or the selected entry in a blueprint book) and click the row's **Straight** or **Diagonal** cell. Exactly one chain signal identifies the driving track; ordinary signals describe the other tracks' directions. A straight blueprint also handles vertical travel through rotation. The diagonal blueprint handles the other diagonal headings through rotation. Each import must match its cell's orientation and pass the normal blueprint checks; a rejected import leaves the row unchanged. Import the two cells explicitly; importing one does not generate or overwrite the other.
2. Overwriting a cell marks it **Changed**. The refresh/reset icon immediately to its right restores that orientation from the row's last saved copy. If the row has never been saved, it clears that draft cell. The other cell and the other rows are retained. The tooltip shows detected lane directions, pole type, driving track and layer. Existing saves with both ground and elevated variants retain them; a new import replaces its own layer and orientation, and that cell's revert restores all its saved layers.
3. Optionally enter a name and click **Save**. The native corner verifier checks the row's snapshot before committing it. The table is locked while checks run, and a failure preserves the previous saved row and the changed draft so it can be corrected or reverted. A successful save clears the changed markers. Save pauses construction, and does not switch the loaded layout.
4. Click **Load** to use the row's saved pair. Its button stays pressed and reads **Loaded** until another row is loaded. Load pauses construction; enable again when ready. Unsaved row edits remain available but are not loaded. If the loaded row is saved again, the button remains pressed and reads **Reload**: the train keeps the previous loaded copy until that button is clicked.

Draft imports and reverts do not change the layout currently loaded into the train. Saved rows, drafts, names and the loaded selection persist in the save. The held blueprint is never edited. Upgrading preserves the three existing saved slots and any unsaved shared draft, placing the latter in its previously selected row. A matching old active saved layout retains its loaded indicator; an unsaved legacy layout stays active without falsely marking a saved row as loaded. Old horizontal/vertical keys are merged into one straight layout and diagonal directions into one diagonal layout, preferring authored blueprints over automatic duplicates. Queued work from earlier construction policies is released to ordinary construction without deleting existing rails or ghosts.

The supplied four-track example is detected as **2 + 2 directional RHT**, driving on track **3**, with a **big-electric-pole**. All four tracks are repeated continuously, independently of poles and signals. A single straight rail row gives a **two-tile** automatic horizon. Entity centers belonging to managed poles, signals and unsnapped roboports do not enlarge the track repetition interval.

Straight and diagonal layouts use native quarter-turn rotations to cover the other headings. Automatic diagonals from existing saves are retained; new rows use explicit imports for each orientation. Ground corners are coordinated from the innermost lane; the legacy bounded connector remains available for explicit layouts outside that path. Diagonal track spacing follows the diagonal rail grid. Layouts containing arbitrary machines, paving, intersections, or unusually distant accessories need explicit diagonal/corner templates; whole blueprints only rotate in 90-degree steps. Explicit imports override automatic diagonal layouts.

## Inner-lane corners and verification

A right turn starts from the rightmost lane; a left turn starts from the leftmost. The driven lane does not define the bend. Railweaver plans a straight approach, turns the inner lane through 45 degrees using native rail pieces, and adds one straight rail to define the exit. It then aligns an outgoing blueprint cross-section and connects all other lanes between the entry and exit. Authored diagonal spacing and stagger can differ from the horizontal layout; lane count, ordering, direction and driving-track ordinal must remain compatible.

The complete coordinated corner is an exception to the normal one-block window. It is paid and checked before the locomotive uses it. The corner begins beyond already-existing forward straights, preserving those rails and avoiding dead-end stubs at the tangent. Each lane must remain connected to its own exit, without joining another lane. The train follows the verified driven path until reaching the straight exit. Missing stock leaves ghosts and keeps the original corner plan for retry; reversing cannot revive or construct any of it.

**Save** runs sixteen native geometry checks: left and right turns from all eight headings, in temporary empty surfaces. Checks advance over several ticks while the Save button reads Checking.... The test uses no player items and creates no entities in the player's working surface. A successful check saves the pair and privately confirms it to the player; failure privately reports the reason and leaves the previous saved slot untouched. Imported custom diagonals can use different spacing, rather than being rejected by a spacing-number comparison alone.

This checker currently covers ground-rail corners. It validates rail connectivity and lane separation, not the future terrain, existing factories, arbitrary building footprints or a complete elevated junction's authored support network. Live collision/material rules still apply. Elevated main-route support lookahead is unchanged; elevated multi-lane corners continue to require explicit supported layouts.

## Unsnapped roboports and coordinated power

A blueprint with roboports and **no saved snapping grid** gets independently spaced roboports. This is detected from the blueprint itself; turning off the panel's snap checkbox does not convert a gridded blueprint into an unsnapped one. Snapped roboports keep their exact authored blueprint positions and normal block repetition.

The scheduler reads the authored prototype's logistics coverage, network connection distance, physical footprint and quality. It retains the authored side of the railway and places subsequent ports at the furthest connected site along that direction. Logistics coverage is square: a vanilla cardinal span is 50 tiles, while a diagonal can reach 50 tiles on each map axis. Construction-only coverage does not extend the logistics interval. Native placement grids, obstacles and turns can shorten the span; extra intermediate ports bridge wider outside corners. Multiple authored port rows have independent schedules.

For a clear straight span, the associated pole line uses `ceil(span / effective wire reach)` equal intervals. Your example of 60-tile roboport spacing with 40-tile poles produces **30 + 30**. Vanilla 50-tile spans with 32-tile big poles produce **25 + 25**. Grid rounding is checked against the actual reach, and circuit wire limits apply when Red or Green is enabled. Existing wire connections, other pole types/qualities and corner transitions can require shorter steps.

A wire-connected pole must also cover the roboport electrically. The planner reads the pole's quality-aware supply area and the actual port/pole collision boxes, moving the associated pole line nearer the roboports when needed. It prefers the closest authored pole type. If the blueprint has no pole, it uses the configured **Default pole prototype** setting, normally a big electric pole. Other authored pole lines keep their ordinary spacing. Keep **Poles** enabled unless existing poles already provide coverage. The line must ultimately join a powered network; Railweaver supplies no generators or free energy. An isolated first pole uses the existing disconnected-pole chat warning.

Only the traveled portion of a planned span is constructed. Managed roboports do not enlarge the rail work window or repeat at every rail row. Their native control settings, quality and item requests are retained through one-entity blueprint ghosts. Missing items leave stable ghosts and chat notices; normal resupply revives them. Explicit authored circuit-wire links from the independently moved port are not reproduced; Red/Green still connect the managed poles.

**Starting beside existing junctions:** logistics lookback may reuse a port behind the train, but its distant pole no longer anchors the new power line. Power resumes from a nearby pole within wire reach at the current cross-section. Until the first turn, new ports and poles cannot be backfilled behind their authored starting cross-section. Straight-line blockage reports a gap instead of invoking the corner gap-filler backwards through the junction. Real turns can still receive intermediate ports across the route already traveled.

When several existing poles can supply a port, the closest to the authored pole position is preferred, with deterministic ties. This keeps the intended pole/port offset where the site allows it; normal obstacle and electrical-coverage adaptations still apply.

Upgrading preserves original blueprint exports, saved names, row drafts and the loaded selection. Existing unsnapped roboport templates are recalibrated for the new managed-entity pivot; construction pauses and old pending blueprint work is released. Version 0.2.7 also resets old accessory routes and delivery queues; existing world entities and ghost plans are retained. The active schedule and native entity references survive save/reload.

Power-bridge work is bounded to 128 poles in a transition, 32 scheduled poles per placement call, and 16 intermediate ports in a single logistics gap. A blocked or infeasible power/logistics route produces a chat message rather than placing disconnected ports farther down the route. The ground-corner verifier still checks tracks; actual terrain, logistics and power are checked during construction.

## Poles, signals, and existing infrastructure

Without managed roboports, **Poles** uses the authored pole type, quality, and lateral position. Railweaver schedules them independently, committing the last usable position within wire reach. Ordinary big poles use 32 tiles on a clear straight line. Curves, obstacles, mixed pole types, and enabled circuit wires can shorten spacing. Existing friendly poles behind the placement point are considered up to the effective wire reach and reused where they can connect.

**Wagons between signals** sets minimum clearance for that many standard wagons plus one locomotive, at seven tiles per vehicle. Four wagons means 35 tiles; cardinal rail sockets normally produce 36-tile spacing. Each lane uses its authored travel direction and native signal sockets. The chain marker becomes an ordinary signal. Existing compatible signals on the same connected track are checked behind the placement point up to this spacing; neighbouring tracks do not suppress each other's signals. At junctions, the lookback follows the native straight branch, then a turn if straight is unavailable.

The **Signals** and **Poles** switches control imported and default accessories. The **Red** and **Green** switches connect circuit wires between poles using native reach rules; these wires require no items in Factorio 2.1. Managed accessories use these placement/wiring controls rather than their original repeated positions, authored circuit conditions, or explicit accessory wire pattern. Settings on other blueprint entities remain native.

A newly built pole with no copper connection produces a chat message with a map link. Missing items produce chat messages and leave entity/tile ghosts or native item requests. Identical warnings are limited to one per item/event every 600 ticks. Affordable rails can continue while accessory ghosts await supplies. Refilling stock resumes paid construction; missing main/secondary track stock pauses route extension rather than building a lone track far ahead.

## Clearing and terrain

Trees and neutral rocks in the actual construction footprint are mined automatically, with Mine built obstacles either on or off. Compatible overlapping tracks at a junction no longer prevent this clearing: existing rails are preserved and the engine performs the final rail collision check. Collision masks and bounds come from current prototypes, including modifications by Squeak Through. Their products, including native random rock yields and quality, are inserted into the main inventory and cargo. Overflow is spilled near the driver, clear of the construction footprint.

**Mine built obstacles** is off by default. It additionally mines friendly buildings such as exploration poles or radars. Railways, signals, supports, stations, vehicles, characters, and resources are protected. Existing intersections are never demolished automatically. Paid structure rollback does not undo mining or terrain already completed.

**Landfill** is optional and off by default. The selector discovers installed fill types, including compatible modded items and Space Age foundation/ice platform. It controls automatic terrain filling; blueprint-authored fill retains its own type. Ordinary paving remains included when landfill is off. Native restrictions apply: landfill cannot fill lava, while foundation can. Unsupported elevated rails do not spend fill on water below them. Missing fill leaves terrain ghosts and a chat warning.

## Blueprints, snapping, and elevated rails

Blueprint snap grids still control complete block alignment. Continuous corridor rails fill the gaps between aligned blocks; poles and signals retain their independent spacing. Other blueprint entities preserve recipes, filters, chest bars, quality, module requests, paving, and native settings through blueprint ghosts. Modules are supplied when available. Equipment-grid requests remain native construction requests.

Normal construction always uses **one blueprint-sized unit**. For the supplied unsnapped four-track blueprint, this is one two-tile rail row across all four tracks. Without a matching blueprint, only the next native rail piece is placed. The former manual/automatic switch and hidden 24-tile fallback have been removed; the panel reports the actual unit even while disabled. Diagonal row lengths retain native precision, so rounding cannot request an extra rail piece.

With **Blueprint snap grid** enabled, blueprint size and repeat spacing are separate. The work window covers the larger of the full block's longitudinal extent and the next aligned snap interval. For example, a ten-tile blueprint snapped every four tiles is still placed whole, then repeated every four tiles as the train moves. The first aligned block consumes that cycle's placement allowance even if already built, preventing additional overlapping copies while stationary. With snapping off, complete blocks repeat at their full length. Managed poles/signals keep their independent spacing; block extent includes rails, other buildings and paving.

Native curves and ramps are indivisible pieces. **Coordinated ground corners** are planned as complete entry-to-exit units. **Elevated construction is another explicit exception** to the normal block window: when support is needed, Railweaver looks ahead to the next legal support, places it, and backfills the whole paid span. The native support range limits this search. The panel shows a separate elevated-lookahead explanation. Stopping the train does not keep extending the route, and reversing still pauses all building, including support planning.

Long block windows remain bounded to 512 tiles per work window and 32 new main-route rail pieces per cycle. Native blueprint placement can finish a complete block and supported spans are completed together. Terrain generation proceeds in local patches.

**Elevated** and **Ground** request native ramps on cardinal approaches. **Follow current layer** keeps the route's layer. Elevated supports are placed ahead and paid tracks backfilled toward the existing end. Native support/collision checks apply, including elevated signal sockets over water.

Secondary connectors use bounded native searches. Very wide/tight layouts, arbitrary junctions, changed lane counts, or missing secondary elevated supports can leave a reported gap; supply a suitable corner/ramp/support blueprint. The mod does not synthesize complete multi-lane elevated junction supports. Construction can leave paid unused spurs after a change of steering; it never removes rails to erase them.

Blueprint limits: 4,096 entities, 16,384 tiles, and 2,048 tiles in either dimension. Automatic diagonal derivation is limited to simple corridors with lane offsets and accessories within 80 tiles of the reference. Main-route automatic rails use normal quality; blueprint qualities are honored. This release has native headless-engine coverage, not a full multiplayer or extended player playtest.

## Source, releases and license

Source and issue reports: https://github.com/Ylvakiller/Railweaver

Factorio portal identifier: `railweaver`.

License: GNU General Public License, version 3 only (`GPL-3.0-only`). See [LICENSE](LICENSE).
Railweaver is an independent implementation; it does not include code from F.A.R.L.

This repository contains release snapshots. Development and private test fixtures
are maintained separately; new snapshots are promoted after testing.
