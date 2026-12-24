--!strict
-- What the parts of a character wear: its Shirt, Pants and ShirtGraphic, drawn over the
-- color of each part.
return function(host: any): any
	local SHIRT, PANTS, GRAPHIC = "Shirt", "Pants", "ShirtGraphic"
	-- Bodies with six parts share one picture, 1024 by 512.
	local SIX = {
		Torso = { PANTS, SHIRT, GRAPHIC },
		["Left Arm"] = { SHIRT },
		["Right Arm"] = { SHIRT },
		["Left Leg"] = { PANTS },
		["Right Leg"] = { PANTS },
	}
	-- With fifteen, each limb and the torso have one of their own.
	local KINDS = {
		torso = { mesh = "R15CompositTorsoBase", w = 388, h = 272, wear = { PANTS, SHIRT, GRAPHIC }, graphic = { 2, 74, 130, 202 } },
		leftArm = { mesh = "R15CompositLeftArmBase", w = 264, h = 284, wear = { SHIRT } },
		rightArm = { mesh = "R15CompositRightArmBase", w = 264, h = 284, wear = { SHIRT } },
		leftLeg = { mesh = "R15CompositLeftArmBase", w = 264, h = 284, wear = { PANTS } },
		rightLeg = { mesh = "R15CompositRightArmBase", w = 264, h = 284, wear = { PANTS } },
	}
	local FIFTEEN = {
		UpperTorso = "torso",
		LowerTorso = "torso",
		LeftUpperArm = "leftArm",
		LeftLowerArm = "leftArm",
		LeftHand = "leftArm",
		RightUpperArm = "rightArm",
		RightLowerArm = "rightArm",
		RightHand = "rightArm",
		LeftUpperLeg = "leftLeg",
		LeftLowerLeg = "leftLeg",
		LeftFoot = "leftLeg",
		RightUpperLeg = "rightLeg",
		RightLowerLeg = "rightLeg",
		RightFoot = "rightLeg",
	}
	local PICTURES = { Shirt = "ShirtTemplate", Pants = "PantsTemplate", ShirtGraphic = "Graphic" }
	-- The pictures of clothes, 585 by 559, by the NormalId of each side: left, top, width
	-- and height. For bodies drawn as boxes, when Studio's aren't there.
	local BOXES = {
		Torso = {
			{ 361, 74, 64, 128 }, { 231, 8, 128, 64 }, { 427, 74, 128, 128 },
			{ 165, 74, 64, 128 }, { 231, 204, 128, 64 }, { 231, 74, 128, 128 },
		},
		Right = {
			{ 19, 355, 64, 128 }, { 217, 289, 64, 64 }, { 85, 355, 64, 128 },
			{ 151, 355, 64, 128 }, { 217, 485, 64, 64 }, { 217, 355, 64, 128 },
		},
		Left = {
			{ 374, 355, 64, 128 }, { 308, 289, 64, 64 }, { 440, 355, 64, 128 },
			{ 506, 355, 64, 128 }, { 308, 485, 64, 64 }, { 308, 355, 64, 128 },
		},
	}

	-- How far down its limb each part of a body with fifteen starts and ends, as a box.
	local SPANS = {
		UpperTorso = { 0, 0.8 },
		LowerTorso = { 0.8, 1 },
		UpperArm = { 0, 0.46 },
		LowerArm = { 0.46, 0.88 },
		Hand = { 0.88, 1 },
		UpperLeg = { 0, 0.46 },
		LowerLeg = { 0.46, 0.9 },
		Foot = { 0.9, 1 },
	}

	-- A character's clothes, with their pictures, or nil. `kept` lasts one picture.
	local function wardrobe(body, seen, kept)
		local found = kept[body]
		if found == nil then
			found = false
			for class, key in PICTURES do
				local o = body:FindFirstChildOfClass(class)
				local uri = o and o[key]
				local picture = uri and uri ~= "" and host.pictureOf(Content.fromUri(uri), seen, {}, 1, true)
				if picture then
					local c = o.Color3
					found = found or {}
					found[class] = { picture = picture, tint = { c.R, c.G, c.B }, key = `{uri} {c}` }
				end
			end
			kept[body] = found
		end
		return found or nil
	end

	-- The papers that show what a part wears, or nil when that is nothing. `rounded` is
	-- whether it's drawn with Studio's mesh for it.
	return function(o: any, seen: any, kept: any, rounded: boolean): any
		local body = o.Parent
		local human = body and body:FindFirstChildOfClass("Humanoid")
		if not human then
			return nil
		end
		local fifteen = human.RigType == Enum.HumanoidRigType.R15
		local six = not fifteen and SIX[o.Name]
		local kind = fifteen and KINDS[FIFTEEN[o.Name]]
		if not (six or kind) then
			return nil
		end
		local worn = wardrobe(body, seen, kept) or {}
		-- The texture of a body part goes over its clothes, and lets its color show.
		local skin = kind and rounded and o:IsA("MeshPart") and host.pictureOf(o.TextureContent, seen, {}, 1, true)
		local list, key, any = {}, "", skin
		for _, class in six or kind.wear do
			any = any or worn[class]
		end
		if not any then
			return nil
		end
		for _, class in if six and rounded then SIX.Torso else six or kind.wear do
			local w = worn[class]
			if w then
				table.insert(list, { class = class, picture = w.picture, tint = w.tint })
				key ..= `{class} {w.key};`
			end
		end
		local function made(name, w, h, how)
			local id = name .. key
			if kept[id] == nil then
				for _, layer in list do
					how(layer)
				end
				kept[id] = host.dressed(w, h, list) or false
			end
			return kept[id] or nil
		end
		local function paper(picture, faces)
			return { picture = picture, faces = faces, tint = { 1, 1, 1 }, clear = 0, skin = true, over = true }
		end
		if six and rounded then
			local picture = made("six", 1024, 512, function(layer)
				local name = if layer.class == GRAPHIC then "TShirt" else layer.class .. "Template"
				layer.mesh = `avatar/compositing/Composit{name}.mesh`
			end)
			return picture and { paper(picture, 63) }
		elseif rounded then
			local w, h = kind.w, kind.h
			if skin then
				if not list[1] then
					w, h = skin:size()
				end
				table.insert(list, { class = "Texture", picture = skin, tint = { 1, 1, 1 } })
				key ..= `Texture {o.TextureID or ""} {o.Name}`
			end
			local picture = made(kind.mesh, w, h, function(layer)
				if layer.class == "Texture" then
					layer.sheets = { { 0, 0, w, h, 0, 0, 1, 1 } }
				elseif layer.class == GRAPHIC then
					local g = kind.graphic
					layer.sheets = { { g[1], g[2], g[3], g[4], 0, 0, 1, 1 } }
				else
					layer.mesh = `avatar/compositing/{kind.mesh}.mesh`
				end
			end)
			return picture and { paper(picture, 63) }
		end
		local out = {}
		local which = if string.find(o.Name, "Torso") then "Torso" else string.match(o.Name, "^%u%l+") :: string
		local span = kind and ((SPANS :: any)[o.Name] or (SPANS :: any)[string.sub(o.Name, #which + 1)]) or { 0, 1 }
		for side, r in (BOXES :: any)[which] do
			local top, high = r[2], r[4]
			local from, to = span[1], span[2]
			if side == 2 and from > 0 or side == 5 and to < 1 then
				-- Between two parts of a limb: the color right there, off the front.
				local front = (BOXES :: any)[which][6]
				top = front[2] + front[4] * (if side == 2 then from else to) - 1
				high = 1
			elseif side ~= 2 and side ~= 5 then
				top, high = r[2] + r[4] * from, r[4] * (to - from)
			end
			local w, h = r[3], math.max(1, math.round(high))
			local picture = made(`{which}{side}{from}`, w, h, function(layer)
				layer.sheets = if layer.class ~= GRAPHIC
					then { { 0, 0, w, h, r[1] / 585, top / 559, (r[1] + r[3]) / 585, (top + high) / 559 } }
					elseif side == 6 then { { 0, 0, w, h, 0, from, 1, to } }
					else {}
			end)
			table.insert(out, paper(picture, bit32.lshift(1, side - 1)))
		end
		return out
	end
end
