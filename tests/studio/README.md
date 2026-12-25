# Answers recorded in Roblox Studio

`tests/studio.rs` runs each script here as the only script of a place and compares what every case answers with what the same script answered in Roblox Studio. Numbers may differ in their last digits, and addresses always do. `operators` leaves out Random and signals, which are tables here, so that comparing one names it a table, and the methods whose errors read differently when called as `x.Dot(x, v)`; `arguments` has those as `x:Dot(v)`.

- `head.luau` starts every script: `T(name, fn)` runs a case and records what it returns or raises, `V` is `Vector3.new` and `part` makes a part.
- `<name>.luau` holds cases, `<name>.txt` Studio's answers and `<name>-deferred.txt` its answers with `Workspace.SignalBehavior` set to Deferred.
- `<name>-client.txt` holds what a LocalScript with the same cases answers another way than the server script, with `(not run)` for cases that recording lacks.
- `layouts`, `interfaces`, `measures`, `texts` and `labels` run as the only LocalScript of a place, in a window of 1529 × 814. Their positions and sizes are recorded to five digits. `layouts` and `interfaces` make random trees of GUI objects, so a case is named by its kind and seed. `measures` lays out small interfaces and tables written by hand to separate one rule from another, and was recorded a part at a time on the client of a playtest; `texts` leaves out wrapping to less than the width of a character or two.
- `libraries` and `members` call, index and write to everything with every kind of argument and list answers that are the same together. `crossings` escapes bytes that are not plain text. `queries` casts rays and shapes at random blocks, wedges and balls and gives every query odd arguments; its numbers may differ by 0.0015.
- `terrain` fills voxels and reads the surface back by rays, to a hundredth of a stud. `waters` lets parts go at many depths and records their speeds and turns after a frame, which may differ by 2%. `hills` finds paths over random hills: its `held` cases are maps that were not used to find the first rules, its `unseen` ones maps that were used for none but the length of a first step, and its `pocket` ones the ways out of one hollow for agents of five widths.
- `bodies` resizes R15 bodies by their scale values and puts accessories on and off, with numbers to three digits, and `births` lists the states of new humanoids frame by frame.
- `rigs` lets bodies move on every constraint and mover, 60 of them with settings chosen at random, and records where they are ten times, every 0.15 seconds. They may be 0.2 studs off, and as far as they move in two frames, which is how far apart the two clocks may be.
- `hinges` turns wheels on legacy hinges and motors and records their speeds and angles over a second and a half. `vehicles` floats cars whose VehicleSeat drives, steers and brakes them, 120 of them with settings chosen at random, and records by how much each wheel's turn grows in a frame, to 0.09 radians a second.
- `tweens`, `tracks` and `blasts` record what tweens, animation tracks and explosions do, in order: states, events, markers, and which joints and characters break.
- `stands`: where a character starts with and without SpawnLocations, on spawns of each
  size and turn and under blocks, which spawn it takes, ForceFields and damage, team
  spawns that are touched, and what a respawn takes from the PlayerGui and Backpack.
- `bumps`, `bumps2`, `bumps3`, `bumps4`: Touched, TouchEnded and GetTouchingParts: how
  touches begin, end and start over, zones that do not collide, gaps, joints of each class
  between the two parts, the limbs of R6 and R15 rigs, and how high MoveTo rises.
- `scales`, `scales2`, `scales3`: Model:ScaleTo and every property it scales on 80 classes,
  bounding boxes and which part turns them, pivots, instances that refuse some parents, and
  what QueryDescendants answers and refuses.
- `tagging`: CollectionService's tags, attributes, Debris, JSON both ways, GUIDs, and the
  methods that find instances.
- `masses`, `groups`, `groups2`: PhysicalProperties of every material and what `new` takes, masses and
  centres of mass, collision groups by name and by ID, impulses and joints of parts.
- `castgroups`: which collision groups every kind of cast and overlap query goes by.
- `crates`: solid models that are let go at random turns: how many of twenty still move after
  three seconds and how far they went, how many of ten stacks of three and five crates
  stand, and how far prisms of sixteen sides roll. The test allows a sixth on how far they
  tumble and a twentieth on how far they roll, and one stack of ten may tremble.
- `lands`: how R15 and R6 characters land from 48 heights: the frame, height and speed
  that `StateChanged` finds them with, and the three frames after. The test takes heights
  within 0.06 studs and speeds within 2.4 studs a second.
- `regions4`, `regions5`: what the older Region3 queries find, and which calls bring a new
  part into their view.
- `tweens3`: what TweenService:Create takes for each kind of property, the states a tween
  goes through, every easing style, and SmoothDamp.
- `spawns`, `starters`, `gear` and `leavings` run in Play with one player. They list the events of loading, setting and losing characters, characters made from StarterPlayer, tools changing hands, and what falls out of the world, in order. Times are rounded, and what depends on the player's own avatar is left out.
- `quits` and `ousts` run in Play and end with the player gone: one is kicked and one destroyed by a script. They list each event with where the player and its character are by then, and `quits` also asks what still works with a player on its way out and afterwards. `looks` asks when a player counts as having its appearance.
- `remotes` runs in Play with one player, with `remotes.client.luau` as a LocalScript. Its cases list what the client, or the server, hears of remotes, changed properties, new and removed instances and characters, in order, and what the values sent become. Each answer has what the server saw before the `#` and what the client saw after it.
- `poses` plays registered KeyframeSequences on a chain of three joints and reads their `Transform`: every easing style, clips with even and uneven keyframes, poses that are missing, have no weight or share a name, and mixes of up to four tracks. The rules came from the other cases; `random 121` to `random 320` were first recorded afterwards, and all matched.
- `bends` does the same for CurveAnimations: when the curves are read, which Folder poses which joint, missing channels, lengths, and mixes. The rules came from the other cases; `random 161` to `random 400` were first recorded afterwards, and all matched. `clips` tries what a CurveAnimation may hold, its markers, and the KeyframeSequence it becomes, and reads RotationCurves with tangents.
- `arrivals`, `returns`, `hops`, `tethers`, `bounds` and `strolls` run in Play with StreamingEnabled, one player and a LocalScript, each in a place with the streaming settings that `FILES` gives. `arrivals` orders streaming against messages and changes, `returns` lists what comes along and what an instance keeps while it is away, `hops` times how regions come and go, `tethers` puts joints far from what they join, and `bounds` finds the regions that parts, mechanisms and models touch. `strolls` walks through a random world while it changes, and its answers are what the client holds after each step. The rules came from the other cases and from `strolls` and `strolls-kept`. `strolls-wide` was recorded afterwards, and all but one of its 49 looks matched.
- `soils` and `edits` run in Play with one player and a LocalScript that changes terrain: what the server's edits overwrite, what a Clear reaches, and when a query first meets an edit. `tenants` drops parts of each owner where the client changed the world, and puts parts into the ground at many depths. `craters` reads the voxels around explosions of many sizes.
- `treads` and `treks` run with StreamingEnabled and list the regions of parts and of terrain that a client holds while its focus moves, at four target radii.
- `styles` runs in a LocalScript and asks for what style sheets make of a small interface: about 100 selectors and their messages, nested rules, derived sheets, tokens, values of other types, signals, transitions, styled layouts and 60 random sets of sheets.
- `relayouts` runs in a LocalScript and lists every signal that a change to an interface fires, with the value at that moment and the RunService events around it.
- `sheets` runs in a LocalScript and asks more of style sheets: which of several rules wins, when styled values and their signals arrive, transitions cut short, queries, tokens and messages.
- `brushes` runs in a LocalScript and reads the pixels of small EditableImages after each kind of drawing, in each way of combining colors and alphas.
- `vertices` and `seams` run in a LocalScript and call an EditableMesh: IDs, lists, corners, bones and poses, random edits, merges and splits, and every method with arguments it does not take.
- `hits` runs in a LocalScript and maps where `GetGuiObjectsAtPosition` finds turned, rounded, clipped and small objects, with a few drawing calls and selectors.
- `clicks`, `inputs` and `gestures` run in a LocalScript and send input with a VirtualInput: every event it fires on GuiObjects and UserInputService, in order, for the mouse, keys, text and fingers; the InputObjects, which are the same ones each time; click counts; and which touches are taps, long presses, pans, pinches, rotations and swipes. The speeds that gestures report follow each frame's length, so they are left out.
- `scrolls` and `drags` run in a LocalScript too and scroll ScrollingFrames with a VirtualInput's fingers. `scrolls` records how far the canvas goes for how the finger moves, past its ends and back, and when frames that scroll both ways begin to. `drags` records which events the objects under the finger get meanwhile: over buttons, TextBoxes and Active frames, in nested frames that cannot go the finger's way, from outside, and with two fingers. Neither sends mouse input first: once Studio has seen any, its canvases follow a finger from the first pixel and never coast.
- `carets` runs in a LocalScript and records where clicks and the arrow keys put the cursor of a TextBox: in short and long text, with spaces after it, in lines, wrapped, scaled, cut short and with markup.
- `chats` runs in two scripts, in a place whose ChatVersion is TextChatService, and records what a client sees of its text chat: the prefix, text and status of each message in the order of the events, markup and blanks, what the callbacks change and whom they let it reach, the default commands and their answers, and how many messages go through.
- `mice` runs in a LocalScript and points the mouse at parts: which ones `Mouse.Target` finds, how far it reaches, what it looks past, and `Hit`, `TargetSurface` and `UnitRay`.
- `touches` and `touches-tablet` run in two scripts on Studio's iPhone 13 and tenth generation iPad, and send fingers with a VirtualInput: the screen's areas and what the camera makes of them, held across and upright; the touch controls' parts through a touch, a drag and a respawn, in each movement mode; how fast the character walks; and what the Mouse makes of fingers. Speeds with the smallest moves are rounded to a tenth.
- `detectors` runs in two scripts, and points and clicks with a VirtualInput: which part's ClickDetector hears of the mouse, what stands in the way, how far it reaches, and the order of clicks, `InputBegan` and the Mouse; tools as they are taken in the hand, used and put away; and ProximityPrompts as keys, distance, the camera and their limits change.
- `covers` puts interfaces and bound actions between the mouse and a ClickDetector or a tool: what each of them takes, and what ContextActionService tells a function whose action is unbound or covered.
- `actions` binds, binds again and unbinds actions in many orders, ones that fail or wait among them, and listens to `Equipped` of a tool that is already held.
- `glasses` looks at ClickDetectors through parts of many Transparencies, with CanCollide and CanQuery on and off.
- `taps` and `hears` run on Studio's iPhone 13: what taps, long presses, drags and two fingers do to detectors, tools and bound actions, and which gestures count as processed over an interface.
- `buttons` and `buttons-tablet` run on the same iPhone and iPad: the touch buttons `ContextActionService:BindAction` makes, all of their properties and places, what an action hears of fingers on them, and what keys bound with `BindActivate` do.
- `orbits`, `occluders`, `stares`, `fades` and `steering` run in two scripts and ask what Roblox's own camera does: at each zoom limit, camera type and movement mode, with walls of many sizes and transparencies behind the character, turned to look any way including straight down, in first person, which parts fade and how fast, and with the mouse, keys and wheel. `settings` lists what a LocalScript may read and write of UserGameSettings.
- `seats` runs in two scripts and lists, in order, what the server and the player's client hear when a character sits and gets up in 24 ways; `sitters` does the same for a character that no player owns; and `aboard` follows the camera's subject into a VehicleSeat and out of it.
- `renders` lists what runs in a frame and in which order: BindToRenderStep at many priorities, what it refuses, and RunService's events.
- `bindings`, `contexts` and `fingers` ask what InputActions do: how several bindings, modifiers and composite directions make one state, what a change to a held binding does, which context hears first and what sinks, next to bound actions and interfaces, with the wheel, a locked mouse and up to three fingers. A speed is written as how far that is in the frame it was told in.
- `keycodes` and `padkeys` send every gamepad, mouse and touch KeyCode from a VirtualInput's keyboard, and pointer actions of several kinds in one frame.
- `translations`: LocalizationTables (SetEntries, each way to change an entry, and
  their errors), Translators with several languages and contexts, and FormatByKey's
  parameters. The local time of day is left out.
- `dialects`: which dialect stands in for another, how each language writes numbers
  and dates, how odd values and malformed parameters read, and the order of entries.
- `templates`: texts that Translate matches with a source's parameters, more dialects
  and regions, and where changed entries go.
- `localized` and `localized2`: what labels show when their text is translated, as
  tables, names and places change, with rich text and rarer templates.
- `sounds`, `soundsb` and `soundsf`: a Sound from its first id to its end: when it counts as
  loaded, its properties and events in order, pausing, looping, regions, speeds, sounds in
  tools, characters and odd places, `PlayLocalSound`, and the errors of its methods.
- `turns`, `slips`, `libs`, `extras`, `aliases`: the order of what threads start, wait for,
  defer and cancel; 280 common mistakes and their messages; the string, table, math, os,
  utf8, buffer and DateTime libraries at their limits; members read by their old names.
- `shown` and `later`: what print, warn and error leave in the log: how tables read, the
  lines of a stack, when LogService and ScriptContext hear, and the warnings of
  `WaitForChild`, `require` and modules that fail.
- `chores` and `oddments`: Humanoid:MoveTo's ends, tools and the Backpack, teams, tags,
  attributes, Debris, value objects, cameras and what services answer.
- `views` and `screens` run in a LocalScript and ask the camera, `UserInputService`,
  `StarterGui:GetCore` and `SetCore`, text boxes, scrolling and what a client may not call.
- `archives` copies what is not archivable: a player's character clones to nil, a part left out of a model's clone, what pointed at it, starter scripts and interfaces, and lists all that Studio itself makes so.
- `ctrls`, `acts`, `binds`, `clickc` and `seatk` use the default player scripts from a LocalScript: the methods, fields and answers of the PlayerModule's controls, the actions they and Roblox's interface bind, which keys walk when others are held or sunk, click-to-move's settings and a vehicle seat's controls. `simstates` turns humanoid states off on the server and on the client that runs the character, and reads Jump frame by frame.
- `charsounds` lists the sounds of a character, and which play when it walks, jumps, falls, climbs, swims and dies. `reseat` sits a character down again after it left a seat.
- `desckids` to `desckids5` edit HumanoidDescriptions by their properties and by their children and list which signals fire. `avat1` to `avat9` apply them to R6 and R15 characters, scale bodies, build rigs, swap body parts and accessories, and load characters with odd contents.
- A LocalScript's recording may have a helper on the server, `NAME.server.luau`.
- `differs.txt` lists the cases that still answer differently, each with the reason. A listed case that starts to match fails the test until its line is removed.

To record a script, put `head.luau` and the script in one Script in ServerScriptService, end it with `probeValue.Value = table.concat(out, "\n")` and `probeValue:SetAttribute("Done", true)`, press Play, and copy the value of `ReplicatedStorage.Probe` once it has that attribute. Leave out cases whose answers name you or your Studio, then add the script to `FILES` in `tests/studio.rs`.
- `nooks`: paths through two walls with a gap each, by the agent's radius, the room between
  the walls, the width of the gaps and how far one lies past the other. `errands`: paths
  over 72 layouts of crates, walls, rooms, stairs, low walls and houses with trees, drawn
  after the rules were found, but for the one on turns, which came from `nooks` and these.
