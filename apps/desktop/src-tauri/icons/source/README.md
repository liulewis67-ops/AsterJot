# Application icon

`icon.png` is the supplied AsterJot artwork with the black background outside its rounded contour removed. Keep its transparent alpha channel when regenerating icons.

Regenerate desktop icon assets from the repository root:

```powershell
pnpm tauri icon apps/desktop/src-tauri/icons/source/icon.png --output apps/desktop/src-tauri/icons
```

Only desktop assets are tracked; omit the generated `android/` and `ios/` directories.
