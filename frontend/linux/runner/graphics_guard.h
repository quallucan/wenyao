#ifndef WENYAO_LINUX_RUNNER_GRAPHICS_GUARD_H_
#define WENYAO_LINUX_RUNNER_GRAPHICS_GUARD_H_

namespace wenyao {

// Selects Mesa software rendering before GTK or EGL initializes. |reason| is
// exposed to the Dart UI through WENYAO_RENDERER_FALLBACK.
void EnableLinuxSoftwareRendering(const char* reason, const char* detail);

// Saves the process arguments and applies all pre-GTK renderer safety checks.
void PrepareLinuxGraphics(int argc, char** argv);

// Returns whether the runtime first-frame watchdog should be armed.
bool ShouldArmFirstFrameWatchdog();

// Re-executes this process with Mesa software rendering enabled.
[[noreturn]] void RestartWithLinuxSoftwareRendering(const char* reason);

}  // namespace wenyao

#endif  // WENYAO_LINUX_RUNNER_GRAPHICS_GUARD_H_
