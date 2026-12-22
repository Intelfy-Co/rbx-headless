# Saved unions

`unions.rbxm` and `mesh.rbxm` hold part operations and a MeshPart that Studio serialized on 2026-12-22, with the collision hulls it saves in `PhysicalConfigData`. `src/hulls.rs` describes the format, which Roblox does not document.

All start from a 4-stud cube at (0, 50, 0):

- `ell_*` adds a 2 × 2 × 8 block at (3, 50, 0), once for each CollisionFidelity. `gs_off` is the same from GeometryService, which leaves its geometry off its center.
- `hole_*` cuts a 2 × 6 × 2 block out of its middle. `resized` is `hole_Default` with its Size set to 8 × 4 × 2.
- `ball_Default` adds a ball 4 studs across at (2, 52, 0).
- `mesh.rbxm` is a MeshPart, the side nearer (1, 50, 0.3) than (-1, 50, 0), from `FragmentAsync`.
