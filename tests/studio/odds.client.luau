-- The LocalScript of `odds.luau`.
local lines = {}
local function T(name, fn) local r = table.pack(pcall(fn)) local s = {} for i = 2, r.n do table.insert(s, tostring(r[i])) end table.insert(lines, name .. (if r[1] then " = " else " ERR = ") .. table.concat(s, " | ")) end
local function S(n) return game:GetService(n) :: any end
T("texture", function() return S("AssetService"):CreateTextureAsync({}) end)
T("link can", function() return S("AuthService"):CanPromptAccountLinkAsync() end)
T("link", function() return S("AuthService"):PromptAccountLinkAsync({}) end)
T("scope", function() return typeof(S("TestService").ScopeTime) end)
T("scope called", function() return S("TestService"):ScopeTime("x", function() end) end)
T("cloud v1", function() return S("OpenCloudService"):GetApiV1() end)
T("cloud invoke", function() return S("OpenCloudService"):InvokeAsync("v1", "Nope", {}) end)
T("points award", function() return S("PointsService"):AwardPoints(1, 1) end)
T("points", function() return S("PointsService"):GetAwardablePoints() end)
T("voice", function() return S("VoiceChatInternal").VoiceChatState end)
T("sampler", function() return S("VideoService"):CreateVideoSamplerAsync(Content.none) end)
T("end", function() return S("StudioTestService"):EndTest(5) end)
T("end nil", function() return S("StudioTestService"):EndTest() end)
T("profile", function() return S("MicroProfilerService"):GetDataSize(9) end)
local hud = S("GuiService"):FindFirstChildOfClass("ScreenshotHud")
T("hud", function() local was = hud.OverlayFont hud.OverlayFont = Enum.Font.Arial local is = hud.OverlayFont hud.OverlayFont = was return was, is end)
T("hud bad", function() hud.OverlayFont = "Nope" end)
local held = { Instance.new("Folder"), Instance.new("Folder") }
T("unparented", function() for _, c in S("SceneAnalysisService"):GetUnparentedInstancesAsync().Children do if string.find(c.Name, script.Name, 1, true) then for _, k in c.Children do if k.Name == "Folder" then return string.gsub(string.gsub(c.Name, "[^.]+$", "draw"), "%.[^.]+%.", ".P.", 1), k.Size, #held end end end end end)
S("ReplicatedStorage"):WaitForChild("Say"):FireServer(table.concat(lines, "\n"))
