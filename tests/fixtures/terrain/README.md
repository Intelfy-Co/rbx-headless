# Saved terrain fixtures

Place files that Roblox Studio saved with known terrain, for loading terrain from a place file (roadmap item 131 in [docs/parity.md](../../../docs/parity.md)). `voxels.json` records what Studio's `Terrain:ReadVoxels` returns after it reopens each file.

| File | Expanded Terrain | Where the voxels are |
| --- | --- | --- |
| `terrain.rbxl`, `terrain.rbxlx` | Disabled | `Terrain.SmoothGrid`. `VoxelGridAssetContentMap` is empty. |
| `terrain-expanded.rbxl`, `terrain-expanded.rbxlx` | Enabled | `Terrain.VoxelGridAssetContentMap`, in entries keyed like `L3;0,0,0;N4` with SolidMaterial, SolidOccupancy and LiquidOccupancy channels. `SmoothGrid` holds only a 3-byte header. |

All four files read back the same voxels, so `voxels.json` applies to each of them.

## The terrain

[`make.luau`](make.luau) writes it, at resolution 4:

- 4x4x4 cells around the origin, from (-8, -8, -8) to (8, 8, 8). They cycle through all 23 terrain materials, Air and Water included, at occupancies 1, 0.75, 0.5 and 0.25, and Air at 0.
- 4x2x4 cells from (120, -8, -136) to (136, 0, -120), across the x = 128 and z = -128 lines where 32-cell chunks meet, with the same materials in another order.
- A 32x2x32-cell slab of Grass at full occupancy, from (-64, -48, -64) to (64, -40, 64), for long runs of identical cells.

## voxels.json

Each region is one of those areas with one cell of Air around it: its `min` and `max` corners in studs, its `size` in cells, and its cells as runs of `[material, occupancy, count]`, x outermost, then y, then z, as [`read.luau`](read.luau) reads them. Studio returned the occupancies exactly as written.

## Making them again

1. Build the empty places: `rojo build terrain.project.json -o terrain.rbxlx`, and the same for `.rbxl` and for `terrain-expanded.project.json`. The project files only set `Workspace.ExpandedTerrain`, which scripts can't change.
2. Open each file in Studio, run `make.luau` in the command bar, and save.
3. Reopen each file and run `read.luau`; it returns the `regions` of `voxels.json`.

These were made with Roblox Studio on 2026-12-19. Saving a file again changes a few settings Studio migrates on load, such as Lighting's, but not the terrain.
