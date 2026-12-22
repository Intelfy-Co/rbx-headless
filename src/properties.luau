-- Properties the instance model lists without a default, on classes whose
-- behavior is cosmetic or lives elsewhere: Roblox's defaults, as Studio reports
-- them, its ranges and rounding, and properties that mirror others. A write that
-- changes the value it was given assigns the result again, so it is stored,
-- replicated and signalled as an ordinary write.
return function(host)
	local derive, expect, raw = host.derive, host.derivedProps.expect, host.rawGet
	local function stored(key, default)
		return function(o)
			local ok, v = pcall(raw, o, key)
			return if ok and v ~= nil then v else default
		end
	end
	local function typed(key, kind, default)
		return {
			stored(key, default),
			function(_, v)
				expect(key, kind, v)
			end,
		}
	end
	-- Numbers, or strings that read as them (others count as 0), clamped to lo..hi
	-- and rounded for integer properties.
	local function number(key, default, lo, hi, round)
		return {
			stored(key, default),
			function(o, v)
				local n = if type(v) == "string" then tonumber(v) or 0 else v
				expect(key, "number", n)
				n = math.clamp(n, lo or -math.huge, hi or math.huge)
				if round then
					n = math.round(n)
				end
				if n ~= v and v == v then
					o[key] = n
					return true
				end
				return nil
			end,
		}
	end
	-- Strings, with numbers turned into strings.
	local function text(key)
		return {
			stored(key, ""),
			function(o, v)
				if type(v) == "number" then
					o[key] = tostring(v)
					return true
				end
				expect(key, "string", v)
				return nil
			end,
		}
	end
	-- An enum item, or its name or value.
	local function enum(key, enumType, default)
		local name = (tostring(enumType):gsub("^Enum%.", ""))
		return {
			stored(key, default),
			function(o, v)
				if typeof(v) == "EnumItem" then
					if v.EnumType ~= enumType then
						error(`Unable to assign property {key}. EnumItem of type {name} expected, got an EnumItem of type {(tostring(v.EnumType):gsub("^Enum%.", ""))}`, 0)
					end
					return nil
				end
				local item = if type(v) == "string" then enumType:FromName(v)
					elseif type(v) == "number" then enumType:FromValue(v)
					else nil
				if not item then
					local shown = if type(v) == "string" then `"{v}"` else tostring(v)
					error(`Unable to assign property {key}. Invalid value {shown} for enum {name}`, 0)
				end
				o[key] = item
				return true
			end,
		}
	end
	-- Runs after a write to key lands on an instance of class.
	local function after(key, class, fn)
		local prev = host.afterWrite[key]
		host.afterWrite[key] = function(o, ...)
			if prev then
				prev(o, ...)
			end
			if o:IsA(class) then
				fn(o)
			end
		end
	end

	-- Bubble chat styling, as a fresh instance has it in Studio.
	derive("BubbleChatMessageProperties", {
		BackgroundColor3 = typed("BackgroundColor3", "Color3", Color3.fromRGB(250, 250, 250)),
		BackgroundTransparency = number("BackgroundTransparency", 0.1),
		FontFace = typed(
			"FontFace",
			"Font",
			Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium, Enum.FontStyle.Normal)
		),
		TailVisible = typed("TailVisible", "boolean", true),
		TextColor3 = typed("TextColor3", "Color3", Color3.fromRGB(57, 59, 61)),
		TextSize = number("TextSize", 16, nil, nil, true),
		Text = text("Text"),
		PrefixText = text("PrefixText"),
		Translation = text("Translation"),
	})
	derive("SkateboardController", { Steer = { stored("Steer", 0) }, Throttle = { stored("Throttle", 0) } })
	derive("ViewportCamera", { ViewportSize = { stored("ViewportSize", Vector2.one) } })
	-- The frames of its attachments.
	local function attached(key)
		return {
			function(o)
				return if o[key] then o[key].CFrame else CFrame.identity
			end,
		}
	end
	derive("AnimationConstraint", { C0 = attached("Attachment0"), C1 = attached("Attachment1") })
	derive("ExperienceInviteOptions", {
		InviteMessageId = text("InviteMessageId"),
		InviteUser = number("InviteUser", 0, nil, nil, true),
		LaunchData = text("LaunchData"),
		PromptMessage = text("PromptMessage"),
	})
	-- A saved part's physics data names the fidelity it was made for.
	local fidelity = enum("CollisionFidelity", Enum.CollisionFidelity, nil)
	derive("TriangleMeshPart", {
		CollisionFidelity = {
			function(o)
				local v = fidelity[1](o)
				if v == nil then
					local ok, data = pcall(raw, o, "PhysicalConfigData")
					local name = if ok and type(data) == "string" and host.savedSolid(o) then host.savedFidelity(data) else nil
					v = Enum.CollisionFidelity[name or "Box"]
				end
				return v
			end,
			fidelity[2],
		},
		-- Studio reads 0 and ignores writes.
		CollisionPrecision = {
			function()
				return 0
			end,
			function()
				return true
			end,
		},
	})
	-- AdGui's settings. FallbackImageContent is FallbackImage as Content.
	derive("AdGui", {
		AbsoluteSize = {
			function()
				return Vector2.new(800, 600)
			end,
		},
		Active = typed("Active", "boolean", true),
		AutoLocalize = typed("AutoLocalize", "boolean", true),
		Enabled = typed("Enabled", "boolean", true),
		Face = enum("Face", Enum.NormalId, Enum.NormalId.Front),
		Localize = typed("Localize", "boolean", true),
		ResetOnSpawn = typed("ResetOnSpawn", "boolean", true),
		SelectionGroup = typed("SelectionGroup", "boolean", false),
		SelectionBehaviorUp = enum("SelectionBehaviorUp", Enum.SelectionBehavior, Enum.SelectionBehavior.Escape),
		SelectionBehaviorDown = enum("SelectionBehaviorDown", Enum.SelectionBehavior, Enum.SelectionBehavior.Escape),
		SelectionBehaviorLeft = enum("SelectionBehaviorLeft", Enum.SelectionBehavior, Enum.SelectionBehavior.Escape),
		SelectionBehaviorRight = enum("SelectionBehaviorRight", Enum.SelectionBehavior, Enum.SelectionBehavior.Escape),
		ZIndexBehavior = enum("ZIndexBehavior", Enum.ZIndexBehavior, Enum.ZIndexBehavior.Global),
		AdShape = enum("AdShape", Enum.AdShape, Enum.AdShape.HorizontalRectangle),
		EnableVideoAds = typed("EnableVideoAds", "boolean", true),
		FallbackImage = text("FallbackImage"),
		FallbackImageContent = {
			function(o)
				return if o.FallbackImage == "" then Content.none else Content.fromUri(o.FallbackImage)
			end,
			function(o, v)
				expect("FallbackImageContent", "Content", v)
				o.FallbackImage = v.Uri or ""
				return true
			end,
		},
	})
	after("FallbackImage", "AdGui", function(o)
		host.propertyChanged(o, "FallbackImageContent")
	end)
	derive("TrussPart", { Style = enum("Style", Enum.Style, Enum.Style.AlternatingSupports) })
	-- Roblox calls Genre broken: it reads All unless a script sets it.
	derive("DataModel", { Genre = enum("Genre", Enum.Genre, Enum.Genre.All) })
	for _, class in { "Beam", "Trail", "Fire" } do
		derive(class, { LocalTransparencyModifier = number("LocalTransparencyModifier", 0, 0, 1) })
	end
	-- Face poses run from 0 to 1.
	local faceEntries = {}
	for key in
		string.gmatch(
			"ChinRaiser ChinRaiserUpperLip Corrugator EyesLookDown EyesLookLeft EyesLookRight EyesLookUp FlatPucker Funneler JawDrop JawLeft JawRight LeftBrowLowerer LeftCheekPuff LeftCheekRaiser LeftDimpler LeftEyeClosed LeftEyeUpperLidRaiser LeftInnerBrowRaiser LeftLipCornerDown LeftLipCornerPuller LeftLipStretcher LeftLowerLipDepressor LeftNoseWrinkler LeftOuterBrowRaiser LeftUpperLipRaiser LipPresser LipsTogether LowerLipSuck MouthLeft MouthRight Pucker RightBrowLowerer RightCheekPuff RightCheekRaiser RightDimpler RightEyeClosed RightEyeUpperLidRaiser RightInnerBrowRaiser RightLipCornerDown RightLipCornerPuller RightLipStretcher RightLowerLipDepressor RightNoseWrinkler RightOuterBrowRaiser RightUpperLipRaiser TongueDown TongueOut TongueUp UpperLipSuck",
			"%a+"
		)
	do
		faceEntries[key] = number(key, 0, 0, 1)
	end
	derive("FaceControls", faceEntries)

	-- A ViewportFrame renders through its own camera, nil until set. Like
	-- Workspace.CurrentCamera, it does not replicate.
	derive("ViewportFrame", {
		CurrentCamera = {
			function(o)
				local camera = host.refValue(o, "CurrentCamera")
				return if camera == nil then host.derivedNil else camera
			end,
			function(_, v)
				if v == nil then
					return nil
				elseif typeof(v) ~= "Instance" then
					error(`Unable to assign property CurrentCamera. Camera expected, got {typeof(v)}`, 0)
				elseif not v:IsA("Camera") then
					error(`Expected Camera got {v.ClassName} for ViewportFrame.CurrentCamera.`, 0)
				end
				return nil
			end,
		},
	})

	-- BodyColors' BrickColor properties read the closest BrickColor to the Color3
	-- ones and set them, and each signals when the other changes, as in Studio.
	local bodyEntries = {}
	for _, part in { "Head", "LeftArm", "LeftLeg", "RightArm", "RightLeg", "Torso" } do
		local key, color = part .. "Color", part .. "Color3"
		bodyEntries[key] = {
			function(o)
				return host.brickColor(o[color])
			end,
			function(o, v)
				expect(key, "BrickColor", v)
				o[color] = v.Color
				return true
			end,
		}
		after(color, "BodyColors", function(o)
			host.propertyChanged(o, key)
		end)
	end
	derive("BodyColors", bodyEntries)

	-- A Decal's ColorMap and ColorMapContent are its Texture and TextureContent.
	local function mirror(key, base)
		return {
			function(o)
				return o[base]
			end,
			function(o, v)
				o[base] = if type(v) == "number" then tostring(v) else v
				return true
			end,
		}
	end
	derive("Decal", { ColorMap = mirror("ColorMap", "Texture"), ColorMapContent = mirror("ColorMapContent", "TextureContent") })

	-- Sparkles' hidden Color is SparkleColor over the tint (144, 25, 255), channel by
	-- channel, as Studio reports it: white is the default SparkleColor. Writing it
	-- sets SparkleColor, whose signal fires, and Color's does not.
	local TINT = { 144 / 255, 25 / 255, 1 }
	derive("Sparkles", {
		Color = {
			function(o)
				local c = o.SparkleColor
				return Color3.new(c.R / TINT[1], c.G / TINT[2], c.B / TINT[3])
			end,
			function(o, v)
				expect("Color", "Color3", v)
				o.SparkleColor = Color3.new(v.R * TINT[1], v.G * TINT[2], v.B * TINT[3])
				return true
			end,
		},
	})

	-- ReferenceOrigin in world space: from the parent part's CFrame, or as it is
	-- without one. Read-only, as in Studio.
	derive("WrapLayer", {
		ReferenceOriginWorld = {
			function(o)
				local parent, origin = o.Parent, o.ReferenceOrigin
				return if parent and parent:IsA("BasePart") then parent.CFrame * origin else origin
			end,
		},
	})
end
