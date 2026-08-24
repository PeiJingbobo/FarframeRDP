# Windows input shim probe

This directory is a standalone C++20/MSVC probe for the narrow Windows
synthetic touchpad create/destroy ABI. It is deliberately not an input
injector and does not claim that Windows Precision Touchpad support works
end-to-end.

The Windows SDK used by this project may not declare the pre-release entry
points. The implementation mirrors only the documented create-parameter
layout and resolves `CreateSyntheticPointerDevice2`,
`InjectSyntheticPointerInput`, `InjectTouchpadAction` and
`DestroySyntheticPointerDevice` from `User32.dll` with `GetProcAddress`.

## Commands

```powershell
cmake -S . -B build -A x64 -DBUILD_TESTING=ON
cmake --build build --config Debug
ctest --test-dir build -C Debug --output-on-failure
.\build\Debug\farframe-tools-ptp.exe status
.\build\Debug\farframe-tools-ptp.exe lifecycle --iterations 100 --yes
```

`status` prints structured JSON for export availability and one
create/destroy attempt. `lifecycle` repeats only create/destroy, requires
`--yes`, and bounds `--iterations` to 1–10000. Neither command injects input,
registers a window, or evaluates remote/RDP delivery. An unavailable export,
failed create, or missing Windows API is therefore a probe result—not a
product support claim.
