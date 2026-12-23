# Answers recorded in Roblox Studio

`tests/studio.rs` runs each script here as the only script of a place and compares what every case answers with what the same script answered in Roblox Studio. Numbers may differ in their last digits, and addresses always do. `operators` leaves out Random and signals, which are tables here, so that comparing one names it a table, and the methods whose errors read differently when called as `x.Dot(x, v)`; `arguments` has those as `x:Dot(v)`.

- `head.luau` starts every script: `T(name, fn)` runs a case and records what it returns or raises, `V` is `Vector3.new` and `part` makes a part.
- `<name>.luau` holds cases, `<name>.txt` Studio's answers and `<name>-deferred.txt` its answers with `Workspace.SignalBehavior` set to Deferred.
- `<name>-client.txt` holds what a LocalScript with the same cases answers another way than the server script, with `(not run)` for cases that recording lacks.
- `layouts`, `interfaces`, `texts` and `labels` run as the only LocalScript of a place, in a window of 1529 × 814. Their positions and sizes are recorded to five digits. `layouts` and `interfaces` make random trees of GUI objects, so a case is named by its kind and seed; `texts` leaves out wrapping to less than the width of a character or two.
- `libraries` and `members` call, index and write to everything with every kind of argument and list answers that are the same together. `crossings` escapes bytes that are not plain text. `queries` casts rays and shapes at random blocks, wedges and balls and gives every query odd arguments; its numbers may differ by 0.0015.
- `terrain` fills voxels and reads the surface back by rays, to a hundredth of a stud. `waters` lets parts go at many depths and records their speeds and turns after a frame, which may differ by 2%. `hills` finds paths over random hills: its `held` cases are maps that were not used to find the first rules, its `unseen` ones maps that were used for none but the length of a first step, and its `pocket` ones the ways out of one hollow for agents of five widths.
- `bodies` resizes R15 bodies by their scale values and puts accessories on and off, with numbers to three digits, and `births` lists the states of new humanoids frame by frame.
- `differs.txt` lists the cases that still answer differently, each with the reason. A listed case that starts to match fails the test until its line is removed.

To record a script, put `head.luau` and the script in one Script in ServerScriptService, end it with `probeValue.Value = table.concat(out, "\n")` and `probeValue:SetAttribute("Done", true)`, press Play, and copy the value of `ReplicatedStorage.Probe` once it has that attribute. Leave out cases whose answers name you or your Studio, then add the script to `FILES` in `tests/studio.rs`.
