-- What a part rests on when a player owns it, and what becomes of one that is inside the ground.
local RS,T,M=game:GetService("ReplicatedStorage"),workspace.Terrain,Enum.Material
local ask=Instance.new("RemoteFunction") ask.Name="Ask" local ready=Instance.new("RemoteEvent") ready.Name="Ready"
local function slab(x) local b=Instance.new("Part") b.Name="S"..x b.Anchored=true b.Size=V(20,2,20) b.Position=V(x,0,0) b.Parent=workspace return b end
for _,x in {0,100,200,300,500} do slab(x) end
local function fill(x,y,z,s,m) T:FillBlock(CFrame.new(x,y,z),s,m) end
for i=0,11 do fill(i*40,-8,400,V(24,32,24),M.Grass) end
fill(700,2,0,V(32,16,32),M.Water)
ask.Parent=RS ready.Parent=RS
local p=ready.OnServerEvent:Wait()
ask:InvokeClient(p) task.wait(.5)
local function part(at,size,owner) local b=Instance.new("Part") b.Size=size or V(2,2,2) b.Position=at b.CustomPhysicalProperties=PhysicalProperties.new(.7,.3,.5) b.Parent=workspace if owner~="auto" then b:SetNetworkOwner(owner or nil) end return b end
local l={} for i=0,8 do for k,o in {p,false,"auto"} do l[#l+1]={i.."/"..k,part(V(i*100+k*5-10,12,0),nil,o)} end end
task.wait(1.5) for _,e in l do e[3]=e[2].Position.Y end
do local r={} for i,e in l do r[#r+1]=(if e[3]<-20 then "falls" else string.format("%.0f",e[3]))..(if i%3==0 then " |" else "") end P("owners",table.concat(r," ")) end
-- Inside ground that was there: how deep the middle is, and how large the part.
local function deep(name,z,make)
	local q={} for i=0,11 do local s=({2,2,2,2,2,2,2,4,4,4,6,6})[i+1] local d=({0,.5,1,1.5,2,4,8,1,3,6,2,5})[i+1] q[i+1]={part(V(i*40,10-d,z),V(s,s,s)),s,d} end
	if make then make() end
	task.wait(1.5) local r={} for i,e in q do local y=e[1].Position.Y r[i]=`{e[2]}/{e[3]}: `..(if y<-20 then "falls" else string.format("%.0f",y)) end
	P(name,table.concat(r," | "))
end
deep("in old ground",400)
deep("in new ground",600,function() for i=0,11 do fill(i*40,-8,600,V(24,32,24),M.Grass) end end)
deep("in new thin ground",800,function() for i=0,11 do fill(i*40,4,800,V(24,8,24),M.Grass) end end)
deep("in a new block",1000,function() for i=0,11 do local b=Instance.new("Part") b.Anchored=true b.Size=V(24,32,24) b.Position=V(i*40,-6,1000) b.Parent=workspace end end)
