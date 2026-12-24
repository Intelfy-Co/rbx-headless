-- The client's side of tenants.luau.
local RS=game:GetService("ReplicatedStorage") local V,T,M=Vector3.new,workspace.Terrain,Enum.Material
local ask=RS:WaitForChild("Ask") local w=workspace
ask.OnClientInvoke=function()
	w.S100.CanCollide=false w.S200.Position=V(200,-10,0) w.S300:Destroy()
	local function slab(x,y) local b=Instance.new("Part") b.Anchored=true b.Size=V(20,2,20) b.Position=V(x,y,0) b.Parent=w return b end
	slab(400,0) slab(500,5) slab(600,0) slab(600,4).CanCollide=false
	T:FillBlock(CFrame.new(700,2,0),V(32,16,32),M.Air) T:FillBlock(CFrame.new(800,2,0),V(32,16,32),M.Water)
	return true
end
RS:WaitForChild("Ready"):FireServer()
