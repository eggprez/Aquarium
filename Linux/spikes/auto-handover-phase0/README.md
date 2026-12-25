# Auto hand-over, Phase 0 spike

The three files of `wayland-spike/` that the two-core spike changed
(`AUTO-HANDOVER-PLAN.md` "Phase 0 result"). `wayland-spike/` itself is not in
git, so these are kept here as a record. They are not a crate: copy them over
`wayland-spike/src/` to run.

```bash
NO_AT_BRIDGE=1 cargo run -- "A.mp4" --subsurface --clip 72 --mute \
    --config-dir ../src-tauri/mpv-config --twocore --b-file "B.mp4" \
    --lead -0.03 --quit-after 30
```
